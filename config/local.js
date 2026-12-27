// Parameters for a local node and for the tests.
// Amounts are in whole tokens, scripts/lib/deploy-core.js scales them.
module.exports = {
  token: {
    initialSupply: "20000000",
  },
  emissions: {
    startDelay: 60 * 60, // seconds after deployment
    initialRate: "0.95", // CRAKE per second, farm and treasury together
    decayBps: 9700, // every period of 4 weeks emits 97% of the one before
    farmBps: 8000,
  },
};
