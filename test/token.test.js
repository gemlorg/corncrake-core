const { expect } = require("chai");
const { ethers } = require("hardhat");
const { deploy } = require("../scripts/lib/deploy-core");

const { parseEther } = ethers.utils;

describe("CrakeToken", () => {
  let crake, owner, treasury, minter, alice;

  beforeEach(async () => {
    [owner, treasury, minter, alice] = await ethers.getSigners();
    crake = await deploy("CrakeToken", treasury.address, parseEther("1000"));
  });

  it("gives the initial supply to the treasury", async () => {
    expect(await crake.balanceOf(treasury.address)).to.equal(parseEther("1000"));
    expect(await crake.totalMinted()).to.equal(parseEther("1000"));
  });

  it("lets a minter mint up to its allowance", async () => {
    await crake.setMinterAllowance(minter.address, parseEther("10"));
    await crake.connect(minter).mint(alice.address, parseEther("4"));
    expect(await crake.minterAllowance(minter.address)).to.equal(parseEther("6"));
    await expect(crake.connect(minter).mint(alice.address, parseEther("7"))).to.be.revertedWith(
      "CRAKE: minter allowance"
    );
  });

  it("does not let anyone else mint or set allowances", async () => {
    await expect(crake.connect(alice).mint(alice.address, 1)).to.be.revertedWith("CRAKE: minter allowance");
    await expect(crake.connect(alice).setMinterAllowance(alice.address, 1)).to.be.revertedWith(
      "Ownable: caller is not the owner"
    );
  });

  it("keeps the cap after a burn", async () => {
    const max = await crake.MAX_MINTED();
    await crake.setMinterAllowance(minter.address, max);
    await crake.connect(minter).mint(alice.address, max.sub(parseEther("1000")));
    await crake.connect(alice).burn(parseEther("500"));
    await expect(crake.connect(minter).mint(alice.address, 1)).to.be.revertedWith("CRAKE: cap");
  });

  it("supports permit", async () => {
    const value = parseEther("5");
    const deadline = ethers.constants.MaxUint256;
    const { chainId } = await ethers.provider.getNetwork();
    const signature = await treasury._signTypedData(
      { name: "Corncrake", version: "1", chainId, verifyingContract: crake.address },
      {
        Permit: [
          { name: "owner", type: "address" },
          { name: "spender", type: "address" },
          { name: "value", type: "uint256" },
          { name: "nonce", type: "uint256" },
          { name: "deadline", type: "uint256" },
        ],
      },
      { owner: treasury.address, spender: owner.address, value, nonce: 0, deadline }
    );
    const { v, r, s } = ethers.utils.splitSignature(signature);
    await crake.permit(treasury.address, owner.address, value, deadline, v, r, s);
    expect(await crake.allowance(treasury.address, owner.address)).to.equal(value);
  });
});
