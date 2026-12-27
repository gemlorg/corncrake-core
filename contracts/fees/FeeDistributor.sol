// SPDX-License-Identifier: MIT

pragma solidity 0.8.19;

import {Ownable} from "@openzeppelin/contracts-v4/access/Ownable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts-v4/security/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts-v4/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts-v4/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts-v4/utils/math/Math.sol";
import {IFeeDistributor} from "../interfaces/IFeeDistributor.sol";
import {IVoteLock} from "../interfaces/IVoteLock.sol";
import {WeekMath} from "../libraries/WeekMath.sol";

/// @title FeeDistributor
/// @notice Shares protocol fees out to CRAKE lockers. Fees that arrive during a week belong to that
/// week and are split by the vote-lock weights of that week once it is over.
/// Replaces deprecated/FeeShareV1.
contract FeeDistributor is IFeeDistributor, Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    /// @notice Weeks after which unclaimed fees can be recycled.
    uint256 public constant CLAIM_WINDOW = 52;

    IERC20 public immutable crake;
    IVoteLock public immutable voteLock;

    address[] public feeTokens;
    /// @notice Week in which a token was listed, 0 if it is not.
    mapping(address => uint256) public listedSince;

    /// token => week => amount
    mapping(address => mapping(uint256 => uint256)) public weekFees;
    mapping(address => mapping(uint256 => uint256)) public weekPaid;
    /// @notice token => user => first week not claimed yet
    mapping(address => mapping(address => uint256)) public nextClaimWeek;

    error AlreadyListed(address token);
    error NotListed(address token);
    error NotRecyclable(address token, uint256 week);

    event TokenListed(address indexed token);
    event Funded(address indexed token, uint256 indexed week, uint256 amount);
    event Claimed(address indexed user, address indexed token, uint256 amount, uint256 nextWeek);
    event Recycled(address indexed token, uint256 indexed fromWeek, uint256 indexed toWeek, uint256 amount);

    constructor(IERC20 crake_, IVoteLock voteLock_) {
        crake = crake_;
        voteLock = voteLock_;
        _list(address(crake_)); // exit penalties from the vester
        crake_.safeApprove(address(voteLock_), type(uint256).max);
    }

    function listToken(address token) external onlyOwner {
        _list(token);
    }

    function feeTokenCount() external view returns (uint256) {
        return feeTokens.length;
    }

    /// @notice Adds fees to the running week. Anyone can do it.
    function fund(address token, uint256 amount) external override nonReentrant {
        if (listedSince[token] == 0) revert NotListed(token);
        uint256 balanceBefore = IERC20(token).balanceOf(address(this));
        IERC20(token).safeTransferFrom(msg.sender, address(this), amount);
        uint256 received = IERC20(token).balanceOf(address(this)) - balanceBefore;

        uint256 week = WeekMath.current();
        weekFees[token][week] += received;
        emit Funded(token, week, received);
    }

    function claim(address token) external nonReentrant returns (uint256) {
        return _claimTo(token, msg.sender);
    }

    function claimMany(address[] calldata tokens) external nonReentrant {
        for (uint256 i = 0; i < tokens.length; i++) {
            _claimTo(tokens[i], msg.sender);
        }
    }

    /// @notice Claims for somebody else. The fees go to `user`.
    function claimFor(address token, address user) external nonReentrant returns (uint256) {
        return _claimTo(token, user);
    }

    /// @notice Claims CRAKE fees straight into the caller's vote lock.
    function claimToLock() external nonReentrant returns (uint256 amount) {
        amount = _settle(address(crake), msg.sender);
        if (amount > 0) {
            voteLock.depositFor(msg.sender, amount);
        }
    }

    /// @notice Moves fees nobody can claim any more into the running week: the rest of a week that has
    /// left the claim window, or all of a finished week in which nothing was locked.
    function recycle(address token, uint256 week) external {
        uint256 current = WeekMath.current();
        bool expired = week + CLAIM_WINDOW < current;
        bool nobodyLocked = week < current && voteLock.totalWeightAt(week) == 0;
        uint256 amount = weekFees[token][week] - weekPaid[token][week];
        if (amount == 0 || !(expired || nobodyLocked)) revert NotRecyclable(token, week);

        weekFees[token][week] -= amount;
        weekFees[token][current] += amount;
        emit Recycled(token, week, current, amount);
    }

    function claimable(address token, address user) external view returns (uint256 amount) {
        (amount, ) = _dueTo(token, user);
    }

    function _list(address token) private {
        if (listedSince[token] != 0) revert AlreadyListed(token);
        listedSince[token] = WeekMath.current();
        feeTokens.push(token);
        emit TokenListed(token);
    }

    function _claimTo(address token, address user) private returns (uint256 amount) {
        amount = _settle(token, user);
        if (amount > 0) {
            IERC20(token).safeTransfer(user, amount);
        }
    }

    function _settle(address token, address user) private returns (uint256 amount) {
        // saves working out the same totals again for every week below
        voteLock.checkpoint();

        uint256 from;
        (amount, from) = _dueTo(token, user);
        uint256 current = WeekMath.current();
        if (from >= current) return 0;

        for (uint256 week = from; week < current; week++) {
            weekPaid[token][week] += _shareOf(token, user, week);
        }
        nextClaimWeek[token][user] = current;
        emit Claimed(user, token, amount, current);
    }

    /// @return amount what the user can claim now
    /// @return from first week it is made of
    function _dueTo(address token, address user) private view returns (uint256 amount, uint256 from) {
        uint256 current = WeekMath.current();
        uint256 firstWeek = voteLock.firstWeekOf(user);
        if (listedSince[token] == 0 || firstWeek == 0) return (0, current);

        from = Math.max(firstWeek, listedSince[token]);
        from = Math.max(from, nextClaimWeek[token][user]);
        from = Math.max(from, current - CLAIM_WINDOW);
        for (uint256 week = from; week < current; week++) {
            amount += _shareOf(token, user, week);
        }
    }

    function _shareOf(
        address token,
        address user,
        uint256 week
    ) private view returns (uint256) {
        uint256 fees = weekFees[token][week];
        if (fees == 0) return 0;
        uint256 total = voteLock.totalWeightAt(week);
        if (total == 0) return 0;
        return (fees * voteLock.weightOfAt(user, week)) / total;
    }
}
