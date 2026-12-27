// Puts some state on a local node, for working on the frontend:
//   npx hardhat node
//   yarn deploy:local && npx hardhat run scripts/seed-local.js --network localhost
const hre = require("hardhat");
const { deploy } = require("./lib/deploy-core");

const { ethers } = hre;
const { parseEther } = ethers.utils;

async function main() {
  if (!["localhost", "hardhat"].includes(hre.network.name)) throw new Error("local networks only");
  const addresses = require(`../deployments/${hre.network.name}.json`);
  const [owner, alice, bob] = await ethers.getSigners();

  const crake = await ethers.getContractAt("CrakeToken", addresses.crake);
  const farm = await ethers.getContractAt("CrakeFarm", addresses.farm);
  const voteLock = await ethers.getContractAt("VoteLock", addresses.voteLock);
  const feeDistributor = await ethers.getContractAt("FeeDistributor", addresses.feeDistributor);

  const lp = await deploy("MockERC20", "CRAKE-WETH LP", "LP", 18);
  const weth = await deploy("MockERC20", "Wrapped Ether", "WETH", 18);
  await (await farm.add(lp.address, 100)).wait();
  await (await farm.add(crake.address, 30)).wait();
  await (await feeDistributor.listToken(weth.address)).wait();

  for (const user of [alice, bob]) {
    await (await crake.transfer(user.address, parseEther("50000"))).wait();
    await (await lp.mint(user.address, parseEther("100"))).wait();
    await (await lp.connect(user).approve(farm.address, ethers.constants.MaxUint256)).wait();
    await (await farm.connect(user).deposit(0, parseEther("100"))).wait();
  }
  await (await crake.connect(alice).approve(voteLock.address, ethers.constants.MaxUint256)).wait();
  await (await voteLock.connect(alice).createLock(parseEther("20000"), 52)).wait();

  await (await weth.mint(owner.address, parseEther("10"))).wait();
  await (await weth.approve(feeDistributor.address, parseEther("10"))).wait();
  await (await feeDistributor.fund(weth.address, parseEther("10"))).wait();

  console.table({ lp: lp.address, weth: weth.address, alice: alice.address, bob: bob.address });
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
