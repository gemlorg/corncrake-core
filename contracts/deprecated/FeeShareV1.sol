// SPDX-License-Identifier: GPL-3.0-or-later

pragma solidity 0.6.12;

import '@openzeppelin/contracts/math/SafeMath.sol';
import '@openzeppelin/contracts/token/ERC20/IERC20.sol';
import '../vendor/uniswap/TransferHelper.sol';

// DEPRECATED: use VoteLock + FeeDistributor. Stake CRAKE without a lock, get a share of one fee token.
// Not part of scripts/deploy.js.
// TODO: remove together with vendor/uniswap, nothing else uses it
contract FeeShareV1 {
    using SafeMath for uint;

    address public immutable crake;
    address public immutable feeToken;

    uint public totalStaked;
    uint public accFeePerShare; // * 1e18
    mapping(address => uint) public staked;
    mapping(address => uint) public accPaid;
    mapping(address => uint) public owed;

    event Staked(address indexed user, uint amount);
    event Unstaked(address indexed user, uint amount);
    event FeesAdded(uint amount);
    event FeesPaid(address indexed user, uint amount);

    constructor(address _crake, address _feeToken) public {
        require(_crake != _feeToken, 'FeeShare: SAME_TOKEN');
        crake = _crake;
        feeToken = _feeToken;
    }

    function stake(uint amount) external {
        _settle(msg.sender);
        totalStaked = totalStaked.add(amount);
        staked[msg.sender] = staked[msg.sender].add(amount);
        TransferHelper.safeTransferFrom(crake, msg.sender, address(this), amount);
        emit Staked(msg.sender, amount);
    }

    function unstake(uint amount) external {
        _settle(msg.sender);
        staked[msg.sender] = staked[msg.sender].sub(amount, 'FeeShare: INSUFFICIENT_STAKE');
        totalStaked = totalStaked.sub(amount);
        TransferHelper.safeTransfer(crake, msg.sender, amount);
        emit Unstaked(msg.sender, amount);
    }

    function addFees(uint amount) external {
        require(totalStaked > 0, 'FeeShare: NOBODY_STAKED');
        accFeePerShare = accFeePerShare.add(amount.mul(1e18).div(totalStaked));
        TransferHelper.safeTransferFrom(feeToken, msg.sender, address(this), amount);
        emit FeesAdded(amount);
    }

    function claimFees() external {
        _settle(msg.sender);
        uint amount = owed[msg.sender];
        owed[msg.sender] = 0;
        TransferHelper.safeTransfer(feeToken, msg.sender, amount);
        emit FeesPaid(msg.sender, amount);
    }

    function _settle(address user) private {
        uint acc = accFeePerShare;
        owed[user] = owed[user].add(staked[user].mul(acc.sub(accPaid[user])).div(1e18));
        accPaid[user] = acc;
    }
}
