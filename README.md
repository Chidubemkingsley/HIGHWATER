# HIGHWATER

**Managers don’t get paid for managing. They get paid for beating the LP they replaced.**

> Uniswap v4 hook for **UHI11 — Active Management & Curation**. Depositors hold ERC-20 vault shares (`HWTR`) while a curator sets the active tick range. When an epoch ends, `settleEpoch` marks the live book against a HODL snapshot of the inventory at the last capital change, using the settlement reference price (the hook’s internal TWAP, with an optional external fallback). The curator earns fee shares only if that mark shows alpha **and** NAV per share clears a high-water mark. Capital entering or leaving mid-epoch is never counted as alpha.

Built for the **UHI11 Hookathon** (theme: *Active Management & Curation *).

[![Uniswap v4](https://img.shields.io/badge/Uniswap-v4%20hook-FF007A.svg?logo=uniswap)](https://docs.uniswap.org/contracts/v4/overview)
[![Foundry](https://img.shields.io/badge/Built%20with-Foundry-FFDB1C.svg)](https://getfoundry.sh/)
[![Solidity](https://img.shields.io/badge/Solidity-0.8.30-363636.svg?logo=solidity)](https://soliditylang.org/)
[![Tests](https://img.shields.io/badge/tests-117%20passing-3FB950.svg)](#run-the-proofs)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

**Live:** [high-water-delta.vercel.app](https://high-water-delta.vercel.app/) · **Hook:** `0x87d998953C89ef5db0bfeDc720aB86f61786dA80` (Unichain Sepolia · all addresses in [`DEPLOYMENTS.md`](DEPLOYMENTS.md)) · **Demo video:** [youtu.be/3Iw9j_-4vfM](https://youtu.be/3Iw9j_-4vfM?si=fOj5te3qM5Nw-f40) · **Submission:** [`submission.md`](submission.md)

**Badge check (this repo):** hook is `BaseHook` + v4 `PoolManager`; tooling is Foundry; `foundry.toml` pins `solc_version = "0.8.30"`; `forge test` reports **117 passed, 0 failed** with `UNICHAIN_SEPOLIA_RPC_URL` set (the fork test skips loudly without it). The narrower judge filter `--match-contract 'Highwater|PriorArt|DemoScoreboard'` reports **105**; `LICENSE` is MIT.

**Evidence box:** `backtest/` ships a 7-day Unichain mainnet ETH/USDC 5bp swap tape (91,474 swaps across 334 30-min epochs, `2026-11-26` to `2026-12-03`, fetched via the Uniswap v4 subgraph with constant `Pool.liquidity`), an offline re-pricing suite with a 5% pool-liquidity share and a published random-range null, and an interactive browser explorer ([`/explorer`](<frontend/app/(site)/explorer/page.js>) · [`frontend/public/explorer.html`](frontend/public/explorer.html)). On the default epoch-open-centered range (`±5` spacings), HIGHWATER accrues **1.04 WAD** curator fee on **238.84 WAD** gross positive alpha (`rho = 0.4%`), beating the 30-draw random-range null (**0.33 WAD** mean, **`z = +3.65`**, **30/30** wins) while slightly trailing static full-range LP (**1.11 WAD**, flat 5bp **9107.35 WAD**); see [`backtest/report.txt`](backtest/report.txt). To refresh or fetch true per-swap liquidity via archive RPC, run `GRAPH_API_KEY=<key> python3 backtest/fetch_subgraph.py 7` or `UNICHAIN_RPC_URL=<archive> FETCH_BATCH=10000 python3 backtest/fetch.py 7`; see [`backtest/README.md`](backtest/README.md) for all five provider paths.

**Honesty box:** unaudited research MVP. All scoreboards below are local Foundry against a test `PoolManager` (plus pure math). No mainnet PnL is claimed.

## Live testnet deployment (Unichain Sepolia, chain 1301)

| Item                    | Address                                                              |
| ----------------------- | -------------------------------------------------------------------- |
| HighwaterHook v8        | `0x87d998953C89ef5db0bfeDc720aB86f61786dA80`                         |
| PoolManager (canonical) | `0x00B036B58a818B1BC34d502D3fE730Db729e62AC`                         |
| HighwaterKeeper         | `0xA9aEe7ccA362Be628cfee1d2c5B1800E55580ff8`                         |
| Oracle                  | hook-native TWAP; `priceOracle == address(0)` (**no external stub**) |

**Live `/vault` frontend deposit receipts (Unichain Sepolia — 3-tx sequence: `token0` approve, `token1` approve, `hook.deposit`):**

- [`0x1baeb43badcab61ed5c6a1e5342b1816a4615e946c1c13b542113977235daeec`](https://unichain-sepolia.blockscout.com/tx/0x1baeb43badcab61ed5c6a1e5342b1816a4615e946c1c13b542113977235daeec)
- [`0x7280487f527d67312a7bd45b4870c2708da28e7dbb5dca343a6872a4e8af8435`](https://unichain-sepolia.blockscout.com/tx/0x7280487f527d67312a7bd45b4870c2708da28e7dbb5dca343a6872a4e8af8435)
- [`0xd5192037880150408b3e15b0d33c4e681ac60344674f7e5bebd5bdce6c190bda`](https://unichain-sepolia.blockscout.com/tx/0xd5192037880150408b3e15b0d33c4e681ac60344674f7e5bebd5bdce6c190bda)

Deploy tx: CREATE2 via canonical proxy. The live runtime matches this repo byte-for-byte (`HOOK_ADDRESS=0x87d9… python3 tools/verify_deployment.py` → `MATCH`, 22,683 B, 39 immutable spans masked). Full addresses, tx hashes, pool seed state, and caveats are in [`DEPLOYMENTS.md`](DEPLOYMENTS.md). **This is a testnet demo, not production** — the live hook uses its internal TWAP. The optional external fallback (`HighwaterV4TwapOracle`) is in-tree but not wired (`priceOracle == address(0)`); it is a liveness fallback, not an agreement check. A production ETH/USDC deployment should add a Chainlink adapter plus a freshness/heartbeat guard.

---

## Idea

Most managed LP products take a cut of assets under management whether the manager beat a do-nothing LP or not.

HIGHWATER’s pay rule is different:

| Step               | What happens in code                                                          |
| ------------------ | ----------------------------------------------------------------------------- |
| Deposit / withdraw | Users move tokens through the hook; shares mint/burn (`deposit` / `withdraw`) |
| Curate             | `rebalance` moves the single hook-owned range (`onlyCurator`)                 |
| Clock              | After `epochDuration`, anyone may call `settleEpoch`                          |
| Verdict            | `strategyNav` vs `benchmarkNav` (rolling HODL snapshot) at live pool price    |
| Pay                | Mint curator shares only on billable alpha above the high-water mark          |

```text
deposit → curator rebalance → time passes → settleEpoch()
                                    │
              strategyNav  ?  HODL(bench amounts @ live sqrtPrice)
                                    │
                   lose or flat or below HWM  →  fee = 0
                   win + new HWM              →  mint HWTR to curator
```

---

## How the pieces connect

```text
Users ── deposit / withdraw ──► HighwaterHook (ERC-20 "HWTR")
                                     │
                                     │ one liquidity position (POSITION_SALT)
                                     ▼
                              Uniswap v4 PoolManager
                                     ▲
Curator ── rebalance ────────────────┤  (modifier: onlyCurator)
Keeper  ── keeperRebalance ──────────┤  (only when tick is out of range)
Owner   ── migrateStrategy / setCurator / setKeeper / transferOwnership
Anyone  ── settleEpoch ──────────────┘  (after epochDuration)
```

Hook flags used: `afterInitialize`, `beforeAddLiquidity`, `beforeRemoveLiquidity`, `beforeSwap`. External `modifyLiquidity` reverts unless `sender == address(this)`.

| Module                  | Job                                                                                                                                                      | Who holds tokens?                                  | What we actually tested           |
| ----------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------- | --------------------------------- |
| `HighwaterHook`         | custody path + shares + range + settle                                                                                                                   | Hook pulls/pushes via `unlock` + `CurrencySettler` | Integration suites on local PM    |
| `HighwaterKeeper`       | auto-rebalance when tick leaves range                                                                                                                    | n/a                                                | 12 keeper tests                   |
| `HighwaterV4TwapOracle` | optional external fallback — wraps a correlated v4 pool's OZ `V3TruncatedOracleAdapter`; owner-wireable via `setPriceOracle`, not wired on the live demo | n/a                                                | 15 unit/fuzz + 3 hook integration |
| `HighwaterLib`          | fee + HWM + share math (pure)                                                                                                                            | n/a                                                | Unit + 1024-run fuzz              |
| `NavLib`                | mark inventory to WAD numéraire                                                                                                                          | n/a                                                | Unit + used by hook views         |
| `PriorArtFeeModels`     | toy AUM / HWM-only fees for comparison                                                                                                                   | n/a                                                | `PriorArtComparison` tape         |

---

## UHI11 fit

| Track ask               | This codebase                                                                                   |
| ----------------------- | ----------------------------------------------------------------------------------------------- |
| Vault / gated liquidity | Hook-owned range; add/remove gated to the hook; depositors get `HWTR`                           |
| Curated LP              | `curator` alone calls `rebalance`                                                               |
| Auto-rebalancing        | `HighwaterKeeper` triggers `keeperRebalance` when the pool tick drifts outside the active range |
| Performance             | Ex-post fee in `settleEpoch` + `HighwaterLib.settleFee`                                         |

---

## Vault behavior (what the hook does)

- One shared concentrated position (`POSITION_SALT`). First deposit also mints `DEAD_SHARES` (1000) to `0xdead`.
- `strategyNav` = position token amounts + fee-growth owed + **internally tracked idle** (`idleBalances()`), valued with `NavLib` from pool `sqrtPriceX96`. Raw ERC-20/ETH balances are deliberately not used: unsolicited transfers cannot move share price or create fake alpha.
- `benchmarkNav` = `(benchAmount0, benchAmount1)` snapshotted at the last deposit/withdrawal/settlement, valued the same way at the **current** price.
- On `modifyLiquidity`, the unlock path splits `callerDelta` into principal vs `feesAccrued` (per the v4 `IPoolManager` reference): fees go to tracked idle; principal is what the user pays or receives.
- `poke()` is permissionless: a zero-delta `modifyLiquidity` realises uncollected fees into tracked idle without settling an epoch.
- `sweepUnexpected(token, to)` (owner-only) recovers tokens sent to the hook outside the unlock path; shareholder idle is never sweepable.
- Withdraw: pro-rata liquidity + idle; will not empty the book while other shares remain; reverts if remaining supply would mark to zero NAV.

Source: [`src/HighwaterHook.sol`](src/HighwaterHook.sol).

---

## Settlement math (what earns the curator)

**Settlement price is oracle-anchored.** v4 has no built-in oracle. The hook’s primary reference is its own jump-clamped TWAP, built from per-block observations on swaps and liquidity changes. `setPriceOracle` optionally wires an `IHighwaterOracle` fallback, consulted only when the internal TWAP returns 0 (for example, a young or quiet pool). `settleEpoch` values the position and the HODL benchmark at the **reference price**, and checks spot against it. If no trusted reference exists — internal TWAP unavailable, fallback reverts or returns zero, or spot deviates beyond `priceDeviationBps` (default 5%, cap 20%) — `settleEpoch` reverts `PriceUntrusted` without rolling the epoch. `previewSettle()` uses the same reference path and returns fee 0 when the price is untrusted; it does not poke.

On `settleEpoch` (when liquidity > 0 the hook first pokes with `liquidityDelta = 0` to realize fees into idle):

1. `alpha = strategyNav - benchmarkNav` (0 if strategy ≤ bench).
2. Billable = `min(alpha, strategyNav - HWM·shares)` when NAV/share is above the mark; else fee = 0.
3. `fee = billable * performanceFeeBps / 10_000` (constructor cap `MAX_FEE_BPS = 5000`).
4. If `fee` floors to 0, the high-water mark does **not** move.
5. Otherwise mint `curatorSharesForFee` to `curator`, set HWM to post-dilution NAV/share, bump `epochId`, refresh the HODL snapshot.

Pure implementation: [`src/libraries/HighwaterLib.sol`](src/libraries/HighwaterLib.sol).

### Comparison tape (toy models, same inputs)

[`PriorArtFeeModels`](src/comparators/PriorArtFeeModels.sol) is **not** a port of another protocol. It is a tiny AUM skim and a share-price-HWM-only formula so we can put three numbers on one row.

| Tape                    | AUM skim (2% of NAV) | HWM-only (20% of gain) | HIGHWATER (20% of billable) |
| ----------------------- | -------------------- | ---------------------- | --------------------------- |
| Under HODL bench        | charges              | 0 (if nps ≤ mark)      | **0**                       |
| Flat vs bench           | charges              | 0                      | **0**                       |
| Beat bench + new HWM    | charges              | charges                | **charges, ≤ alpha**        |
| nps up but matched HODL | charges              | charges                | **0**                       |

Reproduce: `forge test --match-contract PriorArtComparison -vv` · notes in [`docs/PRIOR_ART.md`](docs/PRIOR_ART.md).

---

## Functions you call

```solidity
// Shares
deposit(amount0Max, amount1Max, minShares)  → (shares, amount0, amount1)
withdraw(shares, minAmount0, minAmount1)    → (amount0, amount1)

// Curator-only
rebalance(newLower, newUpper)

// Keeper-only (when tick is outside active range)
keeperRebalance(newLower, newUpper)

// Owner-only
migrateStrategy(newCurator, newLower, newUpper, doRebalance)
setCurator(newCurator)
setKeeper(newKeeper)          // pass address(0) to disable
transferOwnership(newOwner)

// Anyone after epochDuration
settleEpoch() → (feeWad, curatorShares)
previewSettle() → (strategyNav, benchmarkNav, alpha, fee, curatorShares)  // view; does not poke

// Views
strategyNav() / benchmarkNav() / idleBalances() / poolKey() / highWaterMark / epochId / keeper / …
```

Constructor: `PoolManager`, `owner`, `curator`, `epochDuration` (>0), `performanceFeeBps` (≤5000), `numeraireIsToken1`.

**HighwaterKeeper** (separate contract, `src/HighwaterKeeper.sol`):

```solidity
// Deploy
keeper = new HighwaterKeeper(hook, halfWidthSpacings);
hook.setKeeper(address(keeper));  // owner registers it on the hook

// Anyone calls when shouldRebalance() == true
keeper.triggerRebalance()

// Views
keeper.shouldRebalance() → bool
keeper.computeNewRange()  → (int24 newLower, int24 newUpper)

// Owner-only config
keeper.updateHalfWidth(newHalfWidthSpacings)
```

**HighwaterV4TwapOracle** (optional external fallback, `src/oracles/HighwaterV4TwapOracle.sol`):

```solidity
// Deploy: point at the V3TruncatedOracleAdapter of a correlated v4 pool
// (emitted in AdaptersDeployed when OracleHookWithV3Adapters creates that pool).
// The adapter cannot attach to an existing canonical pool, so the reference pool
// must be newly created and seeded. Verify its pair/order/decimals match yours.
oracle = new HighwaterV4TwapOracle(truncatedAdapterAddress, twapWindowSeconds);
hook.setPriceOracle(address(oracle));   // optional; pass address(0) to disable

// IHighwaterOracle — consulted by settleEpoch only if the internal TWAP is 0
oracle.getReferenceSqrtPriceX96(poolKey) → uint160  // reverts when unavailable

// Immutables
oracle.adapter()     → IV3TruncatedOracleAdapter
oracle.twapWindow()  → uint32   // 300–7200 seconds
```

The feed is **not** an agreement check and does not override the internal TWAP. Settlement remains fail-closed: if no trusted reference exists, or the chosen reference diverges from spot by more than `priceDeviationBps`, `settleEpoch` reverts `PriceUntrusted` — retry later, no permanent lock. The oracle ignores `PoolKey`; the deployer must verify the reference pool matches the hook pool.

---

## Run the proofs

```bash
forge install
forge build
forge test                                                       # expect 117 passed (fork test skips without an RPC)
forge test --match-contract 'Highwater|PriorArt|DemoScoreboard'   # optional narrower filter: 105 passes
```

Useful slices:

```bash
forge test --match-contract PriorArtComparison -vv
forge test --match-contract DemoScoreboard -vv
forge test --match-contract HighwaterAudit -vv
forge test --match-contract HighwaterKeeper -vv
forge test --match-contract HighwaterSwapAlpha -vv
forge test --match-contract HighwaterThreatPoCs -vv
forge test --match-contract HighwaterSecurity -vv
forge test --match-contract HighwaterInvariant -vv

# offline evidence suite over a committed real Unichain swap tape (see backtest/README.md)
python3 backtest/compare.py

# full fork cycle against canonical Unichain Sepolia PoolManager (skips without RPC)
UNICHAIN_SEPOLIA_RPC_URL=<rpc> forge test --match-path 'test/fork/*' -vv

# heavier invariant/fuzz profile from foundry.toml
forge test --profile intense --match-contract Highwater -vv

# optional: Base PoolManager code-length check only
BASE_RPC_URL=<rpc> forge test --match-contract HighwaterForkSmoke -vv
```

| File                                                   | Asserts in this repo                                                                                                                                                                                        |
| ------------------------------------------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `HighwaterLib.t.sol` / `HighwaterLib.fuzz.t.sol`       | Fee bounds, HWM monotone, post-dilution mark, dust fee does not ratchet (fuzz runs = 1024 default)                                                                                                          |
| `PriorArtComparison.t.sol`                             | Same-input fee tape above                                                                                                                                                                                   |
| `Highwater.t.sol`                                      | Deposit, withdraw, rebalance auth, migrate, settle 0 / settle > 0                                                                                                                                           |
| `HighwaterKeeper.t.sol`                                | shouldRebalance, computeNewRange, triggerRebalance, guards, disabled keeper, admin                                                                                                                          |
| `HighwaterAudit.t.sol`                                 | S2 benchmark refresh after migrateStrategy, S3 keeper range covers tick, S5 withdraw EVM revert, S6 curator recovery                                                                                        |
| `HighwaterAudit.t.sol` (B-series)                      | B1 Bunni-class rounding conservation (1024-run fuzz), B2 DAI vault zero-liquidity idle drain not applicable                                                                                                 |
| `HighwaterV4TwapOracle.t.sol` / `...Integration.t.sol` | Zero/positive/negative mean tick, floor rounding, adapter revert propagation, constructor guards, PoolKey ignored, 1024-run fuzz; hook-level fallback, divergence fail-closed, and internal-TWAP precedence |
| `HighwaterSwapAlpha.t.sol`                             | Swaps create alpha vs HODL; settle mints curator shares                                                                                                                                                     |
| `HighwaterSecurity.t.sol`                              | Double-settle, HWM gate, fee/principal idle split, post-dilution HWM on-chain                                                                                                                               |
| `HighwaterThreatPoCs.t.sol`                            | Out-of-range path settles with fee 0; two-LP withdraw conservation soft check                                                                                                                               |
| `DemoScoreboard.t.sol`                                 | Scripted deposit → rebalance → settle 0 → inject alpha → settle → migrate                                                                                                                                   |
| `invariant/HighwaterInvariant.t.sol`                   | Default **64 runs × 32 depth**; intense profile **256 × 64**                                                                                                                                                |

More notes: [`docs/demos/local-scoreboard.md`](docs/demos/local-scoreboard.md) · [`docs/THREAT_MAP.md`](docs/THREAT_MAP.md) · [`DEPLOYMENTS.md`](DEPLOYMENTS.md).

### Offline evidence (7-day Unichain tape)

Re-pricing **91,474** real Uniswap v4 ETH/USDC 5bp swaps on Unichain mainnet (`2026-11-26 11:58:10 UTC` .. `2026-12-03 14:06:24 UTC`, `334` epochs of `0.50 h`, `position_share = 0.05`, subgraph constant `Pool.liquidity = 107698588964217116`):

| Metric / Strategy                  | Result                           | Notes                                                                  |
| ---------------------------------- | -------------------------------- | ---------------------------------------------------------------------- |
| **HIGHWATER curator fee**          | **1.04 WAD**                     | Default `halfwidth = 5` spacings centered on epoch-open tick           |
| Gross positive alpha               | **238.84 WAD**                   | Effective capture `rho = 0.4%` (HWM + benchmark gated)                 |
| Static full-range LP fee           | **1.11 WAD**                     | Same HWM fee rule over `[-887272, 887272]` (slightly beats fixed `±5`) |
| Flat 5bp fee (all volume)          | **9107.35 WAD**                  | Unconditional pool volume reference                                    |
| Random-range null (30 draws)       | **0.33 WAD** mean, **z = +3.65** | Beats random null in **30/30** draws (`z > 2`)                         |
| Horizon sensitivity (`2 / 5 / 10`) | **0.82 / 1.04 / 1.11 WAD**       | Same tape at 2, 5, and 10 tick spacings                                |

Reproduce offline with `python3 backtest/compare.py`, inspect interactively at `/explorer` ([`frontend/app/(site)/explorer/page.js`](<frontend/app/(site)/explorer/page.js>) · [`frontend/public/explorer.html`](frontend/public/explorer.html)), or see [`backtest/README.md`](backtest/README.md) for the subgraph liquidity caveat and archive-RPC fetch paths.

---

## Deploy (local)

```bash
anvil
forge script script/00_DeployHighwater.s.sol \
  --rpc-url http://127.0.0.1:8545 \
  --private-key <KEY> \
  --broadcast
```

Script mines CREATE2 for the permission flags and deploys `HighwaterHook`. Env overrides: `CURATOR`, `EPOCH_DURATION`, `PERFORMANCE_FEE_BPS`, `NUMERAIRE_IS_TOKEN1`, `PRICE_ORACLE` (optional `IHighwaterOracle` fallback; the internal TWAP is primary).

For a real chain, set `TOKEN0`, `TOKEN1` and `HOOK_ADDRESS`, then initialize and seed through the hook (PositionManager cannot add through the gate):

```bash
export UNICHAIN_SEPOLIA_RPC_URL=https://sepolia.unichain.org
export HOOK_ADDRESS=<deployed hook>
export TOKEN0=<currency0> TOKEN1=<currency1>
forge script script/04_InitializeAndDeposit.s.sol --rpc-url $UNICHAIN_SEPOLIA_RPC_URL --private-key <KEY> --broadcast
forge script script/05_DeployKeeper.s.sol --rpc-url $UNICHAIN_SEPOLIA_RPC_URL --private-key <KEY> --broadcast

# Optional liveness bot (on-chain calls are permissionless; the bot is not a requirement).
# It pokes on an interval to keep the internal TWAP fresh, then settles matured epochs.
# KEEPER_ADDRESS is optional; without it the bot only pokes/settles.
cd bot && npm i && PRIVATE_KEY=<KEY> HOOK_ADDRESS=<hook> [KEEPER_ADDRESS=<keeper>] node keeper.mjs
```

Live Unichain Sepolia addresses, tx hashes and the byte-level verification result are recorded in [`DEPLOYMENTS.md`](DEPLOYMENTS.md). The live deployment uses its **internal TWAP**; `priceOracle == address(0)` (no external stub).

---

## Risk notes (code-backed, not an audit)

See [`docs/THREAT_MAP.md`](docs/THREAT_MAP.md).

- Unaudited — do not put real funds in.
- 117 Foundry tests passing; invariants cover HWM, fee ≤ alpha (preview), dead shares, live shares ⇒ NAV > 0.
- Fee math caps billable alpha; HWM only rises on a nonzero fee and uses post-dilution NAV/share.
- Accrued swap fees are not paid entirely to the withdrawing user; they enter idle and are shared.
- Performance pay is share minting to `curator`, not a `donate` to in-range LPs.
- Only the hook may change the curated liquidity; `rebalance` is curator-gated; `keeperRebalance` is keeper-gated (only fires when tick is outside the active range); migration is owner-gated.
- Settlement uses the internal TWAP first and an optional `IHighwaterOracle` fallback only when the internal TWAP is 0. If no trusted reference exists, or the chosen reference is spot-deviant beyond `priceDeviationBps`, `settleEpoch` reverts `PriceUntrusted` (no epoch roll); `previewSettle` returns fee 0 in that case.
- Owner/curator can still choose a harmful range or migrate curation; LPs’ recourse is withdraw.
- Keeper can only call `keeperRebalance` when the tick is out of range, and the new range must contain the current tick (enforced on-chain) — a compromised keeper cannot move the position to a tick-free zone.
- `migrateStrategy` with `doRebalance=true` refreshes the HODL benchmark to the post-migration inventory, preventing spurious alpha from a forced range change. (S2 fix.)

---

## Five-minute walkthrough

```bash
forge test --match-contract DemoScoreboard -vv
```

1. Deposit → shares + HODL snapshot.
2. Curator `rebalance`.
3. Warp past epoch → `settleEpoch` → fee **0** when flat.
4. Add idle inventory (simulated alpha) → settle → curator receives shares.
5. Owner `migrateStrategy`.

---

## Limits we state upfront

- HODL bench ignores “what a static full-range LP would have earned in fees.” That is intentional simplicity.
- Short `epochDuration` values are noisy.
- Swap-alpha tests show fees _can_ beat HODL; they do not prove every rebalance is skill.
- Sepolia deployment receipts are in [`DEPLOYMENTS.md`](DEPLOYMENTS.md); Base is not deployed.

---

## Layout

| Path                                                                             | Role                                              |
| -------------------------------------------------------------------------------- | ------------------------------------------------- |
| [`src/HighwaterHook.sol`](src/HighwaterHook.sol)                                 | Hook + vault + settle                             |
| [`src/HighwaterKeeper.sol`](src/HighwaterKeeper.sol)                             | Auto-rebalance keeper                             |
| [`src/oracles/HighwaterV4TwapOracle.sol`](src/oracles/HighwaterV4TwapOracle.sol) | Optional external settlement fallback             |
| [`src/interfaces/IHighwaterOracle.sol`](src/interfaces/IHighwaterOracle.sol)     | Oracle adapter interface                          |
| [`src/libraries/NavLib.sol`](src/libraries/NavLib.sol)                           | Price mark helpers                                |
| [`src/libraries/HighwaterLib.sol`](src/libraries/HighwaterLib.sol)               | Fee / HWM / shares                                |
| [`src/comparators/PriorArtFeeModels.sol`](src/comparators/PriorArtFeeModels.sol) | Comparison toys                                   |
| [`FEEDBACK.md`](FEEDBACK.md)                                                     | v4 builder notes from this build                  |
| [`DEPLOYMENTS.md`](DEPLOYMENTS.md)                                               | Version history, all security findings, open gaps |

## License

MIT
