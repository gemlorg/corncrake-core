// SPDX-License-Identifier: MIT

pragma solidity 0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/math/SafeMath.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/security/Pausable.sol";
import "../interfaces/IBonusStream.sol";
import "../interfaces/ICrakeFarm.sol";

/// @dev Pool registry and everything the owner can do with it.
abstract contract FarmAdmin is ICrakeFarm, Ownable, Pausable {
    using SafeMath for uint256;

    struct PoolInfo {
        IERC20 stakeToken;
        uint256 allocPoint;
        uint256 lastRewardTime;
        uint256 accRewardPerShare; // times ACC_PRECISION
        uint256 totalStaked;
        uint256 workingSupply; // sum of UserInfo.working
        IBonusStream bonus; // optional second reward, zero if none
    }

    uint256 public constant MIN_LIQUID_BPS = 2500;

    PoolInfo[] public poolInfo;
    mapping(address => bool) public poolExists;
    mapping(address => bool) public bonusUsed;
    uint256 public totalAllocPoint;

    /// @notice Part of a harvest that is paid out right away, the rest goes to the vester.
    uint256 public liquidBps = 3000;

    event PoolAdded(uint256 indexed pid, address indexed stakeToken, uint256 allocPoint);
    event PoolSet(uint256 indexed pid, uint256 allocPoint);
    event BonusSet(uint256 indexed pid, address indexed bonus);
    event LiquidBpsSet(uint256 liquidBps);

    function poolLength() external view override returns (uint256) {
        return poolInfo.length;
    }

    function bonusOf(uint256 pid) external view override returns (address) {
        return address(poolInfo[pid].bonus);
    }

    // Rewards are priced off totalAllocPoint, so all pools have to be settled before it moves.
    function add(IERC20 stakeToken, uint256 allocPoint) external onlyOwner {
        require(address(stakeToken) != address(0), "Farm: zero token");
        require(!poolExists[address(stakeToken)], "Farm: pool exists");
        massUpdatePools();
        poolExists[address(stakeToken)] = true;
        totalAllocPoint = totalAllocPoint.add(allocPoint);
        poolInfo.push(PoolInfo(stakeToken, allocPoint, block.timestamp, 0, 0, 0, IBonusStream(address(0))));
        emit PoolAdded(poolInfo.length - 1, address(stakeToken), allocPoint);
    }

    function set(uint256 pid, uint256 allocPoint) external onlyOwner {
        massUpdatePools();
        totalAllocPoint = totalAllocPoint.sub(poolInfo[pid].allocPoint).add(allocPoint);
        poolInfo[pid].allocPoint = allocPoint;
        emit PoolSet(pid, allocPoint);
    }

    /**
     * @notice Attaches a bonus stream to a pool, or detaches the finished one with the zero address.
     * People who already have a stake are picked up the next time their position is touched, see
     * refreshBoost.
     */
    function setBonus(uint256 pid, IBonusStream bonus) external onlyOwner {
        PoolInfo storage pool = poolInfo[pid];
        if (address(pool.bonus) != address(0)) {
            require(pool.bonus.periodFinish() <= block.timestamp, "Farm: bonus still running");
        }
        if (address(bonus) != address(0)) {
            require(bonus.farm() == address(this) && bonus.pid() == pid, "Farm: wrong bonus");
            // a detached stream misses stake changes, so it can't come back
            require(!bonusUsed[address(bonus)], "Farm: bonus used before");
            bonusUsed[address(bonus)] = true;
        }
        pool.bonus = bonus;
        emit BonusSet(pid, address(bonus));
    }

    /// @notice Applies to everything harvested from now on, including rewards already earned.
    function setLiquidBps(uint256 liquidBps_) external onlyOwner {
        require(liquidBps_ >= MIN_LIQUID_BPS && liquidBps_ <= 10000, "Farm: bad liquid share");
        liquidBps = liquidBps_;
        emit LiquidBpsSet(liquidBps_);
    }

    /// @notice Pausing stops deposits only. Harvests and withdrawals always work.
    function pause() external onlyOwner {
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    function massUpdatePools() public virtual;
}
