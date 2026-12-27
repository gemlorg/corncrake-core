# corncrake-core

Contracts of the Corncrake protocol: the CRAKE token and its emissions, LP farming, a vote lock that boosts
farm rewards, vesting, and the distribution of protocol fees to lockers.

> **This code is unaudited and not meant for production use.** There is no official deployment.

## How it fits together

CRAKE is emitted at a rate that drops every four weeks. Most of it goes to people who stake LP tokens in the farm.
To give them a reason to stay, only a part of a harvest is paid out right away, the rest vests over twelve weeks.
Whoever locks CRAKE gets a bigger share of the farm rewards and a share of the protocol's fees.

| Contract | What it does |
| --- | --- |
| `token/CrakeToken` | ERC20 with permit, a hard cap, and a separate budget for each minter |
| `emissions/EmissionsController` | Emission schedule, split between farm and treasury |
| `farm/CrakeFarm` | Staking pools, boosted by the vote lock |
| `farm/RewardVester` | Holds the vesting part of harvests. Can be left early for a penalty, or moved into a lock |
| `farm/BonusStream` | Optional second reward token for one pool |
| `escrow/VoteLock` | Locks CRAKE for 4 to 104 weeks, tracks everyone's weight week by week |
| `fees/FeeDistributor` | Shares each week's fees out by vote-lock weight |
| `vesting/TeamVesting` | Grants with a cliff, optionally revocable |
| `periphery/FarmLens` | Read-only helper for a frontend |

More detail is in [docs/architecture.md](docs/architecture.md), and what the owner can do in
[docs/operations.md](docs/operations.md).

Most of the code is Solidity 0.6.12 with OpenZeppelin 3.4. `FeeDistributor` and `BonusStream` are newer and use
0.8.19 with OpenZeppelin 4.9, which is installed next to the old one as `@openzeppelin/contracts-v4`.

## Setup

You need **Node 16** and **Yarn 1**. The toolchain (Hardhat 2.12, Waffle 3) does not install on current Node versions.
With nvm:

```sh
nvm install      # reads .nvmrc
nvm use
npm install -g yarn@1.22.22   # if you don't have yarn
yarn install --frozen-lockfile
```

Use yarn, not npm. `package.json` pins a few transitive dependencies through `resolutions`, which npm ignores, and
without them the install picks up versions that need a newer Node. Warnings about peer dependencies and deprecated
packages are expected.

```sh
yarn compile
yarn test
```

The first compile downloads the two compilers, so it needs a network connection. Hardhat prints a warning that
0.8.19 is not fully supported. That only affects its stack traces.

## Other commands

| Command | |
| --- | --- |
| `yarn lint` | solhint, eslint and a prettier check |
| `yarn prettier` | formats contracts and scripts |
| `yarn coverage` | coverage report in `coverage/` |
| `yarn test:gas` | tests with a gas report |
| `yarn size` | contract sizes |
| `npx hardhat emission-table` | what the emission settings add up to |

## Local deployment

```sh
npx hardhat node
# in another terminal
yarn deploy:local
npx hardhat run scripts/seed-local.js --network localhost
npx hardhat pools --network localhost
```

`scripts/deploy.js` writes the addresses to `deployments/<network>.json`, which is not checked in. For any other network,
copy `config/remote.example.js` to `config/remote.js`, copy `.env.example` to `.env`, fill in both, and use
`--network remote`.

## Third-party code

`contracts/vendor` has unmodified copies of

- `abdk/ABDKMath64x64.sol` from abdk-libraries-solidity 2.4.0 (BSD-4-Clause)
- `uniswap/TransferHelper.sol` from @uniswap/lib 1.1.4 (GPL-3.0-or-later)

## License

MIT, see [LICENSE](LICENSE), except for `contracts/vendor` (see above) and `contracts/deprecated`, which uses
`TransferHelper` and is GPL-3.0-or-later.
