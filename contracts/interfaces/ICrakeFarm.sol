// SPDX-License-Identifier: MIT

pragma solidity 0.8.19;

interface ICrakeFarm {
    function poolLength() external view returns (uint256);

    function bonusOf(uint256 pid) external view returns (address);
}
