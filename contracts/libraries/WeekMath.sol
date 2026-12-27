// SPDX-License-Identifier: MIT

pragma solidity >=0.6.12 <0.9.0;

/// @dev Weeks are counted from the unix epoch, so they roll over on Thursday 00:00 UTC.
library WeekMath {
    uint256 internal constant WEEK = 7 days;

    function current() internal view returns (uint256) {
        return block.timestamp / WEEK;
    }

    function startOf(uint256 week) internal pure returns (uint256) {
        return week * WEEK;
    }
}
