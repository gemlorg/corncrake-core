const fs = require("fs");
const path = require("path");
const hre = require("hardhat");
const { deployCore } = require("./lib/deploy-core");

const OWNED = ["crake", "emissions", "voteLock", "feeDistributor", "vester", "farm", "teamVesting"];

async function main() {
  const [deployer] = await hre.ethers.getSigners();
  const isRemote = hre.network.name === "remote";
  const config = require(isRemote ? "../config/remote" : "../config/local");
  if (isRemote && !(config.treasury && config.owner)) {
    throw new Error("config/remote.js: treasury and owner are required");
  }

  console.log(`Deploying to ${hre.network.name} from ${deployer.address}`);
  const { start, ...contracts } = await deployCore(config, config.treasury || deployer.address);

  for (const token of config.feeTokens || []) {
    await (await contracts.feeDistributor.listToken(token)).wait();
  }
  for (const [stakeToken, allocPoint] of config.pools || []) {
    await (await contracts.farm.add(stakeToken, allocPoint)).wait();
  }

  if (config.owner) {
    for (const name of OWNED) {
      await (await contracts[name].transferOwnership(config.owner)).wait();
    }
  }

  const addresses = {};
  for (const [name, contract] of Object.entries(contracts)) {
    addresses[name] = contract.address;
  }
  const dir = path.join(hre.config.paths.root, "deployments");
  fs.mkdirSync(dir, { recursive: true });
  const file = path.join(dir, `${hre.network.name}.json`);
  fs.writeFileSync(file, JSON.stringify(addresses, null, 2) + "\n");

  console.table(addresses);
  console.log(`Emissions start at ${new Date(start * 1000).toISOString()}`);
  console.log(`Addresses written to ${path.relative(process.cwd(), file)}`);
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
