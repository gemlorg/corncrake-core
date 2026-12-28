// SPDX-License-Identifier: MIT

pragma solidity 0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";
import "@openzeppelin/contracts/utils/math/SafeMath.sol";
import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/ERC20Burnable.sol";

/**
 * @title CrakeToken
 * @notice CRAKE. Minting is split between minters, each with its own budget.
 */
contract CrakeToken is ERC20, ERC20Burnable, ERC20Permit, Ownable {
    using SafeMath for uint256;

    uint256 public constant MAX_MINTED = 100000000e18;

    /// @notice Everything ever minted. Burning does not make room for new tokens.
    uint256 public totalMinted;

    /// @notice How much each minter may still mint.
    mapping(address => uint256) public minterAllowance;

    event MinterAllowanceSet(address indexed minter, uint256 allowance);

    constructor(address treasury, uint256 initialSupply) ERC20("Corncrake", "CRAKE") ERC20Permit("Corncrake") {
        _mintCapped(treasury, initialSupply);
    }

    function setMinterAllowance(address minter, uint256 allowance_) external onlyOwner {
        minterAllowance[minter] = allowance_;
        emit MinterAllowanceSet(minter, allowance_);
    }

    function mint(address to, uint256 amount) external {
        minterAllowance[msg.sender] = minterAllowance[msg.sender].sub(amount, "CRAKE: minter allowance");
        _mintCapped(to, amount);
    }

    function _mintCapped(address to, uint256 amount) private {
        totalMinted = totalMinted.add(amount);
        require(totalMinted <= MAX_MINTED, "CRAKE: cap");
        _mint(to, amount);
    }
}
