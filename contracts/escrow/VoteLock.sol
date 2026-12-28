// SPDX-License-Identifier: MIT

pragma solidity 0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/math/SafeMath.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/utils/math/SafeCast.sol";
import "../interfaces/IVoteLock.sol";
import "../libraries/WeekMath.sol";

/**
 * @title VoteLock
 * @notice Lock CRAKE for up to two years. A lock's weight is `amount * weeks left`, it goes down
 * by `amount` every week and reaches zero in the week the lock ends.
 *
 * Whatever a user does in week W counts from week W + 1. The weights of the running week never
 * change, which is what lets FeeDistributor pay out a week's fees by them.
 *
 * Locked CRAKE cannot be transferred. Weights feed the farm boost, the fee shares and off-chain votes.
 */
contract VoteLock is IVoteLock, Ownable, ReentrancyGuard {
    using SafeMath for uint256;
    using SafeERC20 for IERC20;
    using SafeCast for uint256;

    uint256 public constant MIN_WEEKS = 4;
    uint256 public constant MAX_WEEKS = 104;

    struct Lock {
        uint128 amount;
        uint64 end; // first week without weight, tokens are free from its first second
    }

    struct Checkpoint {
        uint64 fromWeek;
        uint64 end;
        uint128 amount;
    }

    IERC20 public immutable token;

    mapping(address => Lock) public locks;
    mapping(address => Checkpoint[]) private _history;

    uint256 public totalLocked;

    /// @notice Emergency switch, lets everyone out before their lock ends. Cannot be undone.
    bool public unlocked;

    // Totals are kept for `epoch`, the last week they were rolled to. That is the coming week
    // after any call that changes a lock.
    uint256 public epoch;
    uint256 private _bias; // sum of amount * weeks left
    uint256 private _slope; // sum of amounts, i.e. what the bias loses per week
    mapping(uint256 => uint256) private _slopeEnds; // week => slope that ends there
    mapping(uint256 => uint256) private _totalWeightAt;

    event Locked(address indexed payer, address indexed user, uint256 amount, uint256 end);
    event Extended(address indexed user, uint256 oldEnd, uint256 newEnd);
    event Withdrawn(address indexed user, uint256 amount);
    event Unlocked();

    constructor(IERC20 token_) {
        token = token_;
        epoch = WeekMath.current().add(1);
    }

    // ---------------------------------------------------------------- locking

    /// @param numWeeks counted from the start of the running week, so the first one is a partial week
    function createLock(uint256 amount, uint256 numWeeks) external nonReentrant {
        require(!unlocked, "VoteLock: unlocked");
        require(amount > 0, "VoteLock: zero amount");
        require(numWeeks >= MIN_WEEKS && numWeeks <= MAX_WEEKS, "VoteLock: bad duration");
        Lock storage lock = locks[msg.sender];
        require(lock.amount == 0, "VoteLock: withdraw first");

        uint256 end = WeekMath.current().add(numWeeks);
        lock.end = end.toUint64();
        _addToLock(msg.sender, msg.sender, amount);
    }

    function increaseAmount(uint256 amount) external nonReentrant {
        require(locks[msg.sender].amount > 0, "VoteLock: no lock");
        _addToLock(msg.sender, msg.sender, amount);
    }

    /// @notice Adds the caller's CRAKE to somebody else's lock.
    function depositFor(address user, uint256 amount) external override nonReentrant {
        require(locks[user].amount > 0, "VoteLock: no lock");
        _addToLock(msg.sender, user, amount);
    }

    /// @notice Moves the end of the lock to `numWeeks` from the running week.
    function extendLock(uint256 numWeeks) external nonReentrant {
        require(!unlocked, "VoteLock: unlocked");
        require(numWeeks <= MAX_WEEKS, "VoteLock: bad duration");
        uint256 next = _roll();

        Lock storage lock = locks[msg.sender];
        uint256 amount = lock.amount;
        uint256 oldEnd = lock.end;
        uint256 newEnd = WeekMath.current().add(numWeeks);
        require(amount > 0, "VoteLock: no lock");
        require(oldEnd > WeekMath.current(), "VoteLock: expired");
        require(newEnd > oldEnd, "VoteLock: not longer");

        // The amount stays the same, only the week it drops out moves.
        _slopeEnds[oldEnd] = _slopeEnds[oldEnd].sub(amount);
        _slopeEnds[newEnd] = _slopeEnds[newEnd].add(amount);
        _bias = _bias.add(amount.mul(newEnd.sub(oldEnd)));
        _totalWeightAt[next] = _bias;

        lock.end = newEnd.toUint64();
        _writeCheckpoint(msg.sender, next, lock);
        emit Extended(msg.sender, oldEnd, newEnd);
    }

    function withdraw() external nonReentrant {
        uint256 next = _roll();
        Lock memory lock = locks[msg.sender];
        require(lock.amount > 0, "VoteLock: no lock");
        require(lock.end <= WeekMath.current() || unlocked, "VoteLock: still locked");

        if (lock.end > next) {
            // only possible after the emergency unlock
            _slopeEnds[lock.end] = _slopeEnds[lock.end].sub(lock.amount);
            _slope = _slope.sub(lock.amount);
            _bias = _bias.sub(uint256(lock.amount).mul(uint256(lock.end).sub(next)));
            _totalWeightAt[next] = _bias;
        }

        delete locks[msg.sender];
        _writeCheckpoint(msg.sender, next, locks[msg.sender]);
        totalLocked = totalLocked.sub(lock.amount);
        token.safeTransfer(msg.sender, lock.amount);
        emit Withdrawn(msg.sender, lock.amount);
    }

    /// @notice Brings the totals up to date. Anyone can call it, all state-changing calls do it too.
    function checkpoint() external override {
        _roll();
    }

    function emergencyUnlock() external onlyOwner {
        unlocked = true;
        emit Unlocked();
    }

    // ---------------------------------------------------------------- views

    function lockEnd(address user) external view override returns (uint256) {
        return locks[user].end;
    }

    function weightOf(address user) external view override returns (uint256) {
        return weightOfAt(user, WeekMath.current());
    }

    /// @notice Weight of `user` in `week`. For weeks after the running one it assumes nothing changes.
    function weightOfAt(address user, uint256 week) public view override returns (uint256) {
        Checkpoint[] storage history = _history[user];

        // last checkpoint with fromWeek <= week
        uint256 low = 0;
        uint256 high = history.length;
        while (low < high) {
            uint256 mid = (low + high) / 2;
            if (history[mid].fromWeek <= week) {
                low = mid + 1;
            } else {
                high = mid;
            }
        }
        if (low == 0) return 0;

        Checkpoint memory cp = history[low - 1];
        if (week >= cp.end) return 0;
        return uint256(cp.amount).mul(uint256(cp.end).sub(week));
    }

    function totalWeight() external view override returns (uint256) {
        return totalWeightAt(WeekMath.current());
    }

    function totalWeightAt(uint256 week) public view override returns (uint256) {
        if (week <= epoch) return _totalWeightAt[week];
        uint256 bias = _bias;
        uint256 slope = _slope;
        for (uint256 w = epoch + 1; w <= week; w++) {
            bias = bias.sub(slope);
            slope = slope.sub(_slopeEnds[w]);
        }
        return bias;
    }

    /// @notice First week in which `user` had weight, 0 if they never locked.
    function firstWeekOf(address user) external view override returns (uint256) {
        Checkpoint[] storage history = _history[user];
        return history.length == 0 ? 0 : history[0].fromWeek;
    }

    // Minimal ERC20-like views so that snapshot-style voting tools can read the lock.
    // One vote is one CRAKE locked for the maximum time.

    function name() external pure returns (string memory) {
        return "Vote-locked CRAKE";
    }

    function symbol() external pure returns (string memory) {
        return "vlCRAKE";
    }

    function decimals() external pure returns (uint8) {
        return 18;
    }

    function balanceOf(address user) external view returns (uint256) {
        return weightOfAt(user, WeekMath.current()) / MAX_WEEKS;
    }

    function totalSupply() external view returns (uint256) {
        return totalWeightAt(WeekMath.current()) / MAX_WEEKS;
    }

    // ---------------------------------------------------------------- internals

    function _addToLock(
        address payer,
        address user,
        uint256 amount
    ) private {
        require(!unlocked, "VoteLock: unlocked");
        require(amount > 0, "VoteLock: zero amount");
        uint256 next = _roll();
        Lock storage lock = locks[user];
        uint256 end = lock.end;
        // a lock that ends next week has no weight left to add to
        require(end > next, "VoteLock: extend first");

        token.safeTransferFrom(payer, address(this), amount);

        lock.amount = uint256(lock.amount).add(amount).toUint128();
        totalLocked = totalLocked.add(amount);

        _slopeEnds[end] = _slopeEnds[end].add(amount);
        _slope = _slope.add(amount);
        _bias = _bias.add(amount.mul(end.sub(next)));
        _totalWeightAt[next] = _bias;

        _writeCheckpoint(user, next, lock);
        emit Locked(payer, user, amount, end);
    }

    /// @dev Rolls the totals to the coming week and returns it.
    function _roll() private returns (uint256 next) {
        next = WeekMath.current().add(1);
        uint256 week = epoch;
        if (week >= next) return next;

        uint256 bias = _bias;
        uint256 slope = _slope;
        while (week < next) {
            week++;
            bias = bias.sub(slope);
            slope = slope.sub(_slopeEnds[week]);
            _totalWeightAt[week] = bias;
        }
        _bias = bias;
        _slope = slope;
        epoch = week;
    }

    function _writeCheckpoint(
        address user,
        uint256 fromWeek,
        Lock memory lock
    ) private {
        Checkpoint[] storage history = _history[user];
        uint256 length = history.length;
        Checkpoint memory cp = Checkpoint(fromWeek.toUint64(), lock.end, lock.amount);
        if (length > 0 && history[length - 1].fromWeek == fromWeek) {
            history[length - 1] = cp;
        } else {
            history.push(cp);
        }
    }
}
