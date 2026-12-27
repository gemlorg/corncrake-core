// SPDX-License-Identifier: MIT

pragma solidity >=0.6.12 <0.9.0;

interface IEmissionsController {
    /// @notice CRAKE owed to the farm as a whole for the given time range.
    function farmEmissionBetween(uint256 from, uint256 to) external view returns (uint256);

    /// @notice Mints up to `amount` to the farm. Returns what was really minted.
    function mintFarm(uint256 amount) external returns (uint256);
}
