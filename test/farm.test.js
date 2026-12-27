const { expect } = require("chai");
const { ethers } = require("hardhat");
const { deploy } = require("../scripts/lib/deploy-core");
const { coreFixture } = require("./helpers/fixture");
const { DAY, now, increase, toNextWeek } = require("./helpers/time");

const { parseEther } = ethers.utils;

describe("CrakeFarm", () => {
  let crake, emissions, voteLock, vester, farm, lens, lp, alice, bob, carol;

  beforeEach(async () => {
    ({ crake, emissions, voteLock, vester, farm, lens, lp, alice, bob, carol } = await coreFixture());
  });

  async function received(user, before) {
    const { vested, unvested } = await vester.pendingOf(user.address);
    return (await crake.balanceOf(user.address)).sub(before).add(vested).add(unvested);
  }

  // rewards accumulate with 18 decimals per working token, a few wei get lost
  function expectClose(actual, expected) {
    expect(actual.sub(expected).abs(), `${actual} vs ${expected}`).to.be.lt(1e6);
  }

  describe("pools", () => {
    it("can only be added by the owner, once per token", async () => {
      await expect(farm.connect(alice).add(crake.address, 1)).to.be.revertedWith("Ownable: caller is not the owner");
      await expect(farm.add(lp.address, 1)).to.be.revertedWith("Farm: pool exists");
    });

    it("share the emissions by allocation points", async () => {
      await farm.add(crake.address, 300);
      await crake.connect(bob).approve(farm.address, parseEther("10"));
      await farm.connect(alice).deposit(0, parseEther("10"));
      await farm.connect(bob).deposit(1, parseEther("10"));
      await increase(DAY);
      const lpPool = await farm.pendingReward(0, alice.address);
      const crakePool = await farm.pendingReward(1, bob.address);
      // bob joined one block later
      expect(crakePool.mul(1000).div(lpPool)).to.be.within(2995, 3000);
    });

    it("settle at the old allocation before it changes", async () => {
      await farm.connect(alice).deposit(0, parseEther("10"));
      await increase(DAY);
      await farm.set(0, 0);
      const pending = await farm.pendingReward(0, alice.address);
      expect(pending).to.be.gt(0);
      await increase(DAY);
      expect(await farm.pendingReward(0, alice.address)).to.equal(pending);
    });
  });

  describe("staking", () => {
    it("pays the whole pool to a single staker", async () => {
      const before = await crake.balanceOf(alice.address);
      await farm.connect(alice).deposit(0, parseEther("10"));
      const from = await now();
      await increase(10 * DAY);
      await farm.connect(alice).withdraw(0, parseEther("10"));
      expectClose(await received(alice, before), await emissions.farmEmissionBetween(from, await now()));
      expect(await lp.balanceOf(alice.address)).to.equal(parseEther("1000"));
    });

    it("splits a harvest into a liquid and a vesting part", async () => {
      await farm.connect(alice).deposit(0, parseEther("10"));
      await increase(DAY);
      const before = await crake.balanceOf(alice.address);
      await farm.connect(alice).harvest([0]);
      const liquid = (await crake.balanceOf(alice.address)).sub(before);
      const { unvested } = await vester.pendingOf(alice.address);
      expectClose(liquid.mul(7), unvested.mul(3));
    });

    it("shares by stake when nobody has a lock", async () => {
      await farm.connect(alice).deposit(0, parseEther("30"));
      await farm.connect(bob).deposit(0, parseEther("10"));
      await farm.connect(alice).harvest([0]);
      await farm.connect(bob).harvest([0]);
      const [a, b] = [await farm.pendingReward(0, alice.address), await farm.pendingReward(0, bob.address)];
      await increase(DAY);
      const aliceGot = (await farm.pendingReward(0, alice.address)).sub(a);
      const bobGot = (await farm.pendingReward(0, bob.address)).sub(b);
      expectClose(aliceGot, bobGot.mul(3));
    });

    it("lets a zap deposit for a user", async () => {
      await farm.connect(carol).depositFor(0, alice.address, parseEther("5"));
      expect((await farm.userInfo(0, alice.address)).amount).to.equal(parseEther("5"));
      await expect(farm.connect(carol).withdraw(0, 1)).to.be.revertedWith("Farm: more than staked");
      await farm.connect(alice).withdraw(0, parseEther("5"));
      expect(await lp.balanceOf(alice.address)).to.equal(parseEther("1005"));
    });

    it("credits what arrives for tokens with a transfer fee", async () => {
      const fot = await deploy("MockFeeERC20");
      await farm.add(fot.address, 10);
      await fot.mint(alice.address, 1000);
      await fot.connect(alice).approve(farm.address, 1000);
      await farm.connect(alice).deposit(1, 1000);
      expect((await farm.userInfo(1, alice.address)).amount).to.equal(990);
    });

    it("stops deposits, but not withdrawals, when paused", async () => {
      await farm.connect(alice).deposit(0, 100);
      await farm.pause();
      await expect(farm.connect(alice).deposit(0, 100)).to.be.revertedWith("Pausable: paused");
      await farm.connect(alice).withdraw(0, 100);
    });

    it("keeps going without rewards when the minting budget is used up", async () => {
      await farm.connect(alice).deposit(0, parseEther("10"));
      await crake.setMinterAllowance(emissions.address, 1000);
      await increase(DAY);
      const before = await crake.balanceOf(alice.address);
      await farm.connect(alice).withdraw(0, parseEther("10"));
      expect(await received(alice, before)).to.be.lte(1000);
    });
  });

  describe("boost", () => {
    beforeEach(async () => {
      await voteLock.connect(alice).createLock(parseEther("1000"), 104);
      await toNextWeek();
    });

    it("gives the only locker 2.5 times as much per token", async () => {
      await farm.connect(alice).deposit(0, parseEther("100"));
      await farm.connect(bob).deposit(0, parseEther("100"));
      await farm.refreshBoost(0, alice.address);
      expect((await farm.userInfo(0, alice.address)).working).to.equal(parseEther("100"));
      expect((await farm.userInfo(0, bob.address)).working).to.equal(parseEther("40"));
      const view = await lens.user(alice.address);
      expect(view.positions[0].boostBps).to.equal(25000);
    });

    it("stays until somebody refreshes it", async () => {
      await farm.connect(alice).deposit(0, parseEther("100"));
      await farm.connect(bob).deposit(0, parseEther("100"));
      await farm.refreshBoost(0, alice.address);
      await toNextWeek(110);
      expect((await farm.userInfo(0, alice.address)).working).to.equal(parseEther("100"));
      await farm.connect(bob).refreshBoost(0, alice.address);
      expect((await farm.userInfo(0, alice.address)).working).to.equal(parseEther("40"));
      expect((await farm.poolInfo(0)).workingSupply).to.equal(parseEther("80"));
    });
  });

  describe("emergencyWithdraw", () => {
    it("returns the stake and drops the rewards", async () => {
      await farm.connect(alice).deposit(0, parseEther("100"));
      await farm.connect(bob).deposit(0, parseEther("50"));
      await increase(DAY);
      const before = await crake.balanceOf(alice.address);
      await farm.connect(alice).emergencyWithdraw(0);
      expect(await lp.balanceOf(alice.address)).to.equal(parseEther("1000"));
      expect(await crake.balanceOf(alice.address)).to.equal(before);
      expect(await farm.pendingReward(0, alice.address)).to.equal(0);
      expect((await farm.poolInfo(0)).totalStaked).to.equal(parseEther("50"));
      expect((await farm.poolInfo(0)).workingSupply).to.equal((await farm.userInfo(0, bob.address)).working);
    });

    it("works when the bonus stream is broken", async () => {
      const bonus = await deploy("MockBrokenBonus", farm.address, 0);
      await farm.setBonus(0, bonus.address);
      await farm.connect(alice).deposit(0, parseEther("100"));
      await bonus.setBroken(true);
      await expect(farm.connect(alice).withdraw(0, 1)).to.be.revertedWith("MockBrokenBonus: broken");
      await farm.connect(alice).emergencyWithdraw(0);
      expect(await lp.balanceOf(alice.address)).to.equal(parseEther("1000"));
    });
  });
});
