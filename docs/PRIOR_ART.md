# Prior art — why HIGHWATER is not “another vault”

Winning UHI entries often ship an explicit prior-art table: same swap tape, head-to-head comparison, honest where priors win. This doc is that discipline for curation.

| Design | When manager is paid | Benchmark | Hook-native? |
|---|---|---|---|
| Yearn / vault performance fee | Accrual / harvest | Often HWM on vault share price only | No |
| Arrakis / managed LP vault | AUM or incentive | Strategy PnL off-chain / keeper | Wrapper, not ex-post on-pool |
| Bunni am-AMM / Harberger manager | Upfront rent for fee control | Lease price, not LP alpha | Yes (different problem) |
| Hindsight / IRF | Ex-post on **swap markout** | Post-trade drift | Yes (MEV theme) |
| UniStrata | Epoch waterfall | Variance-priced senior coupon | Yes (IL tranche theme) |
| **HIGHWATER** | **Ex-post on epoch settle** | **Unmanaged HODL of epoch-start inventory @ live sqrtPrice** | **Yes — curator pay** |

## What is new

1. **Curator compensation is decided after the epoch**, from the pool’s own path — same DNA as Hindsight, applied to UHI11 Active Management & Curation.
2. **Fee only on alpha above HODL *and* a classic high-water mark** — managing alone never pays.
3. **Verdict is oracle-anchored** — `settleEpoch` marks at an `IHighwaterOracle` reference price when configured and fails closed (zero fee) if the oracle is missing or disagrees with spot.

## What is deliberately not new

- Hook-owned liquidity + share vault: Arrakis / UniStrata pattern.
- Rebalance by a privileged address: every managed LP product.
- High-water marks: tradfi / Yearn.

Judges should score novelty on (1)–(3), not on “vault that rebalances.”

## Same-tape fee scoreboard (executable)

Pure models in [`src/comparators/PriorArtFeeModels.sol`](../src/comparators/PriorArtFeeModels.sol), asserted in [`test/PriorArtComparison.t.sol`](../test/PriorArtComparison.t.sol):

```bash
forge test --match-contract PriorArtComparison -vv
```

| Scenario | AUM skim | HWM-only (no HODL) | **HIGHWATER** |
|---|---|---|---|
| Underperform HODL | charges | — | **fee = 0** |
| Flat / managed, no edge | charges | fee = 0 | **fee = 0** |
| Beat HODL + new HWM | charges | charges | **fee on billable alpha** |
| NAV/share up but matched HODL | charges | charges | **fee = 0** |

Where priors win: AUM is simpler to explain and always produces revenue; HWM-only needs no inventory snapshot. HIGHWATER wins when the question is “did curation beat the LP it replaced?”

## Honest limits

- HODL ignores static-LP fee growth on a never-rebalanced range — simpler than a fee-growth-aware benchmark; a fee-growth-aware bench is v2.
- Short epochs are noisy; parameter choice is product, not proof of skill.
- Swap-path alpha tests show fees can beat HODL; they do not prove every rebalance is skillful.
