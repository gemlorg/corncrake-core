const { task, types } = require("hardhat/config");

const PERIOD = 4 * 7 * 24 * 60 * 60;

task("emission-table", "Prints what the local emission settings add up to")
  .addOptionalParam("periods", "Number of 4-week periods", 26, types.int)
  .setAction(async ({ periods }) => {
    const { token, emissions } = require("../config/local");
    // plain floats, good enough for a table
    const rows = [];
    let total = 0;
    for (let period = 0; period < periods; period++) {
      const rate = Number(emissions.initialRate) * (emissions.decayBps / 10000) ** period;
      total += rate * PERIOD;
      rows.push({
        period,
        "rate/s": rate.toFixed(4),
        emitted: Math.round(rate * PERIOD),
        "total emitted": Math.round(total),
        "total supply": Math.round(total + Number(token.initialSupply)),
      });
    }
    console.table(rows);
  });
