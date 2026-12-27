const { ethers } = require("hardhat");
const { deploy, deployCore } = require("../../scripts/lib/deploy-core");
const config = require("../../config/local");
const { increaseTo, toNextWeek } = require("./time");

const { parseEther } = ethers.utils;
const { MaxUint256 } = ethers.constants;

// Emissions are running, time is the beginning of a week, pool 0 is an LP token,
// and everyone has CRAKE and LP and has approved whatever needs approving.
async function coreFixture() {
  const [owner, treasury, alice, bob, carol] = await ethers.getSigners();
  const core = await deployCore(config, treasury.address);
  const { crake, farm, voteLock, feeDistributor } = core;

  const lp = await deploy("MockERC20", "CRAKE-WETH LP", "LP", 18);
  const weth = await deploy("MockERC20", "Wrapped Ether", "WETH", 18);
  await farm.add(lp.address, 100);
  await feeDistributor.listToken(weth.address);

  for (const user of [alice, bob, carol]) {
    await crake.connect(treasury).transfer(user.address, parseEther("100000"));
    await lp.mint(user.address, parseEther("1000"));
    await crake.connect(user).approve(voteLock.address, MaxUint256);
    await lp.connect(user).approve(farm.address, MaxUint256);
  }
  await weth.mint(owner.address, parseEther("1000"));
  await weth.approve(feeDistributor.address, MaxUint256);

  await increaseTo(core.start);
  await toNextWeek();
  return { ...core, lp, weth, owner, treasury, alice, bob, carol };
}

module.exports = { coreFixture };
