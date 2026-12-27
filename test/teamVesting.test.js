const { expect } = require("chai");
const { ethers } = require("hardhat");
const { deploy } = require("../scripts/lib/deploy-core");
const { DAY, now, increaseTo } = require("./helpers/time");

const YEAR = 365 * DAY;

describe("TeamVesting", () => {
  let crake, vesting, start, owner, alice, bob;

  beforeEach(async () => {
    [owner, alice, bob] = await ethers.getSigners();
    crake = await deploy("CrakeToken", owner.address, 1_000_000);
    vesting = await deploy("TeamVesting", crake.address);
    await crake.approve(vesting.address, 1_000_000);
    start = (await now()) + DAY;
    await vesting.createGrant(alice.address, 40_000, start, YEAR, 4 * YEAR, true);
  });

  it("vests nothing before the cliff", async () => {
    await increaseTo(start + YEAR - 1);
    expect(await vesting.vestedAmount(0)).to.equal(0);
    await increaseTo(start + YEAR);
    expect(await vesting.vestedAmount(0)).to.equal(10_000);
  });

  it("pays everything in the end", async () => {
    await increaseTo(start + 2 * YEAR);
    await vesting.connect(bob).claim(0);
    await increaseTo(start + 5 * YEAR);
    await vesting.connect(alice).claim(0);
    expect(await crake.balanceOf(alice.address)).to.equal(40_000);
  });

  it("keeps what has vested when a grant is revoked", async () => {
    await increaseTo(start + 2 * YEAR);
    await vesting.revoke(0);
    await increaseTo(start + 3 * YEAR);
    await vesting.claim(0);
    expect(await crake.balanceOf(alice.address)).to.equal(20_000);
    expect(await crake.balanceOf(vesting.address)).to.equal(0);
    await expect(vesting.revoke(0)).to.be.revertedWith("Vesting: already revoked");
  });

  it("can be moved to another wallet", async () => {
    await vesting.connect(alice).transferGrant(0, bob.address);
    expect((await vesting.grantsOf(alice.address)).ids).to.have.length(0);
    expect((await vesting.grantsOf(bob.address)).list[0].total).to.equal(40_000);
  });
});
