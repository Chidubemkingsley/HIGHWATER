# Local scoreboard (re-runnable)

Receipts judges can regenerate without a live network.

## Prior-art fee tape

Same inputs → AUM skim vs HWM-only vs HIGHWATER:

```bash
forge test --match-contract PriorArtComparison -vv
```

Expected shape:

| Scenario               | AUM (2%) | HWM-only (20%) | HIGHWATER (20% alpha) |
| ---------------------- | -------: | -------------: | --------------------: |
| Underperform HODL      |      > 0 |              0 |                 **0** |
| Flat / no alpha        |      > 0 |              0 |                 **0** |
| Beat HODL + HWM        |      > 0 |            > 0 |      **> 0, ≤ alpha** |
| Price up, matched HODL |      > 0 |            > 0 |                 **0** |

HIGHWATER is the only column that stays at zero whenever the curated book fails to beat the unmanaged HODL of epoch-start inventory.

## Pitch loop (deposit → rebalance → settle 0 → alpha → migrate)

```bash
forge test --match-contract DemoScoreboard -vv
```

## Keeper auto-rebalance

```bash
forge test --match-contract HighwaterKeeper -vv
```

Verifies that `shouldRebalance()` returns false when the pool is initialized at a tick inside the active range, and true when initialized outside it. `triggerRebalance()` moves the range and re-centers it around the current tick. Guards confirm the keeper cannot fire when the tick is in range, and that disabling via `setKeeper(address(0))` blocks the keeper entirely.

## Threat PoCs

```bash
forge test --match-contract HighwaterThreatPoCs -vv
```

## Optional Base fork smoke

```bash
BASE_RPC_URL=<rpc> forge test --match-contract HighwaterForkSmoke -vv
```

Confirms the canonical Base `PoolManager` from `hookmate` `AddressConstants` has bytecode on a live fork. Full vault deploy-on-fork is a follow-up once a CREATE2 salt is mined against that manager.
