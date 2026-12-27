// SPDX-License-Identifier: MIT

pragma solidity 0.6.12;
pragma experimental ABIEncoderV2;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/math/SafeMath.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/SafeERC20.sol";

/// @notice Linear vesting with a cliff for team and contributors.
contract TeamVesting is Ownable {
    using SafeMath for uint;
    using SafeERC20 for IERC20;

    struct Grant {
        address beneficiary;
        bool revocable;
        uint total;
        uint claimed;
        uint start;
        uint cliff;     // seconds after start
        uint duration;  // seconds after start
        uint revokedAt; // 0 = not revoked
    }

    IERC20 public immutable token;
    Grant[] private grants;
    mapping(address => uint[]) private grantIds;

    event GrantCreated(uint indexed id, address indexed beneficiary, uint total);
    event GrantClaimed(uint indexed id, address indexed beneficiary, uint amount);
    event GrantRevoked(uint indexed id, uint refunded);
    event GrantTransferred(uint indexed id, address indexed from, address indexed to);

    constructor(IERC20 _token) public {
        token = _token;
    }

    function createGrant(
        address beneficiary,
        uint total,
        uint start,
        uint cliff,
        uint duration,
        bool revocable
    ) external onlyOwner returns (uint id) {
        require(beneficiary != address(0), "Vesting: zero beneficiary");
        require(total > 0, "Vesting: zero total");
        require(duration > 0 && cliff <= duration, "Vesting: bad schedule");

        id = grants.length;
        grants.push(Grant(beneficiary, revocable, total, 0, start, cliff, duration, 0));
        grantIds[beneficiary].push(id);
        token.safeTransferFrom(msg.sender, address(this), total);
        emit GrantCreated(id, beneficiary, total);
    }

    // anyone can trigger it, tokens always go to the beneficiary
    function claim(uint id) external returns (uint amount) {
        Grant storage g = grants[id];
        amount = vestedAmount(id).sub(g.claimed);
        g.claimed = g.claimed.add(amount);
        token.safeTransfer(g.beneficiary, amount);
        emit GrantClaimed(id, g.beneficiary, amount);
    }

    /// @notice Stops a grant. What has vested so far stays claimable, the rest goes back to the owner.
    function revoke(uint id) external onlyOwner {
        Grant storage g = grants[id];
        require(g.revocable, "Vesting: not revocable");
        require(g.revokedAt == 0, "Vesting: already revoked");
        uint refund = g.total.sub(vestedAmount(id));
        g.revokedAt = block.timestamp;
        token.safeTransfer(owner(), refund);
        emit GrantRevoked(id, refund);
    }

    /// @notice Lets a beneficiary move to a new wallet.
    function transferGrant(uint id, address to) external {
        Grant storage g = grants[id];
        require(msg.sender == g.beneficiary, "Vesting: not the beneficiary");
        require(to != address(0), "Vesting: zero beneficiary");
        // TODO: remove the id from the old owner's list. grantsOf filters it out for now
        g.beneficiary = to;
        grantIds[to].push(id);
        emit GrantTransferred(id, msg.sender, to);
    }

    function vestedAmount(uint id) public view returns (uint) {
        Grant storage g = grants[id];
        uint t = g.revokedAt == 0 ? block.timestamp : g.revokedAt;
        if (t < g.start.add(g.cliff)) return 0;
        uint elapsed = t.sub(g.start);
        if (elapsed >= g.duration) return g.total;
        return g.total.mul(elapsed).div(g.duration);
    }

    function getGrant(uint id) external view returns (Grant memory) {
        return grants[id];
    }

    function grantCount() external view returns (uint) {
        return grants.length;
    }

    /// @dev for the UI, not meant to be called on chain
    function grantsOf(address beneficiary) external view returns (uint[] memory ids, Grant[] memory list) {
        uint[] storage all = grantIds[beneficiary];
        uint n;
        for (uint i = 0; i < all.length; i++) {
            if (_listedOnce(all, i, beneficiary)) n++;
        }
        ids = new uint[](n);
        list = new Grant[](n);
        n = 0;
        for (uint i = 0; i < all.length; i++) {
            if (!_listedOnce(all, i, beneficiary)) continue;
            ids[n] = all[i];
            list[n] = grants[all[i]];
            n++;
        }
    }

    // a grant that went back and forth is in the list more than once
    function _listedOnce(uint[] storage all, uint index, address beneficiary) private view returns (bool) {
        if (grants[all[index]].beneficiary != beneficiary) return false;
        for (uint i = 0; i < index; i++) {
            if (all[i] == all[index]) return false;
        }
        return true;
    }
}
