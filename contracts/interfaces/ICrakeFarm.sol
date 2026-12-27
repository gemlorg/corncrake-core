// SPDX-License-Identifier: MIT

pragma solidity >=0.6.12 <0.9.0;

interface ICrakeFarm {
    function poolLength() external view returns (uint256);

    function bonusOf(uint256 pid) external view returns (address);
}
