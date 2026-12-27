const { expect } = require("chai");
const { ethers } = require("hardhat");
const { coreFixture } = require("./helpers/fixture");
const { WEEK, currentWeek, increaseTo, toNextWeek } = require("./helpers/time");

const { parseEther } = ethers.utils;

describe("VoteLock", () => {
  let crake, voteLock, alice, bob, carol, week;

  beforeEach(async () => {
    ({ crake, voteLock, alice, bob, carol } = await coreFixture());
    week = await currentWeek();
  });

  async function expectTotalsToMatch(from, to) {
    for (let w = from; w <= to; w++) {
      let sum = ethers.constants.Zero;
      for (const user of [alice, bob, carol]) {
        sum = sum.add(await voteLock.weightOfAt(user.address, w));
      }
      expect(await voteLock.totalWeightAt(w), `week ${w}`).to.equal(sum);
    }
  }

  describe("creating a lock", () => {
    it("counts from the next week on and decays to zero", async () => {
      await voteLock.connect(alice).createLock(parseEther("100"), 10);
      expect(await voteLock.weightOf(alice.address)).to.equal(0);
      expect(await voteLock.weightOfAt(alice.address, week + 1)).to.equal(parseEther("900"));
      expect(await voteLock.weightOfAt(alice.address, week + 2)).to.equal(parseEther("800"));
      expect(await voteLock.weightOfAt(alice.address, week + 10)).to.equal(0);
      expect(await voteLock.firstWeekOf(alice.address)).to.equal(week + 1);
    });

    it("checks amount and duration", async () => {
      await expect(voteLock.connect(alice).createLock(0, 10)).to.be.revertedWith("VoteLock: zero amount");
      await expect(voteLock.connect(alice).createLock(1, 3)).to.be.revertedWith("VoteLock: bad duration");
      await expect(voteLock.connect(alice).createLock(1, 105)).to.be.revertedWith("VoteLock: bad duration");
    });

    it("allows one lock per user", async () => {
      await voteLock.connect(alice).createLock(100, 10);
      await expect(voteLock.connect(alice).createLock(100, 10)).to.be.revertedWith("VoteLock: withdraw first");
    });

    it("shows votes as a fraction of the longest lock", async () => {
      await voteLock.connect(alice).createLock(parseEther("104"), 53);
      await toNextWeek();
      expect(await voteLock.balanceOf(alice.address)).to.equal(parseEther("52"));
      expect(await voteLock.totalSupply()).to.equal(parseEther("52"));
    });
  });

  describe("changing a lock", () => {
    beforeEach(async () => {
      await voteLock.connect(alice).createLock(parseEther("100"), 10);
      await toNextWeek(3);
    });

    it("adds to the amount", async () => {
      await voteLock.connect(alice).increaseAmount(parseEther("50"));
      expect(await voteLock.weightOf(alice.address)).to.equal(parseEther("700"));
      expect(await voteLock.weightOfAt(alice.address, week + 4)).to.equal(parseEther("900"));
    });

    it("lets others add to a lock", async () => {
      await voteLock.connect(bob).depositFor(alice.address, parseEther("50"));
      const lock = await voteLock.locks(alice.address);
      expect(lock.amount).to.equal(parseEther("150"));
      await expect(voteLock.connect(bob).depositFor(carol.address, 1)).to.be.revertedWith("VoteLock: no lock");
    });

    it("extends", async () => {
      await voteLock.connect(alice).extendLock(20);
      expect(await voteLock.lockEnd(alice.address)).to.equal(week + 23);
      expect(await voteLock.weightOfAt(alice.address, week + 4)).to.equal(parseEther("1900"));
      await expectTotalsToMatch(week, week + 25);
    });

    it("does not shorten, and does not extend what is over", async () => {
      await expect(voteLock.connect(alice).extendLock(7)).to.be.revertedWith("VoteLock: not longer");
      await toNextWeek(7);
      await expect(voteLock.connect(alice).extendLock(20)).to.be.revertedWith("VoteLock: expired");
      await expect(voteLock.connect(alice).increaseAmount(1)).to.be.revertedWith("VoteLock: extend first");
    });
  });

  describe("withdrawing", () => {
    it("works from the first second of the end week", async () => {
      await voteLock.connect(alice).createLock(parseEther("100"), 4);
      await increaseTo((week + 4) * WEEK - 10);
      await expect(voteLock.connect(alice).withdraw()).to.be.revertedWith("VoteLock: still locked");
      await increaseTo((week + 4) * WEEK);
      await expect(() => voteLock.connect(alice).withdraw()).to.changeTokenBalance(crake, alice, parseEther("100"));
      expect(await voteLock.totalLocked()).to.equal(0);
    });

    it("lets the user lock again", async () => {
      await voteLock.connect(alice).createLock(parseEther("100"), 4);
      await toNextWeek(6);
      await voteLock.connect(alice).withdraw();
      await voteLock.connect(alice).createLock(parseEther("30"), 8);
      expect(await voteLock.weightOfAt(alice.address, week + 3)).to.equal(parseEther("100"));
      expect(await voteLock.weightOfAt(alice.address, week + 7)).to.equal(parseEther("210"));
      await expectTotalsToMatch(week, week + 16);
    });

    it("lets everyone out after an emergency unlock", async () => {
      await voteLock.connect(alice).createLock(parseEther("100"), 50);
      await voteLock.connect(bob).createLock(parseEther("10"), 104);
      await toNextWeek(2);
      await expect(voteLock.connect(alice).emergencyUnlock()).to.be.revertedWith("Ownable: caller is not the owner");
      await voteLock.emergencyUnlock();
      await voteLock.connect(alice).withdraw();
      expect(await voteLock.totalWeightAt(week + 3)).to.equal(parseEther("1010"));
      await expect(voteLock.connect(carol).createLock(1, 10)).to.be.revertedWith("VoteLock: unlocked");
    });
  });

  it("keeps the total equal to the sum of all locks", async () => {
    await voteLock.connect(alice).createLock(parseEther("100"), 12);
    await voteLock.connect(bob).createLock(parseEther("7"), 104);
    await toNextWeek();
    await voteLock.connect(carol).createLock(parseEther("33"), 5);
    await voteLock.connect(alice).extendLock(30);
    await toNextWeek(5);
    await voteLock.connect(carol).withdraw();
    await voteLock.connect(bob).increaseAmount(parseEther("3"));
    // nobody touches anything for a while
    await toNextWeek(9);
    await expectTotalsToMatch(week, week + 40);
    await voteLock.connect(carol).createLock(parseEther("12"), 40);
    await expectTotalsToMatch(week, week + 110);
  });
});
