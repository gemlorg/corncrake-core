const { ethers } = require("hardhat");

const { parseEther } = ethers.utils;

async function deploy(name, ...args) {
  const factory = await ethers.getContractFactory(name);
  const contract = await factory.deploy(...args);
  await contract.deployed();
  return contract;
}

/// Deploys and wires everything. The deployer owns all contracts afterwards.
async function deployCore(config, treasury) {
  const { timestamp } = await ethers.provider.getBlock("latest");
  const start = timestamp + config.emissions.startDelay;

  const crake = await deploy("CrakeToken", treasury, parseEther(config.token.initialSupply));
  const emissions = await deploy(
    "EmissionsController",
    crake.address,
    treasury,
    start,
    parseEther(config.emissions.initialRate),
    config.emissions.decayBps,
    config.emissions.farmBps
  );
  const voteLock = await deploy("VoteLock", crake.address);
  const feeDistributor = await deploy("FeeDistributor", crake.address, voteLock.address);
  const vester = await deploy("RewardVester", crake.address, voteLock.address, feeDistributor.address);
  const farm = await deploy("CrakeFarm", crake.address, emissions.address, voteLock.address, vester.address);
  const teamVesting = await deploy("TeamVesting", crake.address);
  const lens = await deploy("FarmLens", farm.address);

  await (await emissions.setFarm(farm.address)).wait();
  await (await vester.setFarm(farm.address)).wait();
  // everything that is left under the cap
  const budget = (await crake.MAX_MINTED()).sub(await crake.totalMinted());
  await (await crake.setMinterAllowance(emissions.address, budget)).wait();

  return { crake, emissions, voteLock, feeDistributor, vester, farm, teamVesting, lens, start };
}

module.exports = { deploy, deployCore };
