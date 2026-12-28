// SPDX-License-Identifier: MIT

pragma solidity 0.8.19;

import "@openzeppelin/contracts/utils/math/Math.sol";
import "@openzeppelin/contracts/utils/math/SafeMath.sol";

/**
 * @dev Every stake counts for at least 40% of its size. The remaining 60% of the pool are shared out
 * by vote-lock weight, and nobody counts for more than their stake. That makes the best boost 2.5x.
 */
library BoostMath {
    using SafeMath for uint256;

    uint256 internal constant BASE_PERCENT = 40;

    function workingStake(
        uint256 stake,
        uint256 poolStake,
        uint256 weight,
        uint256 totalWeight
    ) internal pure returns (uint256) {
        uint256 working = stake.mul(BASE_PERCENT).div(100);
        if (totalWeight > 0) {
            uint256 shared = poolStake.mul(100 - BASE_PERCENT).div(100);
            working = working.add(shared.mul(weight).div(totalWeight));
        }
        return Math.min(working, stake);
    }
}
