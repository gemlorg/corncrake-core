const { ethers, network } = require("hardhat");

const DAY = 24 * 60 * 60;
const WEEK = 7 * DAY;

async function now() {
  return (await ethers.provider.getBlock("latest")).timestamp;
}

async function increaseTo(timestamp) {
  await network.provider.send("evm_setNextBlockTimestamp", [timestamp]);
  await network.provider.send("evm_mine");
}

async function increase(seconds) {
  await increaseTo((await now()) + seconds);
}

async function currentWeek() {
  return Math.floor((await now()) / WEEK);
}

// a bit after the boundary, so that a few transactions fit before anything else happens
async function toNextWeek(count = 1) {
  await increaseTo(((await currentWeek()) + count) * WEEK + 60);
}

module.exports = { DAY, WEEK, now, increase, increaseTo, currentWeek, toNextWeek };
