const { task, types } = require("hardhat/config");

function addressesFor(hre) {
  return require(`../deployments/${hre.network.name}.json`);
}

task("pools", "Lists the farm pools").setAction(async (_, hre) => {
  const lens = await hre.ethers.getContractAt("FarmLens", addressesFor(hre).lens);
  const pools = await lens.pools();
  console.table(
    pools.map((pool) => ({
      stakeToken: pool.stakeToken,
      allocPoint: pool.allocPoint.toString(),
      totalStaked: hre.ethers.utils.formatEther(pool.totalStaked),
      "CRAKE/day": hre.ethers.utils.formatEther(pool.rewardPerSecond.mul(86400)),
    }))
  );
});

task("add-pool", "Adds a farm pool, the signer has to be the farm owner")
  .addParam("token", "Stake token address")
  .addParam("alloc", "Allocation points", undefined, types.int)
  .setAction(async ({ token, alloc }, hre) => {
    const farm = await hre.ethers.getContractAt("CrakeFarm", addressesFor(hre).farm);
    const tx = await farm.add(token, alloc);
    await tx.wait();
    console.log(`Pool ${(await farm.poolLength()).sub(1)} added in ${tx.hash}`);
  });
