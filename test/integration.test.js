const { expect } = require("chai");
const { ethers } = require("hardhat");
const { coreFixture } = require("./helpers/fixture");
const { toNextWeek } = require("./helpers/time");

const { parseEther } = ethers.utils;

describe("Integration", () => {
  it("farm, lock, exit and collect fees", async () => {
    const { crake, voteLock, vester, farm, feeDistributor, lens, alice, bob } = await coreFixture();

    await farm.connect(alice).deposit(0, parseEther("100"));
    await farm.connect(bob).deposit(0, parseEther("100"));
    await toNextWeek();

    // alice puts her rewards into a lock, bob takes his out
    await farm.connect(alice).harvest([0]);
    await voteLock.connect(alice).createLock(parseEther("1000"), 52);
    await vester.connect(alice).moveToLock();
    expect((await voteLock.locks(alice.address)).amount).to.be.gt(parseEther("1000"));

    await toNextWeek();
    await farm.connect(bob).harvest([0]);
    await vester.connect(bob).exit();
    const penalty = await crake.balanceOf(feeDistributor.address);
    expect(penalty).to.be.gt(0);

    // alice is the only locker, so the penalty is hers
    await toNextWeek();
    expect(await feeDistributor.claimable(crake.address, alice.address)).to.equal(penalty);
    await feeDistributor.connect(alice).claimToLock();

    // and she is boosted now
    await farm.refreshBoost(0, alice.address);
    const view = await lens.user(alice.address);
    expect(view.positions[0].boostBps).to.equal(25000);
    expect(view.lockWeight).to.be.gt(0);

    for (const user of [alice, bob]) {
      await farm.connect(user).withdraw(0, parseEther("100"));
    }
    await toNextWeek(14);
    await vester.connect(alice).claim();
    await vester.connect(bob).claim();
    // only rounding dust stays behind
    expect(await vester.totalPending()).to.equal(0);
    expect(await crake.balanceOf(farm.address)).to.be.lt(1e6);
  });
});
