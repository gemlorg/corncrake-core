// SPDX-License-Identifier: MIT

pragma solidity 0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/math/Math.sol";
import "@openzeppelin/contracts/utils/math/SafeMath.sol";
import "./EmissionCurve.sol";
import "../interfaces/ICrakeToken.sol";
import "../interfaces/IEmissionsController.sol";
import "../vendor/abdk/ABDKMath64x64.sol";

/**
 * @title EmissionsController
 * @notice Owns the CRAKE minting budget and splits emissions between the farm and the treasury.
 */
contract EmissionsController is IEmissionsController, Ownable {
    using SafeMath for uint256;
    using EmissionCurve for EmissionCurve.Curve;

    uint256 private constant BPS = 10000;

    ICrakeToken public immutable token;

    /// @notice Part of the emissions that goes to the farm. Fixed for good: pools settle lazily,
    /// so changing it would also change what they earned since their last update.
    uint256 public immutable farmBps;

    EmissionCurve.Curve public curve;

    /// @notice No emissions after this moment.
    uint256 public endTime = type(uint256).max;

    address public farm;
    address public treasury;
    uint256 public treasuryMintedUntil;

    event FarmSet(address indexed farm);
    event TreasurySet(address indexed treasury);
    event EndTimeSet(uint256 endTime);
    event TreasuryMinted(address indexed treasury, uint256 amount);

    constructor(
        ICrakeToken token_,
        address treasury_,
        uint256 start,
        uint256 initialRate,
        uint256 decayBps,
        uint256 farmBps_
    ) {
        require(start >= block.timestamp, "Emissions: start in the past");
        require(decayBps > 0 && decayBps < BPS, "Emissions: bad decay");
        require(farmBps_ <= BPS, "Emissions: bad farm share");
        require(treasury_ != address(0), "Emissions: zero treasury");
        token = token_;
        treasury = treasury_;
        farmBps = farmBps_;
        curve = EmissionCurve.Curve(start, initialRate, ABDKMath64x64.divu(decayBps, BPS));
        treasuryMintedUntil = start;
    }

    modifier onlyFarm() {
        require(msg.sender == farm, "Emissions: not the farm");
        _;
    }

    /// @notice Can only be done once, there is one farm.
    function setFarm(address farm_) external onlyOwner {
        require(farm == address(0), "Emissions: farm already set");
        require(farm_ != address(0), "Emissions: zero farm");
        farm = farm_;
        emit FarmSet(farm_);
    }

    function setTreasury(address treasury_) external onlyOwner {
        require(treasury_ != address(0), "Emissions: zero treasury");
        treasury = treasury_;
        emit TreasurySet(treasury_);
    }

    /**
     * @notice Schedules the end of emissions. It may be moved while it is still ahead, but
     * never into the past and never after it has been reached, because pools that have not been
     * updated in a while still count on the time before it.
     */
    function setEndTime(uint256 endTime_) external onlyOwner {
        require(endTime > block.timestamp, "Emissions: already ended");
        require(endTime_ >= block.timestamp, "Emissions: end in the past");
        endTime = endTime_;
        emit EndTimeSet(endTime_);
    }

    /// @notice Current total rate, farm and treasury together.
    function currentRate() external view returns (uint256) {
        EmissionCurve.Curve memory c = curve;
        if (block.timestamp < c.start || block.timestamp >= endTime) return 0;
        return c.rateInPeriod((block.timestamp - c.start) / EmissionCurve.PERIOD);
    }

    function emittedBetween(uint256 from, uint256 to) public view returns (uint256) {
        return curve.emittedBetween(from, Math.min(to, endTime));
    }

    function farmEmissionBetween(uint256 from, uint256 to) external view override returns (uint256) {
        return emittedBetween(from, to).mul(farmBps).div(BPS);
    }

    function mintFarm(uint256 amount) external override onlyFarm returns (uint256) {
        return _mintUpToBudget(msg.sender, amount);
    }

    /// @notice Mints the treasury's part up to now. Anyone can call it.
    function mintTreasury() external {
        uint256 emitted = emittedBetween(treasuryMintedUntil, block.timestamp);
        treasuryMintedUntil = Math.max(treasuryMintedUntil, block.timestamp);
        uint256 minted = _mintUpToBudget(treasury, emitted.mul(BPS - farmBps).div(BPS));
        emit TreasuryMinted(treasury, minted);
    }

    /// @dev Running out of budget must not brick the farm, so mint what is left and report it.
    function _mintUpToBudget(address to, uint256 amount) private returns (uint256 minted) {
        minted = Math.min(amount, token.minterAllowance(address(this)));
        if (minted > 0) {
            token.mint(to, minted);
        }
    }
}
