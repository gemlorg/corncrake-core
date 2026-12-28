// SPDX-License-Identifier: MIT

pragma solidity 0.8.19;

interface IFeeDistributor {
    function fund(address token, uint256 amount) external;
}
