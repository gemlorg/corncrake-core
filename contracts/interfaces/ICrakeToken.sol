// SPDX-License-Identifier: MIT

pragma solidity >=0.6.12 <0.9.0;

interface ICrakeToken {
    function mint(address to, uint256 amount) external;

    function minterAllowance(address minter) external view returns (uint256);

    function totalMinted() external view returns (uint256);

    function MAX_MINTED() external view returns (uint256);
}
