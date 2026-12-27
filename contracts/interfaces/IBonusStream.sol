// SPDX-License-Identifier: MIT

pragma solidity >=0.6.12 <0.9.0;

interface IBonusStream {
    function farm() external view returns (address);

    function pid() external view returns (uint256);

    function periodFinish() external view returns (uint256);

    function pendingOf(address user) external view returns (uint256);

    /// @notice Called by the farm with the user's full stake after every change.
    function onStakeChange(address user, uint256 newStake) external;
}
