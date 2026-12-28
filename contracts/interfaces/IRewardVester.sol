// SPDX-License-Identifier: MIT

pragma solidity 0.8.19;

interface IRewardVester {
    /// @dev the farm transfers the tokens first and calls this right after
    function notifyReward(address user, uint256 amount) external;

    function pendingOf(address user) external view returns (uint256 vested, uint256 unvested);
}
