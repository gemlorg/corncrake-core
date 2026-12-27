// SPDX-License-Identifier: MIT

pragma solidity 0.8.19;

import {IBonusStream} from "../interfaces/IBonusStream.sol";

/// @dev A bonus stream that stops working once `setBroken` is called.
contract MockBrokenBonus is IBonusStream {
    address public immutable override farm;
    uint256 public immutable override pid;
    uint256 public override periodFinish;
    bool public broken;

    constructor(address farm_, uint256 pid_) {
        farm = farm_;
        pid = pid_;
    }

    function setBroken(bool broken_) external {
        broken = broken_;
    }

    function onStakeChange(address, uint256) external view override {
        require(!broken, "MockBrokenBonus: broken");
    }

    function pendingOf(address) external pure override returns (uint256) {
        return 0;
    }
}
