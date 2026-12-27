# Operations

What the owner of each contract can do. All of them use OpenZeppelin's `Ownable`. After a deployment with
`config.owner` set, that address owns everything. It should be a multisig or a timelock.

| Contract | Owner can | Owner cannot |
| --- | --- | --- |
| `CrakeToken` | give minters a budget | mint beyond the cap |
| `EmissionsController` | set the treasury, set or move the end of emissions while it is in the future | change the rate, the decay or the farm's share |
| `VoteLock` | release all locks for good (`emergencyUnlock`) | touch locked CRAKE |
| `CrakeFarm` | add pools, change allocation points and the liquid share, attach bonus streams, pause deposits | stop withdrawals, touch stakes |
| `RewardVester` | take out tokens that were sent there by mistake | touch pending rewards |
| `FeeDistributor` | list fee tokens | unlist them, take fees out |
| `BonusStream` | fund, take back what was streamed while nobody was staked | stop a running stream |
| `TeamVesting` | create grants, revoke revocable ones | take back what has vested |

## Adding a pool

```sh
npx hardhat add-pool --token <address> --alloc <points> --network <network>
```

Every pool is updated when a pool is added or its allocation changes, so the cost grows with the number of pools. Rebasing
tokens are not supported. Tokens with a fee on transfer are.

## Bonus rewards

1. Deploy `BonusStream` with the farm, the pool id and the token.
2. `farm.setBonus(pid, stream)`. Stakes that already exist are only counted once their position has been touched, so call
   `refreshBoost(pid, user)` for the existing stakers before the next step.
3. Approve the token and call `stream.fund(amount, duration)`. More can be added at any time.

A stream can be replaced once it has finished, and users can still claim from it afterwards. It cannot be attached again.

## Weekly

- `emissions.mintTreasury()`, whenever the treasury needs its share.
- Send fees to `feeDistributor.fund(token, amount)`. It makes no difference on which day of the week.
- `refreshBoost` for stakers whose lock has decayed. There is no bot for this yet.
