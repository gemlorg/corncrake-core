const { expect } = require("chai");
const { ethers } = require("hardhat");
const { deploy } = require("../scripts/lib/deploy-core");
const { coreFixture } = require("./helpers/fixture");
const { currentWeek, toNextWeek } = require("./helpers/time");

const { parseEther } = ethers.utils;

describe("FeeDistributor", () => {
  let crake, voteLock, feeDistributor, weth, owner, treasury, alice, bob, carol;

  beforeEach(async () => {
    ({ crake, voteLock, feeDistributor, weth, owner, treasury, alice, bob, carol } = await coreFixture());
    // same end, so the ratio stays 3:1
    await voteLock.connect(alice).createLock(parseEther("300"), 60);
    await voteLock.connect(bob).createLock(parseEther("100"), 60);
    await toNextWeek();
  });

  it("only takes listed tokens", async () => {
    const other = await deploy("MockERC20", "Other", "OTH", 18);
    await expect(feeDistributor.fund(other.address, 1)).to.be.revertedWith("NotListed");
    await expect(feeDistributor.listToken(weth.address)).to.be.revertedWith("AlreadyListed");
  });

  it("splits a week's fees by weight once the week is over", async () => {
    await feeDistributor.fund(weth.address, parseEther("4"));
    expect(await feeDistributor.claimable(weth.address, alice.address)).to.equal(0);
    await toNextWeek();
    await feeDistributor.connect(alice).claim(weth.address);
    await feeDistributor.claimFor(weth.address, bob.address);
    expect(await weth.balanceOf(alice.address)).to.equal(parseEther("3"));
    expect(await weth.balanceOf(bob.address)).to.equal(parseEther("1"));
    expect(await feeDistributor.claimable(weth.address, alice.address)).to.equal(0);
  });

  it("gives nothing to locks made during the week", async () => {
    await feeDistributor.fund(weth.address, parseEther("4"));
    await voteLock.connect(carol).createLock(parseEther("90000"), 104);
    await toNextWeek();
    expect(await feeDistributor.claimable(weth.address, carol.address)).to.equal(0);
    expect(await feeDistributor.claimable(weth.address, alice.address)).to.equal(parseEther("3"));
  });

  it("adds up several weeks and tokens", async () => {
    await crake.connect(treasury).transfer(owner.address, parseEther("1000"));
    await crake.approve(feeDistributor.address, parseEther("1000"));
    for (let i = 0; i < 5; i++) {
      await feeDistributor.fund(weth.address, parseEther("4"));
      await feeDistributor.fund(crake.address, parseEther("8"));
      await toNextWeek(2);
    }
    const before = await crake.balanceOf(alice.address);
    await feeDistributor.connect(alice).claimMany([weth.address, crake.address]);
    expect(await weth.balanceOf(alice.address)).to.equal(parseEther("15"));
    expect((await crake.balanceOf(alice.address)).sub(before)).to.equal(parseEther("30"));
  });

  it("claims CRAKE into the lock", async () => {
    await crake.connect(treasury).approve(feeDistributor.address, parseEther("40"));
    await feeDistributor.connect(treasury).fund(crake.address, parseEther("40"));
    await toNextWeek();
    await feeDistributor.connect(alice).claimToLock();
    expect((await voteLock.locks(alice.address)).amount).to.equal(parseEther("330"));
  });

  describe("recycling", () => {
    it("moves the unclaimed part of an old week into the running one", async () => {
      const week = await currentWeek();
      await feeDistributor.fund(weth.address, parseEther("4"));
      await toNextWeek();
      await feeDistributor.connect(alice).claim(weth.address);
      await toNextWeek(51);
      await expect(feeDistributor.recycle(weth.address, week)).to.be.revertedWith("NotRecyclable");
      expect(await feeDistributor.claimable(weth.address, bob.address)).to.equal(parseEther("1"));
      await toNextWeek();
      expect(await feeDistributor.claimable(weth.address, bob.address)).to.equal(0);
      await feeDistributor.recycle(weth.address, week);
      expect(await feeDistributor.weekFees(weth.address, await currentWeek())).to.equal(parseEther("1"));
      await expect(feeDistributor.recycle(weth.address, week)).to.be.revertedWith("NotRecyclable");
    });

    it("moves fees of a week in which nothing was locked", async () => {
      await toNextWeek(60);
      const week = await currentWeek();
      await feeDistributor.fund(weth.address, parseEther("4"));
      await expect(feeDistributor.recycle(weth.address, week)).to.be.revertedWith("NotRecyclable");
      await voteLock.connect(carol).createLock(parseEther("1"), 10);
      await toNextWeek();
      await feeDistributor.recycle(weth.address, week);
      await toNextWeek();
      expect(await feeDistributor.claimable(weth.address, carol.address)).to.equal(parseEther("4"));
    });
  });
});
