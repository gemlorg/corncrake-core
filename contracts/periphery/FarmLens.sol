// SPDX-License-Identifier: MIT

pragma solidity 0.6.12;
pragma experimental ABIEncoderV2;

import "@openzeppelin/contracts/math/SafeMath.sol";
import "../farm/CrakeFarm.sol";
import "../interfaces/IBonusStream.sol";
import "../interfaces/IVoteLock.sol";

/// @notice Read-only helper for the frontend: everything about a user in one call.
contract FarmLens {
    using SafeMath for uint;

    struct PoolView {
        address stakeToken;
        uint allocPoint;
        uint totalStaked;
        uint workingSupply;
        uint rewardPerSecond; // CRAKE, right now
        address bonus;
    }

    struct PositionView {
        uint pid;
        uint staked;
        uint working;
        uint boostBps; // 10000 = no boost, 25000 = best
        uint pendingCrake;
        uint pendingBonus;
    }

    struct UserView {
        PositionView[] positions;
        uint vested;
        uint unvested;
        uint lockEnd;
        uint lockWeight;
    }

    CrakeFarm public immutable farm;

    constructor(CrakeFarm _farm) public {
        farm = _farm;
    }

    function pools() external view returns (PoolView[] memory list) {
        uint n = farm.poolLength();
        uint total = farm.totalAllocPoint();
        uint rate = farm.emissions().farmEmissionBetween(block.timestamp, block.timestamp + 1);
        list = new PoolView[](n);
        for (uint pid = 0; pid < n; pid++) {
            (IERC20 stakeToken, uint allocPoint, , , uint totalStaked, uint workingSupply, IBonusStream bonus) = farm
                .poolInfo(pid);
            list[pid] = PoolView(
                address(stakeToken),
                allocPoint,
                totalStaked,
                workingSupply,
                total == 0 ? 0 : rate.mul(allocPoint).div(total),
                address(bonus)
            );
        }
    }

    function user(address account) external view returns (UserView memory v) {
        uint n = farm.poolLength();
        v.positions = new PositionView[](n);
        for (uint pid = 0; pid < n; pid++) {
            v.positions[pid] = _position(pid, account);
        }
        (v.vested, v.unvested) = farm.vester().pendingOf(account);
        IVoteLock voteLock = farm.voteLock();
        v.lockEnd = voteLock.lockEnd(account);
        v.lockWeight = voteLock.weightOf(account);
    }

    function _position(uint pid, address account) private view returns (PositionView memory p) {
        p.pid = pid;
        (p.staked, p.working, ) = farm.userInfo(pid, account);
        if (p.staked > 0) {
            // 40% working is the unboosted baseline
            p.boostBps = p.working.mul(25000).div(p.staked);
        }
        p.pendingCrake = farm.pendingReward(pid, account);
        address bonus = farm.bonusOf(pid);
        if (bonus != address(0)) {
            p.pendingBonus = IBonusStream(bonus).pendingOf(account);
        }
    }
}
