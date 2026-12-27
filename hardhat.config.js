require("dotenv").config();
require("@nomiclabs/hardhat-waffle");
require("@nomiclabs/hardhat-ethers");
require("hardhat-contract-sizer");
require("hardhat-gas-reporter");
require("solidity-coverage");

require("./tasks/emission-table");
require("./tasks/pools");

const { RPC_URL, DEPLOYER_KEY, REPORT_GAS } = process.env;

const networks = {
  hardhat: {},
  localhost: { url: "http://127.0.0.1:8545" },
};

if (RPC_URL) {
  networks.remote = {
    url: RPC_URL,
    accounts: DEPLOYER_KEY ? [DEPLOYER_KEY] : [],
  };
}

module.exports = {
  networks,
  solidity: {
    compilers: [
      // everything up to and including the farm
      { version: "0.6.12", settings: { optimizer: { enabled: true, runs: 200 } } },
      // FeeDistributor and BonusStream
      { version: "0.8.19", settings: { optimizer: { enabled: true, runs: 1000 } } },
    ],
  },
  gasReporter: {
    enabled: Boolean(REPORT_GAS),
    excludeContracts: ["mocks/", "deprecated/"],
  },
  contractSizer: {
    alphaSort: true,
    except: ["mocks/", "deprecated/", "vendor/", "@openzeppelin"],
  },
  mocha: { timeout: 120000 },
};
