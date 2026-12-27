const { expect } = require("chai");
const { ethers } = require("hardhat");
const { deploy } = require("../scripts/lib/deploy-core");
const { coreFixture } = require("./helpers/fixture");
const { DAY, increase } = require("./helpers/time");

const { parseEther } = ethers.utils;

describe("BonusStream", () => {
  let farm, bonus, reward, owner, alice, bob;

  beforeEach(async () => {
    ({ farm, owner, alice, bob } = await coreFixture());
    reward = await deploy("MockERC20", "Bonus", "BNS", 6);
    await reward.mint(owner.address, 10_000e6);
    bonus = await deploy("BonusStream", farm.address, 0, reward.address);
    await reward.approve(bonus.address, 10_000e6);
  });

  it("has to be attached before it is funded", async () => {
    await expect(bonus.fund(1000, DAY)).to.be.revertedWith("NotAttached");
    await expect(farm.setBonus(0, bonus.address)).to.emit(farm, "BonusSet");
    await bonus.fund(1000, DAY);
  });

  it("streams by stake, with or without a vote lock", async () => {
    await farm.setBonus(0, bonus.address);
    await farm.connect(alice).deposit(0, parseEther("300"));
    await farm.connect(bob).deposit(0, parseEther("100"));
    await bonus.fund(400e6, 10 * DAY);
    await increase(11 * DAY);
    await bonus.connect(alice).claim();
    await bonus.connect(bob).claim();
    expect(await reward.balanceOf(alice.address)).to.be.within(300e6 - 1, 300e6);
    expect(await reward.balanceOf(bob.address)).to.be.within(100e6 - 1, 100e6);
  });

  it("follows withdrawals", async () => {
    await farm.setBonus(0, bonus.address);
    await farm.connect(alice).deposit(0, parseEther("100"));
    await bonus.fund(400e6, 10 * DAY);
    await increase(5 * DAY);
    await farm.connect(alice).withdraw(0, parseEther("100"));
    expect(await bonus.totalStake()).to.equal(0);
    const pending = await bonus.pendingOf(alice.address);
    expect(pending).to.be.within(199e6, 201e6);
    await increase(6 * DAY);
    expect(await bonus.pendingOf(alice.address)).to.equal(pending);
    // the second half went to nobody
    await bonus.recoverIdle(owner.address);
    await bonus.connect(alice).claim();
    expect(await reward.balanceOf(bonus.address)).to.be.lte(2);
  });

  it("picks up older stakes when they are refreshed", async () => {
    await farm.connect(alice).deposit(0, parseEther("100"));
    await farm.setBonus(0, bonus.address);
    expect(await bonus.stakeOf(alice.address)).to.equal(0);
    await farm.connect(bob).refreshBoost(0, alice.address);
    expect(await bonus.stakeOf(alice.address)).to.equal(parseEther("100"));
  });

  it("spreads a top-up together with what is left", async () => {
    await farm.setBonus(0, bonus.address);
    await farm.connect(alice).deposit(0, parseEther("1"));
    await bonus.fund(100e6, 10 * DAY);
    await increase(5 * DAY);
    await bonus.fund(100e6, 10 * DAY);
    await increase(10 * DAY);
    expect(await bonus.pendingOf(alice.address)).to.be.within(200e6 - 2, 200e6);
  });

  it("can only be replaced when it is finished", async () => {
    await farm.setBonus(0, bonus.address);
    await bonus.fund(100e6, 10 * DAY);
    await expect(farm.setBonus(0, ethers.constants.AddressZero)).to.be.revertedWith("Farm: bonus still running");
    await increase(10 * DAY);
    await farm.setBonus(0, ethers.constants.AddressZero);
    await expect(farm.setBonus(0, bonus.address)).to.be.revertedWith("Farm: bonus used before");
  });
});
