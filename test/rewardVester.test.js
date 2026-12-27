const { expect } = require("chai");
const { ethers } = require("hardhat");
const { deploy } = require("../scripts/lib/deploy-core");
const { WEEK, currentWeek, increaseTo, toNextWeek } = require("./helpers/time");

const { parseEther } = ethers.utils;

// The farm is played by a signer here
describe("RewardVester", () => {
  let crake, voteLock, feeDistributor, vester, owner, farm, alice, bob, week;

  beforeEach(async () => {
    [owner, farm, alice, bob] = await ethers.getSigners();
    crake = await deploy("CrakeToken", farm.address, parseEther("1000000"));
    voteLock = await deploy("VoteLock", crake.address);
    feeDistributor = await deploy("FeeDistributor", crake.address, voteLock.address);
    vester = await deploy("RewardVester", crake.address, voteLock.address, feeDistributor.address);
    await vester.setFarm(farm.address);
    await toNextWeek();
    week = await currentWeek();
  });

  async function reward(user, amount) {
    await crake.connect(farm).transfer(vester.address, amount);
    await vester.connect(farm).notifyReward(user.address, amount);
  }

  it("only takes rewards from the farm", async () => {
    await expect(vester.connect(alice).notifyReward(alice.address, 1)).to.be.revertedWith("Vester: not the farm");
  });

  it("puts everything from one week into one tranche", async () => {
    await reward(alice, 100);
    await reward(alice, 50);
    await toNextWeek();
    await reward(alice, 10);
    expect(await vester.trancheCount(alice.address)).to.equal(2);
    expect((await vester.tranches(alice.address, 0)).amount).to.equal(150);
  });

  it("vests over 12 weeks from the next week boundary", async () => {
    await reward(alice, parseEther("120"));
    await increaseTo((week + 1) * WEEK);
    expect((await vester.pendingOf(alice.address)).vested).to.equal(0);
    await increaseTo((week + 4) * WEEK);
    expect((await vester.pendingOf(alice.address)).vested).to.equal(parseEther("30"));
    await increaseTo((week + 13) * WEEK);
    await vester.connect(alice).claim();
    expect(await crake.balanceOf(alice.address)).to.equal(parseEther("120"));
    expect(await vester.firstOpen(alice.address)).to.equal(1);
    expect(await vester.totalPending()).to.equal(0);
  });

  it("can be claimed bit by bit", async () => {
    await reward(alice, parseEther("120"));
    await toNextWeek(3);
    await reward(alice, parseEther("60"));
    for (let i = 0; i < 5; i++) {
      await toNextWeek(3);
      await vester.connect(alice).claim();
    }
    expect(await crake.balanceOf(alice.address)).to.equal(parseEther("180"));
    expect(await vester.firstOpen(alice.address)).to.equal(2);
  });

  it("takes half of the unvested part on exit", async () => {
    await reward(alice, parseEther("120"));
    await increaseTo((week + 4) * WEEK - 1);
    await ethers.provider.send("evm_setNextBlockTimestamp", [(week + 4) * WEEK]);
    await vester.connect(alice).exit();
    // 30 vested + half of 90
    expect(await crake.balanceOf(alice.address)).to.equal(parseEther("75"));
    expect(await feeDistributor.weekFees(crake.address, week + 4)).to.equal(parseEther("45"));
    expect(await vester.totalPending()).to.equal(0);
    const { vested, unvested } = await vester.pendingOf(alice.address);
    expect(vested.add(unvested)).to.equal(0);
  });

  it("starts a new tranche after an exit", async () => {
    await reward(alice, 1000);
    await vester.connect(alice).exit();
    await toNextWeek();
    await reward(alice, 400);
    expect((await vester.pendingOf(alice.address)).unvested).to.equal(400);
  });

  describe("moveToLock", () => {
    beforeEach(async () => {
      await crake.connect(farm).transfer(alice.address, parseEther("10"));
      await crake.connect(alice).approve(voteLock.address, parseEther("10"));
      await reward(alice, parseEther("120"));
    });

    it("adds the unvested rewards to the lock", async () => {
      await voteLock.connect(alice).createLock(parseEther("10"), 13);
      await vester.connect(alice).moveToLock();
      expect((await voteLock.locks(alice.address)).amount).to.equal(parseEther("130"));
      expect(await voteLock.lockEnd(alice.address)).to.equal(week + 13);
      expect(await vester.totalPending()).to.equal(0);
    });

    it("needs a lock that is long enough", async () => {
      await expect(vester.connect(alice).moveToLock()).to.be.revertedWith("Vester: lock too short");
      await voteLock.connect(alice).createLock(parseEther("10"), 12);
      await expect(vester.connect(alice).moveToLock()).to.be.revertedWith("Vester: lock too short");
    });
  });

  it("rescues only what does not belong to users", async () => {
    await reward(alice, 1000);
    await crake.connect(farm).transfer(vester.address, 77);
    await vester.connect(owner).rescue(crake.address, bob.address);
    expect(await crake.balanceOf(bob.address)).to.equal(77);
  });
});
