const { expect } = require("chai");
const { ethers } = require("hardhat");
const { deploy } = require("../scripts/lib/deploy-core");
const { DAY, WEEK, now, increaseTo } = require("./helpers/time");

const { parseEther } = ethers.utils;
const PERIOD = 4 * WEEK;

describe("EmissionsController", () => {
  let crake, emissions, start, owner, treasury, farm, alice;
  const rate = parseEther("1");

  beforeEach(async () => {
    [owner, treasury, farm, alice] = await ethers.getSigners();
    crake = await deploy("CrakeToken", owner.address, 0);
    start = (await now()) + DAY;
    emissions = await deploy("EmissionsController", crake.address, treasury.address, start, rate, 9000, 7500);
    await emissions.setFarm(farm.address);
    await crake.setMinterAllowance(emissions.address, parseEther("10000000"));
  });

  it("emits nothing before the start", async () => {
    expect(await emissions.emittedBetween(start - DAY, start)).to.equal(0);
    expect(await emissions.currentRate()).to.equal(0);
  });

  it("drops the rate every period", async () => {
    const first = await emissions.emittedBetween(start, start + PERIOD);
    const second = await emissions.emittedBetween(start + PERIOD, start + 2 * PERIOD);
    expect(first).to.equal(rate.mul(PERIOD));
    // 64.64 rounding
    expect(second.sub(first.mul(9).div(10)).abs()).to.be.lt(PERIOD * 10);
  });

  it("does not depend on how a range is split", async () => {
    const points = [0, 13, PERIOD - 1, PERIOD, PERIOD + 5 * DAY, 3 * PERIOD + 7, 5 * PERIOD];
    let sum = ethers.constants.Zero;
    for (let i = 1; i < points.length; i++) {
      sum = sum.add(await emissions.emittedBetween(start + points[i - 1], start + points[i]));
    }
    expect(sum).to.equal(await emissions.emittedBetween(start, start + 5 * PERIOD));
  });

  it("stops at the end time", async () => {
    const end = start + 10 * DAY;
    await emissions.setEndTime(end);
    expect(await emissions.emittedBetween(start, start + PERIOD)).to.equal(rate.mul(10 * DAY));
    await increaseTo(end);
    await expect(emissions.setEndTime(end + DAY)).to.be.revertedWith("Emissions: already ended");
  });

  it("mints the treasury's quarter", async () => {
    await increaseTo(start + 2 * DAY);
    await emissions.connect(alice).mintTreasury();
    const elapsed = (await now()) - start;
    expect(await crake.balanceOf(treasury.address)).to.equal(rate.mul(elapsed).div(4));
  });

  it("only lets the farm mint, and only within the budget", async () => {
    await expect(emissions.connect(alice).mintFarm(1)).to.be.revertedWith("Emissions: not the farm");
    await crake.setMinterAllowance(emissions.address, 100);
    await emissions.connect(farm).mintFarm(70);
    await emissions.connect(farm).mintFarm(70);
    expect(await crake.balanceOf(farm.address)).to.equal(100);
  });

  it("cannot get a second farm", async () => {
    await expect(emissions.setFarm(alice.address)).to.be.revertedWith("Emissions: farm already set");
  });
});
