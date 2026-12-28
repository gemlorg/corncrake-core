// SPDX-License-Identifier: MIT

pragma solidity 0.8.19;

interface ICrakeToken {
    function mint(address to, uint256 amount) external;

    function minterAllowance(address minter) external view returns (uint256);

    function totalMinted() external view returns (uint256);

    function MAX_MINTED() external view returns (uint256);
}
