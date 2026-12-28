// SPDX-License-Identifier: MIT

pragma solidity 0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/math/SafeMath.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/utils/math/SafeCast.sol";
import "../interfaces/IFeeDistributor.sol";
import "../interfaces/IRewardVester.sol";
import "../interfaces/IVoteLock.sol";
import "../libraries/WeekMath.sol";

/**
 * @title RewardVester
 * @notice Holds the part of farm rewards that is not paid out right away.
 *
 * Everything a user harvests in one week goes into one tranche. A tranche starts at the next week
 * boundary and is released linearly over 12 weeks. Users who don't want to wait can
 *  - exit: get half of what is not vested yet, the other half goes to the lockers as fees
 *  - lock: move all of it into their VoteLock, if that lasts at least as long as the vesting
 */
contract RewardVester is IRewardVester, Ownable, ReentrancyGuard {
    using SafeMath for uint256;
    using SafeERC20 for IERC20;
    using SafeCast for uint256;

    uint256 public constant VEST_WEEKS = 12;
    uint256 public constant VEST_TIME = VEST_WEEKS * 1 weeks;
    uint256 public constant EXIT_PENALTY_BPS = 5000;

    struct Tranche {
        uint64 startWeek;
        uint128 amount;
        uint128 claimed;
    }

    IERC20 public immutable token;
    IVoteLock public immutable voteLock;
    IFeeDistributor public immutable feeDistributor;
    address public farm;

    mapping(address => Tranche[]) public tranches;
    /// @notice Index of the first tranche that still has something in it.
    mapping(address => uint256) public firstOpen;

    /// @notice CRAKE held for users.
    uint256 public totalPending;

    event RewardAdded(address indexed user, uint256 amount, uint256 startWeek);
    event Claimed(address indexed user, uint256 amount);
    event Exited(address indexed user, uint256 paid, uint256 penalty);
    event MovedToLock(address indexed user, uint256 amount);

    constructor(
        IERC20 token_,
        IVoteLock voteLock_,
        IFeeDistributor feeDistributor_
    ) {
        token = token_;
        voteLock = voteLock_;
        feeDistributor = feeDistributor_;
        // both only ever pull what we tell them to
        token_.safeApprove(address(voteLock_), type(uint256).max);
        token_.safeApprove(address(feeDistributor_), type(uint256).max);
    }

    function setFarm(address farm_) external onlyOwner {
        require(farm == address(0), "Vester: farm already set");
        require(farm_ != address(0), "Vester: zero farm");
        farm = farm_;
    }

    function trancheCount(address user) external view returns (uint256) {
        return tranches[user].length;
    }

    function notifyReward(address user, uint256 amount) external override {
        require(msg.sender == farm, "Vester: not the farm");
        if (amount == 0) return;

        uint256 startWeek = WeekMath.current().add(1);
        totalPending = totalPending.add(amount);

        Tranche[] storage list = tranches[user];
        uint256 length = list.length;
        if (length > 0 && list[length - 1].startWeek == startWeek) {
            Tranche storage last = list[length - 1];
            last.amount = uint256(last.amount).add(amount).toUint128();
        } else {
            list.push(Tranche(startWeek.toUint64(), amount.toUint128(), 0));
        }
        emit RewardAdded(user, amount, startWeek);
    }

    /// @notice Pays out everything vested so far.
    function claim() external nonReentrant returns (uint256 paid) {
        Tranche[] storage list = tranches[msg.sender];
        uint256 open = firstOpen[msg.sender];

        for (uint256 i = open; i < list.length; i++) {
            Tranche storage t = list[i];
            uint256 due = _vested(t).sub(t.claimed);
            if (due == 0) continue;
            paid = paid.add(due);
            t.claimed = uint256(t.claimed).add(due).toUint128();
            // tranches finish in the order they were opened
            if (t.claimed == t.amount) {
                open = i + 1;
            }
        }

        firstOpen[msg.sender] = open;
        totalPending = totalPending.sub(paid);
        token.safeTransfer(msg.sender, paid);
        emit Claimed(msg.sender, paid);
    }

    /// @notice Takes everything out now. Costs half of what has not vested.
    function exit() external nonReentrant {
        (uint256 vested, uint256 unvested) = _closeAll(msg.sender);
        uint256 penalty = unvested.mul(EXIT_PENALTY_BPS).div(10000);
        uint256 paid = vested.add(unvested).sub(penalty);

        token.safeTransfer(msg.sender, paid);
        if (penalty > 0) {
            feeDistributor.fund(address(token), penalty);
        }
        emit Exited(msg.sender, paid, penalty);
    }

    /**
     * @notice Pays out what has vested and adds the rest to the caller's vote lock, without penalty.
     * The lock must not end before the youngest tranche would have.
     */
    function moveToLock() external nonReentrant {
        uint256 earliestEnd = WeekMath.current().add(1).add(VEST_WEEKS);
        require(voteLock.lockEnd(msg.sender) >= earliestEnd, "Vester: lock too short");

        (uint256 vested, uint256 unvested) = _closeAll(msg.sender);
        if (vested > 0) {
            token.safeTransfer(msg.sender, vested);
            emit Claimed(msg.sender, vested);
        }
        if (unvested > 0) {
            voteLock.depositFor(msg.sender, unvested);
            emit MovedToLock(msg.sender, unvested);
        }
    }

    function pendingOf(address user) external view override returns (uint256 vested, uint256 unvested) {
        Tranche[] storage list = tranches[user];
        for (uint256 i = firstOpen[user]; i < list.length; i++) {
            uint256 vestedInTranche = _vested(list[i]);
            vested = vested.add(vestedInTranche).sub(list[i].claimed);
            unvested = unvested.add(list[i].amount).sub(vestedInTranche);
        }
    }

    /// @notice Returns tokens that were sent here by mistake.
    function rescue(IERC20 token_, address to) external onlyOwner {
        uint256 amount = token_.balanceOf(address(this));
        if (token_ == token) {
            amount = amount.sub(totalPending);
        }
        token_.safeTransfer(to, amount);
    }

    /// @dev Settles all open tranches and returns what was in them. They stay in storage as
    /// fully claimed so that a user's reward history can be read back.
    function _closeAll(address user) private returns (uint256 vested, uint256 unvested) {
        Tranche[] storage list = tranches[user];
        uint256 length = list.length;
        for (uint256 i = firstOpen[user]; i < length; i++) {
            Tranche storage t = list[i];
            uint256 vestedInTranche = _vested(t);
            vested = vested.add(vestedInTranche.sub(t.claimed));
            unvested = unvested.add(uint256(t.amount).sub(vestedInTranche));
            t.claimed = t.amount;
        }
        firstOpen[user] = length;
        totalPending = totalPending.sub(vested).sub(unvested);
    }

    function _vested(Tranche memory t) private view returns (uint256) {
        uint256 start = WeekMath.startOf(t.startWeek);
        if (block.timestamp <= start) return 0;
        uint256 elapsed = block.timestamp - start;
        if (elapsed >= VEST_TIME) return t.amount;
        return uint256(t.amount).mul(elapsed).div(VEST_TIME);
    }
}
