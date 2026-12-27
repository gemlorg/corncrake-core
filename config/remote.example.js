// Copy to config/remote.js (git-ignored) and fill in before using `--network remote`.
module.exports = {
  // gets the initial supply and the treasury's share of the emissions
  treasury: "",
  // gets ownership of everything after the deployment. Should be a multisig or a timelock.
  owner: "",
  token: { initialSupply: "20000000" },
  emissions: { startDelay: 3 * 24 * 60 * 60, initialRate: "0.95", decayBps: 9700, farmBps: 8000 },
  // [address, allocPoint]
  pools: [],
  feeTokens: [],
};
