# Architecture

`BonusStream` is not covered yet, see the comments in the contract.

## Emissions

CRAKE has a cap of 100 million. Part of it is minted to the treasury at deployment, and the rest is the budget of
`EmissionsController`, the only minter.

The emission rate is constant for four weeks (a *period*) and then drops by a fixed percentage. Steps are used instead of
a smooth curve because pools are updated at irregular times: with a constant integer rate, two short ranges add up to
exactly the same amount as one long range. The controller does not send tokens anywhere by itself. The farm asks how much a
time range is worth and has it minted when somebody touches a pool. The treasury's share works the same way, through
`mintTreasury()`.

If the budget runs out, the farm gets less than it asked for, or nothing, and carries on without rewards.

## Vote lock

A lock has an amount and an end week. Its *weight* is `amount * weeks left`, so it falls in a straight line and is zero in the
week the lock ends. Weeks start on Thursday, 00:00 UTC.

Weights are used to split money that has already arrived, so nobody may be able to change a weight after the fact. That
is why every change counts from the following week, and the weights of the current week are fixed.

Adding up all locks on chain would be too expensive. The contract keeps the sum of all weights, the amount by
which it falls per week, and for each future week the amount that stops falling then because its lock has ended.

## Farm

Each pool gets a part of the farm's emissions according to its allocation points. Within a pool, rewards are shared by
*working stake*:

    working = min(stake, 40% of stake + 60% of pool * weight / total weight)

Without a lock you count for 40% of your stake, with a large enough lock for all of it, so the boost is at most 2.5x.

The farm does not hear about changes in the vote lock. Working stake is recalculated when a position is touched. Since
nobody would touch their own position to lose a boost, anybody can call `kick(pid, user)` for any user.

`harvest(pid)` pays out 25% of the reward and sends the rest to the vester. Deposits and withdrawals harvest too.

`emergencyWithdraw` returns the stake without looking at rewards. It is there for the case that something else is broken, so
it depends on nothing but the stake token.

## Vesting of rewards

`RewardVester` puts all rewards a user harvests in one week into a *tranche*, which vests in a straight line over twelve
weeks starting with the next week. One tranche per week keeps the number of them small for people who harvest every day.

There are two ways out before the end:

- `exit()` pays what has vested and half of the rest. The other half goes to the fee distributor.
- `moveToLock()` pays what has vested and adds the rest to the user's vote lock. The lock has to last at least until the
  youngest tranche would have vested, otherwise a short lock would be a way around the penalty.

## Fees

Anyone can send listed tokens to `FeeDistributor`. They belong to the week in which they arrive and can be claimed once it is
over, by the weights of that week.

Claims go back at most 52 weeks. What is left of older weeks can be moved into the current week by anyone with
`recycle()`, and so can the fees of weeks in which nobody had a lock.
