// SPDX-License-Identifier: MIT

pragma solidity 0.8.19;

import "@openzeppelin/contracts/utils/math/SafeMath.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "./BoostMath.sol";
import "./FarmAdmin.sol";
import "../interfaces/IEmissionsController.sol";
import "../interfaces/IRewardVester.sol";
import "../interfaces/IVoteLock.sol";

/**
 * @title CrakeFarm
 * @notice Stake LP tokens, earn CRAKE. How much a stake earns depends on the owner's vote lock.
 *
 * Rewards are shared by `working` stake, not by the staked amount. `working` is worked out whenever
 * a position is touched and stays as it is in between, although the lock behind it decays. Anyone can
 * call refreshBoost on a position to bring it up to date.
 */
contract CrakeFarm is FarmAdmin, ReentrancyGuard {
    using SafeMath for uint256;
    using SafeERC20 for IERC20;

    uint256 private constant ACC_PRECISION = 1e18;

    struct UserInfo {
        uint256 amount;
        uint256 working;
        uint256 accPaid; // accRewardPerShare up to which the user has been paid
    }

    IERC20 public immutable crake;
    IEmissionsController public immutable emissions;
    IVoteLock public immutable voteLock;
    IRewardVester public immutable vester;

    // pid => user
    mapping(uint256 => mapping(address => UserInfo)) public userInfo;

    event Deposit(address indexed user, uint256 indexed pid, uint256 amount);
    event Withdraw(address indexed user, uint256 indexed pid, uint256 amount);
    event EmergencyWithdraw(address indexed user, uint256 indexed pid, uint256 amount);
    event Harvest(address indexed user, uint256 indexed pid, uint256 liquid, uint256 vesting);
    event BoostRefreshed(address indexed user, uint256 indexed pid, uint256 working);

    constructor(
        IERC20 crake_,
        IEmissionsController emissions_,
        IVoteLock voteLock_,
        IRewardVester vester_
    ) {
        crake = crake_;
        emissions = emissions_;
        voteLock = voteLock_;
        vester = vester_;
    }

    function deposit(uint256 pid, uint256 amount) external {
        depositFor(pid, msg.sender, amount);
    }

    /// @notice Stakes the caller's tokens in the name of `user`. Used by zaps.
    function depositFor(
        uint256 pid,
        address user,
        uint256 amount
    ) public nonReentrant whenNotPaused {
        IERC20 stakeToken = poolInfo[pid].stakeToken;
        // some LP tokens take a fee on transfer
        uint256 balanceBefore = stakeToken.balanceOf(address(this));
        stakeToken.safeTransferFrom(msg.sender, address(this), amount);
        uint256 received = stakeToken.balanceOf(address(this)).sub(balanceBefore);

        _updatePosition(pid, user, userInfo[pid][user].amount.add(received));
        emit Deposit(user, pid, received);
    }

    function withdraw(uint256 pid, uint256 amount) external nonReentrant {
        uint256 staked = userInfo[pid][msg.sender].amount;
        require(amount <= staked, "Farm: more than staked");
        _updatePosition(pid, msg.sender, staked - amount);
        poolInfo[pid].stakeToken.safeTransfer(msg.sender, amount);
        emit Withdraw(msg.sender, pid, amount);
    }

    function harvest(uint256[] calldata pids) external nonReentrant {
        for (uint256 i = 0; i < pids.length; i++) {
            _updatePosition(pids[i], msg.sender, userInfo[pids[i]][msg.sender].amount);
        }
    }

    /// @notice Harvests for `user` and recalculates their boost from the current vote lock.
    function refreshBoost(uint256 pid, address user) external nonReentrant {
        _updatePosition(pid, user, userInfo[pid][user].amount);
        emit BoostRefreshed(user, pid, userInfo[pid][user].working);
    }

    /// @notice Gives the stake back and forgets about rewards that were not harvested.
    /// Only talks to the stake token, so it works no matter what state everything else is in.
    function emergencyWithdraw(uint256 pid) external nonReentrant {
        PoolInfo storage pool = poolInfo[pid];
        UserInfo storage user = userInfo[pid][msg.sender];
        uint256 amount = user.amount;

        pool.totalStaked = pool.totalStaked.sub(amount);
        pool.workingSupply = pool.workingSupply.sub(user.working);
        delete userInfo[pid][msg.sender];

        pool.stakeToken.safeTransfer(msg.sender, amount);
        emit EmergencyWithdraw(msg.sender, pid, amount);
    }

    /// @notice Unharvested CRAKE of `account`, before the split into liquid and vesting.
    function pendingReward(uint256 pid, address account) external view returns (uint256) {
        PoolInfo storage pool = poolInfo[pid];
        UserInfo storage user = userInfo[pid][account];
        uint256 acc = pool.accRewardPerShare;
        if (block.timestamp > pool.lastRewardTime && pool.workingSupply > 0 && totalAllocPoint > 0) {
            uint256 reward = _poolReward(pool);
            acc = acc.add(reward.mul(ACC_PRECISION).div(pool.workingSupply));
        }
        return user.working.mul(acc.sub(user.accPaid)).div(ACC_PRECISION);
    }

    function massUpdatePools() public override {
        for (uint256 pid = 0; pid < poolInfo.length; pid++) {
            updatePool(pid);
        }
    }

    function updatePool(uint256 pid) public {
        PoolInfo storage pool = poolInfo[pid];
        if (block.timestamp <= pool.lastRewardTime) return;
        if (pool.workingSupply > 0 && pool.allocPoint > 0) {
            uint256 minted = emissions.mintFarm(_poolReward(pool));
            pool.accRewardPerShare = pool.accRewardPerShare.add(minted.mul(ACC_PRECISION).div(pool.workingSupply));
        }
        // nobody staked: what would have been emitted is never minted
        pool.lastRewardTime = block.timestamp;
    }

    function _poolReward(PoolInfo storage pool) private view returns (uint256) {
        return
            emissions.farmEmissionBetween(pool.lastRewardTime, block.timestamp).mul(pool.allocPoint).div(
                totalAllocPoint
            );
    }

    /// @dev The one place where positions change. Settles rewards at the old working stake, then
    /// moves the position to `newAmount` and recalculates its boost.
    function _updatePosition(
        uint256 pid,
        address account,
        uint256 newAmount
    ) private {
        updatePool(pid);
        PoolInfo storage pool = poolInfo[pid];
        UserInfo storage user = userInfo[pid][account];

        uint256 pending = user.working.mul(pool.accRewardPerShare.sub(user.accPaid)).div(ACC_PRECISION);
        user.accPaid = pool.accRewardPerShare;

        pool.totalStaked = pool.totalStaked.sub(user.amount).add(newAmount);
        user.amount = newAmount;

        uint256 working = BoostMath.workingStake(
            newAmount,
            pool.totalStaked,
            voteLock.weightOf(account),
            voteLock.totalWeight()
        );
        pool.workingSupply = pool.workingSupply.sub(user.working).add(working);
        user.working = working;

        if (address(pool.bonus) != address(0)) {
            pool.bonus.onStakeChange(account, newAmount);
        }
        if (pending > 0) {
            _payReward(pid, account, pending);
        }
    }

    function _payReward(
        uint256 pid,
        address account,
        uint256 amount
    ) private {
        uint256 liquid = amount.mul(liquidBps).div(10000);
        uint256 vesting = amount.sub(liquid);
        crake.safeTransfer(account, liquid);
        if (vesting > 0) {
            crake.safeTransfer(address(vester), vesting);
            vester.notifyReward(account, vesting);
        }
        emit Harvest(account, pid, liquid, vesting);
    }
}
