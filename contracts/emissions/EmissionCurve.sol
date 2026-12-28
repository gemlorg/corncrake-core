// SPDX-License-Identifier: MIT

pragma solidity 0.8.19;

import "@openzeppelin/contracts/utils/math/Math.sol";
import "@openzeppelin/contracts/utils/math/SafeMath.sol";
import "../vendor/abdk/ABDKMath64x64.sol";

/**
 * @dev Emission rate that is constant within a period and drops by a fixed factor
 * from one period to the next. Amounts are `rate * seconds` with an integer rate,
 * so splitting a range at any point gives the same total.
 */
library EmissionCurve {
    using SafeMath for uint256;

    uint256 internal constant PERIOD = 4 weeks;

    struct Curve {
        uint256 start;
        uint256 initialRate; // CRAKE wei per second in period 0
        int128 decay; // 64.64, below one
    }

    function rateInPeriod(Curve memory curve, uint256 period) internal pure returns (uint256) {
        return ABDKMath64x64.mulu(ABDKMath64x64.pow(curve.decay, period), curve.initialRate);
    }

    function emittedBetween(
        Curve memory curve,
        uint256 from,
        uint256 to
    ) internal pure returns (uint256 amount) {
        from = Math.max(from, curve.start);
        while (from < to) {
            uint256 period = from.sub(curve.start).div(PERIOD);
            uint256 periodEnd = curve.start.add(period.add(1).mul(PERIOD));
            uint256 upTo = Math.min(to, periodEnd);
            amount = amount.add(rateInPeriod(curve, period).mul(upTo.sub(from)));
            from = upTo;
        }
    }
}
