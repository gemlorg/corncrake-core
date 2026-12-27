// SPDX-License-Identifier: MIT

pragma solidity 0.6.12;

import "./MockERC20.sol";

/// @dev Burns 1% of every transfer.
contract MockFeeERC20 is MockERC20 {
    constructor() public MockERC20("Fee on transfer", "FOT", 18) {}

    function _transfer(
        address from,
        address to,
        uint256 amount
    ) internal override {
        uint256 fee = amount / 100;
        _burn(from, fee);
        super._transfer(from, to, amount - fee);
    }
}
