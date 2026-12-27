// SPDX-License-Identifier: MIT

pragma solidity 0.8.19;

import {Ownable} from "@openzeppelin/contracts-v4/access/Ownable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts-v4/security/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts-v4/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts-v4/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts-v4/utils/math/Math.sol";
import {IBonusStream} from "../interfaces/IBonusStream.sol";
import {ICrakeFarm} from "../interfaces/ICrakeFarm.sol";

/// @title BonusStream
/// @notice Pays a second token to the stakers of one farm pool at a constant rate, on top of CRAKE.
/// Shares go by plain stake, vote locks don't matter here. The farm reports every stake change.
contract BonusStream is IBonusStream, Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    // high, so that tokens with 6 decimals work with stakes that have 18
    uint256 private constant PRECISION = 1e36;
    uint256 public constant MIN_DURATION = 1 days;
    uint256 public constant MAX_DURATION = 180 days;

    address public immutable override farm;
    uint256 public immutable override pid;
    IERC20 public immutable rewardToken;

    uint256 public override periodFinish;
    uint256 public rewardRate; // per second, times PRECISION
    uint256 public lastUpdate;
    uint256 public accPerStake; // times PRECISION
    uint256 public idleReward; // streamed while nobody was staked, times PRECISION

    uint256 public totalStake;
    mapping(address => uint256) public stakeOf;
    mapping(address => uint256) public accPaid;
    mapping(address => uint256) public earned;

    error NotFarm();
    error NotAttached();
    error BadDuration();
    error NotFinished();
    error NothingToFund();

    event Funded(uint256 amount, uint256 duration, uint256 rewardRate);
    event Claimed(address indexed user, uint256 amount);
    event IdleRecovered(address indexed to, uint256 amount);

    constructor(
        address farm_,
        uint256 pid_,
        IERC20 rewardToken_
    ) {
        farm = farm_;
        pid = pid_;
        rewardToken = rewardToken_;
    }

    function onStakeChange(address user, uint256 newStake) external override {
        if (msg.sender != farm) revert NotFarm();
        _settle(user);
        totalStake = totalStake - stakeOf[user] + newStake;
        stakeOf[user] = newStake;
    }

    function claim() external nonReentrant {
        _settle(msg.sender);
        uint256 amount = earned[msg.sender];
        earned[msg.sender] = 0;
        rewardToken.safeTransfer(msg.sender, amount);
        emit Claimed(msg.sender, amount);
    }

    /// @notice Starts a new stream or tops up the running one. Whatever has not been streamed yet is
    /// spread over the new duration together with `amount`.
    function fund(uint256 amount, uint256 duration) external onlyOwner nonReentrant {
        if (ICrakeFarm(farm).bonusOf(pid) != address(this)) revert NotAttached();
        if (duration < MIN_DURATION || duration > MAX_DURATION) revert BadDuration();
        _updateStream();

        uint256 balanceBefore = rewardToken.balanceOf(address(this));
        rewardToken.safeTransferFrom(msg.sender, address(this), amount);
        uint256 toStream = (rewardToken.balanceOf(address(this)) - balanceBefore) * PRECISION + idleReward;
        if (block.timestamp < periodFinish) {
            toStream += (periodFinish - block.timestamp) * rewardRate;
        }
        if (toStream == 0) revert NothingToFund();

        idleReward = 0;
        rewardRate = toStream / duration;
        periodFinish = block.timestamp + duration;
        emit Funded(amount, duration, rewardRate);
    }

    /// @notice Takes back what was streamed to nobody, once the stream is over.
    function recoverIdle(address to) external onlyOwner nonReentrant {
        if (block.timestamp < periodFinish) revert NotFinished();
        _updateStream();
        uint256 amount = idleReward / PRECISION;
        idleReward = 0;
        rewardToken.safeTransfer(to, amount);
        emit IdleRecovered(to, amount);
    }

    function pendingOf(address user) external view override returns (uint256) {
        uint256 acc = accPerStake;
        if (totalStake > 0) {
            acc += (_streamedSince(lastUpdate) * rewardRate) / totalStake;
        }
        return earned[user] + Math.mulDiv(stakeOf[user], acc - accPaid[user], PRECISION);
    }

    function _settle(address user) private {
        _updateStream();
        earned[user] += Math.mulDiv(stakeOf[user], accPerStake - accPaid[user], PRECISION);
        accPaid[user] = accPerStake;
    }

    function _updateStream() private {
        uint256 streamed = _streamedSince(lastUpdate) * rewardRate;
        if (totalStake > 0) {
            accPerStake += streamed / totalStake;
        } else {
            idleReward += streamed;
        }
        lastUpdate = block.timestamp;
    }

    /// @dev seconds since `from` in which the stream was running
    function _streamedSince(uint256 from) private view returns (uint256) {
        uint256 until = Math.min(block.timestamp, periodFinish);
        return until > from ? until - from : 0;
    }
}
