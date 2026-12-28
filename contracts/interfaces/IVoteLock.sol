// SPDX-License-Identifier: MIT

pragma solidity 0.8.19;

interface IVoteLock {
    function checkpoint() external;

    function depositFor(address user, uint256 amount) external;

    function lockEnd(address user) external view returns (uint256);

    function firstWeekOf(address user) external view returns (uint256);

    function weightOf(address user) external view returns (uint256);

    function weightOfAt(address user, uint256 week) external view returns (uint256);

    function totalWeight() external view returns (uint256);

    function totalWeightAt(uint256 week) external view returns (uint256);
}
