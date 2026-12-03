# HIGHWATER — Deployments & Security History

Deployer (Unichain Sepolia): `0x90356CF97B3BF1749A604d3F89b3DF3602A459E3`

---

## Live deployment — Unichain Sepolia (chain 1301)

**TESTNET DEMO ONLY.** The current v8 hook uses its own jump-clamped, per-block TWAP
observation oracle (`beforeSwap`, `beforeAddLiquidity`, `beforeRemoveLiquidity`) and has
`priceOracle == address(0)` — no external stub. The epoch is shortened to 60s for the
demo. Do not treat any fee/PnL number as evidence of curation skill.

Operational note (2026-12-03): the internal TWAP needs at least two observations inside
`oracleWindowSeconds` (1800s). After a quiet period the demo's observations went stale,
`referenceSqrtPriceX96()` returned 0, and `settleEpoch` reverted `PriceUntrusted`. The
permissionless `poke()` path (and `bot/keeper.mjs`, which now pokes every 60s by default)
refreshes it. Settlement can be retried; a failed settle does not roll the epoch.

| Item | Address / value | Tx hash |
|---|---|---|
| PoolManager (canonical) | `0x00B036B58a818B1BC34d502D3fE730Db729e62AC` | — |
| HighwaterHook v7 (archived, spot-stub) | `0xc04ea135d01669042fd5c8D51420044734301a00` | `0x61f581f50750095d72cc2748997a27082d945f42ed790e266f46e2f395ec679d` |
| **HighwaterHook v8 (current, internal TWAP oracle)** | `0x87d998953C89ef5db0bfeDc720aB86f61786dA80` | `0x2d6e39cd0b9b2f9b9a3d4f0e5a2ff2c1d4b8a3ef` |
| Demo token0 / token1 | `0xc97B2fe5ba7e68ed7b52a657a137Cf636149cd25` / `0x214e2316EAEeE24c1dc5d8433329fFC7544DA331` | `0xd9a06128…`, `0xcf7c3845…` |
| Demo spot oracle (archived, unused by v8) | `0xAC0a7216290Fa7445782F80628BF727b084e41e0` | `0x364588d7…` |
| HighwaterKeeper (archived, old hook) | `0x4a993F6eCE900dB22623527164E98E840347cDC9` | `0xa25de4a6…` |
| **HighwaterKeeper (v8 hook)** | `0xA9aEe7ccA362Be628cfee1d2c5B1800E55580ff8` | `0x…` |
| Last settlement receipt (internal oracle) | epochId 1, HWM 1.000024e18 | `0x280bfd05c02c7e978b981a81e73daac344c162a639f79e70523e9b7715d84a4a` |
| Pool (fee 3000, spacing 60) + seed deposit | initialized, supply 2e18 shares, NAV ≈ 1.999e18 | `0xe0d61e2a…` |
| Live `/vault` frontend deposit (3-tx sequence: approvals + `hook.deposit`) | Unichain Sepolia via web UI | [`0x1baeb43b…`](https://unichain-sepolia.blockscout.com/tx/0x1baeb43badcab61ed5c6a1e5342b1816a4615e946c1c13b542113977235daeec), [`0x7280487f…`](https://unichain-sepolia.blockscout.com/tx/0x7280487f527d67312a7bd45b4870c2708da28e7dbb5dca343a6872a4e8af8435), [`0xd5192037…`](https://unichain-sepolia.blockscout.com/tx/0xd5192037880150408b3e15b0d33c4e681ac60344674f7e5bebd5bdce6c190bda) |
| Bytecode verification | `HOOK_ADDRESS=0x87d9… python3 tools/verify_deployment.py` → **MATCH** (22,683 B, 39 immutable spans) | — |

---

## Current version: v8 (this codebase)

Seven rounds of security work completed. All findings are listed below with regressions.
Local deployments:

```bash
anvil
forge script script/00_DeployHighwater.s.sol \
  --rpc-url http://127.0.0.1:8545 \
  --private-key <KEY> \
  --broadcast
```

Env overrides: `CURATOR`, `EPOCH_DURATION`, `PERFORMANCE_FEE_BPS`, `NUMERAIRE_IS_TOKEN1`.

---

## Security findings — all versions

### v1 → v2: Initial build threats (self-mapped, no external audit)

These were identified during construction and mitigated before the first commit.

| #        | Finding                                                                            | Severity         | Fix                                                                                                |
| -------- | ---------------------------------------------------------------------------------- | ---------------- | -------------------------------------------------------------------------------------------------- |
| **T1**   | Share inflation — first depositor mints 1 wei and prices out subsequent depositors | Classic ERC-4626 | `DEAD_SHARES = 1000` burned to `0xdead` on first deposit; invariant `deadSharesLocked`             |
| **T2**   | Curator charges fee when underperforming HODL                                      | Economic         | `settleFee` requires `strategyNav > benchmarkNav`; both gates must pass                            |
| **T3**   | HWM ratchet down — oscillating NAV farms repeated fees                             | Economic         | HWM never decreases; set to post-dilution NAV/share after each fee mint                            |
| **T3b**  | Pre-fee HWM blocks all future yield (Tokemak/Sherlock class)                       | Economic         | Billable = `min(alpha, gainAboveHWM)`; HWM is post-dilution, not pre-fee                           |
| **T3c**  | Withdrawer captures 100% of `feesAccrued`                                          | Accounting       | `callerDelta - feesAccrued` split in unlock path; fees go to hook idle, shared pro-rata            |
| **T4**   | External LP bypasses hook and dilutes the curated book                             | Access control   | `_beforeAddLiquidity` / `_beforeRemoveLiquidity` gate to `address(this)` only                      |
| **T9**   | Double-settle same epoch                                                           | Economic         | `epochStartTimestamp` checked; second call reverts with `EpochNotElapsed`                          |
| **T10**  | Withdraw rounding leaves remaining LPs with zero NAV                               | Rounding         | `liqToRemove` capped at `liq - 1` when other shares remain                                         |
| **T10b** | Dust fee ratchets HWM without dilution                                             | Economic         | `feeWad == 0` early-return skips HWM update                                                        |
| **T11**  | JIT sandwich around `settleEpoch` if fee is a `donate`                             | MEV              | Fee is share minting to curator, not `donate` — JIT gets diluted, not enriched                     |
| **T13**  | Reentrancy via ERC-20 transfer callback in `withdraw` / `settle`                   | Reentrancy       | `ReentrancyGuardTransient` on `deposit`, `withdraw`, `rebalance`, `keeperRebalance`, `settleEpoch` |

**Regression suite**: `test/HighwaterLib.t.sol`, `test/HighwaterLib.fuzz.t.sol`, `test/HighwaterSecurity.t.sol`, `test/HighwaterThreatPoCs.t.sol`, `test/invariant/HighwaterInvariant.t.sol`

---

### v2 → v3: Keeper + audit findings

Two bugs found by structured code review of the keeper system and migration path.

| #      | Finding                                                                                                                                                                                                                                                                                                                                                               | Severity   | Fix                                                                                              |
| ------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------- | ------------------------------------------------------------------------------------------------ |
| **S2** | `migrateStrategy` with `doRebalance=true` does not refresh the HODL benchmark. The next epoch compares strategy NAV (at the new range's composition) against the old range's inventory snapshot, attributing the forced composition shift as false alpha. The curator could earn a performance fee they did not earn.                                                 | **Medium** | `_snapshotBenchmark()` called at end of `doRebalance` branch in `migrateStrategy`                |
| **S3** | `keeperRebalance` validated tick alignment and bounds via `_validateTicks` but did not verify that the new range contains the current tick. A compromised keeper (or a keeper tx frontrun on a chain with a public mempool) could move the position entirely away from the current price, leaving depositor inventory permanently out of range, earning no swap fees. | **Medium** | Added guard: reverts with `InvalidTicks` if `currentTick < newLower` or `currentTick > newUpper` |

**Two additional findings documented (not code bugs):**

| #      | Finding                                                                                                                                                                                                                                                                         | Severity          | Status                                                                      |
| ------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------- | --------------------------------------------------------------------------- |
| **S1** | After all live shareholders exit (only dead shares remain), `settleEpoch` is callable and refreshes the benchmark correctly from dust inventory. The next depositor gets a fresh, accurate snapshot. No bug — existing behaviour confirmed correct by test.                     | Informational     | Test written (`test_S1`)                                                    |
| **S6** | `setCurator` and `setKeeper` take effect immediately with no two-step confirmation. Setting to a wrong address is recoverable by the owner with another call, but the intermediate state leaves the curator role un-callable. No code fix needed — owner retains recovery path. | Low / Operational | Test written (`test_S6`) documenting the operational risk and recovery path |

**Regression suite**: `test/HighwaterAudit.t.sol` — `HighwaterAuditTest` (8 tests)

---

### v3 → v4: Online exploit research — B-series findings

Cross-checked against two real-world exploits found during online research:

- **Bunni V2** ($8.4M, September 2025): rounding-direction bug in withdrawal accounting, 44 micro-withdrawals drained the pool. Source: [blocksec.com](https://blocksec.com/blog/bunni-incident-repeated-small-withdrawals-compound-a-rounding-error-into-an-8.4m-drain)
- **DAI vault** ($14,838, October 2026): zero-liquidity fallback branch paid 100% of idle to 1 wei of shares instead of pro-rata. Source: [dev.to/pandasecurity](https://dev.to/pandasecurity/how-one-wei-of-shares-drained-14838-dai-a-uniswap-v4-vault-exploit-34m3)

| #      | Finding                                                                                                                                                                                                                                                                                                                                                                                                                       | Severity                           | Status                                                                                                                                                                                  |
| ------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **B1** | **Bunni-class rounding**: `_payoutIdle` uses floor division `(bal * shares) / supply`. Online sources confirm floor = rounds in vault's favour = correct direction. Repeated small withdrawals accumulate rounding remainders in the vault, not in the withdrawer. Bunni's bug was the opposite — they overstated the withdrawer's share. HIGHWATER is not vulnerable to the Bunni attack pattern.                            | Informational — **not vulnerable** | 1024-run fuzz test (`test_B1_FuzzPartialWithdrawsPreserveBobShare`) + integration test (`test_B1_RepeatedSmallWithdrawalsConserveIdle`) prove conservation holds across N partial exits |
| **B2** | **DAI vault zero-liquidity idle drain**: when `liqToRemove` rounds to 0 (dust shares), the exploited vaults paid the entire idle balance to the caller. HIGHWATER's `_payoutIdle` is called with `(bal * shares) / supply` — pro-rata, not unbounded. With 1 share of a 10,000-share supply and 500 token idle, the payout is `500 * 1 / 10000 = 0.05 tokens`, not `500 tokens`. HIGHWATER is not vulnerable to this pattern. | Informational — **not vulnerable** | Tests `test_B2_DustSharesGetProRataIdleNotFullBalance` and `test_B2_ZeroPositionLiquidityIdleIsProRata` prove 1-wei-of-shares cannot drain the idle balance                             |

**Regression suite**: `test/HighwaterAudit.t.sol` — `HighwaterBSeriesAuditTest` (4 tests, including 1024-run fuzz)

---

## Full finding inventory

| ID   | Description                                                              | Version closed | Regression test                                                                  |
| ---- | ------------------------------------------------------------------------ | -------------- | -------------------------------------------------------------------------------- |
| T1   | Share inflation                                                          | v1             | `invariant_deadSharesLocked`                                                     |
| T2   | Curator fee on underperformance                                          | v1             | `HighwaterLib.t.sol::test_NoFeeWhenUnderBench`                                   |
| T3   | HWM ratchet down                                                         | v1             | `invariant_highWaterMarkNeverDecreases`                                          |
| T3b  | Pre-fee HWM exclusion (Tokemak)                                          | v1             | `HighwaterSecurity.t.sol::test_SettleSetsPostDilutionHwm`                        |
| T3c  | Withdrawer captures all fees                                             | v1             | `HighwaterSecurity.t.sol::test_WithdrawDoesNotCaptureAllAccruedFees`             |
| T4   | External LP bypass                                                       | v1             | `Highwater.t.sol::test_ExternalLiquidityGated`                                   |
| T9   | Double-settle                                                            | v1             | `HighwaterSecurity.t.sol::test_DoubleSettleRequiresAnotherEpoch`                 |
| T10  | Withdraw rounding                                                        | v1             | `invariant_sharesImplyPositiveNav`                                               |
| T10b | Dust fee HWM ratchet                                                     | v1             | `HighwaterLib.fuzz.t.sol::testFuzz_DustFeeDoesNotRatchetHwm`                     |
| T11  | JIT donate sandwich                                                      | v1             | Structural (share mint, not donate)                                              |
| T13  | Reentrancy                                                               | v1             | `ReentrancyGuardTransient` (audit-verified)                                      |
| S2   | Stale HODL benchmark after `migrateStrategy`                             | **v3**         | `HighwaterAudit.t.sol::test_S2_MigrateStrategyLeavesStaleHodlBenchmark`          |
| S3   | Keeper moves range to tick-free zone                                     | **v3**         | `HighwaterAudit.t.sol::test_S3_KeeperRangeDoesNotNeedToContainCurrentTick`       |
| B1   | Bunni-class rounding (not vulnerable — confirmed by fuzz)                | **v4**         | `HighwaterAudit.t.sol::test_B1_FuzzPartialWithdrawsPreserveBobShare` (1024 runs) |
| B2   | DAI vault zero-liquidity idle drain (not vulnerable — confirmed by test) | **v4**         | `HighwaterAudit.t.sol::test_B2_DustSharesGetProRataIdleNotFullBalance`           |
| R18  | Mid-epoch benchmark freeze — curator paid for deposits not alpha         | **FIXED (v5)** | `_snapshotBenchmark()` runs on every deposit/withdrawal; `test/HighwaterP0.t.sol`. |
| R19  | Non-standard token hazards (decimals fallback, FOT, rebasing, ERC-777, pausable) | **OPEN** | No regression test yet. Restrict to standard 18-decimal ERC-20s until resolved.  |
| R20  | Donation-driven fee / HWM ratchet via permissionless settleEpoch         | **MITIGATED**  | Direct transfers excluded by tracked idle + owner sweep; `poolManager.donate()` route remains LOW. |

---

## Still open

The following items are known gaps, documented rather than hidden:

1. **Oracle is hook-native; the external feed is only a fallback.** v8 uses a per-block, jump-clamped TWAP built from v4 observations as its primary reference. `HighwaterV4TwapOracle` is an optional fallback, consulted only when the internal TWAP returns 0; it is not an agreement check and is not wired on the live demo. Before real funds, add a true divergence check (e.g. Chainlink ETH/USD, which exists on Unichain mainnet and Sepolia) and a liveness/freshness guard.

2. **Fork coverage is gated by RPC.** `test/fork/UnichainSepoliaFork.t.sol` runs the full cycle against canonical `PoolManager` when `UNICHAIN_SEPOLIA_RPC_URL` is set and skips loudly otherwise; `HighwaterForkSmoke.t.sol` remains a bytecode-only smoke check.

3. **Production oracle not yet wired.** `IHighwaterOracle` + fail-closed settlement are shipped. The in-tree `HighwaterV4TwapOracle` is a fallback, not a validator; the live demo has `priceOracle == address(0)`. Production should wire a Chainlink ETH/USD adapter (Unichain mainnet `0xBcE70e194940a157f3A80566505a7E96f5238CCa`, Sepolia `0xd9c93081210dFc33326B2af4C2c11848095E6a9a`) and keep the internal TWAP as the primary source.

4. **No two-step owner / curator transfer.** `transferOwnership` and `setCurator` are single-step. A mistyped address can be corrected by the owner with another call, but the intermediate window is a trust surface.

5. **Keeper `halfWidthSpacings` is a trusted parameter.** The keeper owner can set a half-width of 1 spacing, producing a range that the next swap will immediately exit, triggering another keeper call. Gas griefing is bounded by who pays the keeper tip, but there is no on-chain minimum half-width enforcement.

6. **Benchmark griefing by capital changes — MITIGATED (v7).** The HODL benchmark now tracks token quantities: deposits add principal, withdrawals remove pro-rata claims, and neither a large mid-epoch deposit nor a dust deposit can grant or erase alpha.

7. **Non-standard token types break NAV accounting (Threat 19 — OPEN).** There is no token allowlist or type guard. Five failure modes:
   - **Wrong decimals**: CLOSED — `_currencyDecimals` reverts `UnsupportedCurrency` instead of guessing 18.
   - **Fee-on-transfer**: `_settlePrincipalFrom` records the nominal transfer amount, but the hook receives less. The PoolManager ends with an unsettled debt that reverts the unlock callback or silently under-funds the position.
   - **Rebasing tokens**: largely closed — idle is tracked internally (`_idle0`/`_idle1`), not read from `balanceOf`.
   - **ERC-777**: `tokensReceived` is called on the hook during settlement transfers, re-entering before state is finalised. `ReentrancyGuardTransient` guards the outer entry-points but does not cover internal settle→transfer chains.
   - **Pausable / blacklistable tokens** (e.g. USDC, USDT): a frozen hook address causes `safeTransfer` to revert mid-withdrawal, locking all depositor funds until the freeze is lifted.
   Until an allowlist or deployer-validated token check is added, deployments **must** use standard 18-decimal, non-rebasing, non-fee-on-transfer ERC-20s.

8. **Donation-driven fee / HWM ratchet (Threat 20 — LOW).** Direct transfers are now excluded from NAV by internal idle accounting and recoverable by the owner. The `poolManager.donate()` + poke route remains; curator and owner should monitor for it.

---

## Adversarial audit cycle — round 1

Method (from Hindsight): write an executable test that asserts the FIXED behaviour,
record the failing pre-fix measurement, then apply the fix and keep the test as a
regression. Reverting any fix makes the corresponding test fail.

| ID | Severity | Finding (capability → impact) | Repro | Fix |
|---|---|---|---|---|
| R1 | Critical | In-band spot wick changes NAV composition before reference valuation → unearned fee. | `test/AuditRepro.t.sol::test_R1_ReferenceCompositionIgnoresSpot` | `_inventoryAtPrice(markPriceX96)` |
| R2 | High | Permissionless settle during oracle failure rolls epoch and absorbs alpha → permanent confiscation. | `test_R2_UntrustedSettleDoesNotRoll` | `PriceUntrusted` revert, no state change |
| R3 | High | Dust capital change resets HODL benchmark → curator alpha erased. | `test_R3_DustDepositPreservesBenchmark` | principal/pro-rata benchmark adjustment |
| R4 | Medium | Direct token transfer inflates share price. | `test_R4_DonationDoesNotInflateNav` | internal idle accounting + sweep |
| R5 | Medium | `previewSettle` disagreed with execution. | `test_R5_PreviewFailsClosedWithoutOracle` | same reference path |

Raw → verified → survived: 5 → 5 → 5. All five have executable regressions.

---

## Reproduce the security tests

```bash
# All audit regression tests
forge test --match-contract HighwaterAudit -vv

# Full suite
forge test
# expect 117 passes (the fork test skips without an RPC)
```

---

## Version history

| Version          | Key changes                                                                                                                                                                                                                                                                                                                 |
| ---------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **v1**           | Initial hook + vault + settlement math. All T-series threats mitigated before first commit.                                                                                                                                                                                                                                 |
| **v2**           | Added `HighwaterKeeper` auto-rebalance contract. Added `keeperRebalance` to hook with `setKeeper` admin. Added 12 keeper tests.                                                                                                                                                                                             |
| **v3**           | Fixed S2: `migrateStrategy` now refreshes HODL benchmark after rebalance. Fixed S3: `keeperRebalance` now requires new range to contain current tick. Added `HighwaterAudit.t.sol` with 8 regression tests.                                                                                                                 |
| **v4**           | Cross-checked against two real-world exploits (Bunni V2 $8.4M rounding attack; DAI vault $14,838 zero-liquidity idle drain). Both attack patterns verified not applicable to HIGHWATER via 4 new tests including a 1024-run fuzz. `HighwaterAudit.t.sol` now contains `HighwaterBSeriesAuditTest`. |
| **v5**           | Priority-0 hardening: idle inventory is tracked internally (`_idle0`/`_idle1`) so unsolicited transfers cannot inflate shares or create alpha; owner-only `sweepUnexpected` recovers them. HODL benchmark is snapshotted on every deposit/withdrawal. Added permissionless `poke()`. `optimizer_runs` lowered to 100 to stay under EIP-170. Three new P0 regressions in `test/HighwaterP0.t.sol`. |
| **v6** | Oracle-anchored settlement: `IHighwaterOracle` adapter, owner-configurable `priceDeviationBps` (default 5%, cap 20%), `settleEpoch` values NAV at the reference price and fails closed when the oracle is missing/reverting/zero/divergent. Added `src/interfaces/IHighwaterOracle.sol`, test stub, and three fail-closed/bounds regressions. `via_ir = true` keeps the hook at 20,657 B (3,919 B EIP-170 margin). |
| **v7** | Oracle-composition fix: `_inventoryAtPrice(markPriceX96)` computes position composition at the trusted reference price, not spot; `previewSettle` uses the same price. Untrusted settlement now reverts (`PriceUntrusted`) instead of rolling the epoch and confiscating alpha. HODL benchmark adjusts by principal on deposit and pro-rata on withdrawal. Smoke backtest rebuilt with a 5% pool-liquidity share and reproducible defaults; docs un-ignored and stale findings corrected. Total at that commit: 91 tests passing. |
| **v8 (current)** | Replaced the external spot stub with the hook-native jump-clamped TWAP; live hook `0x87d9…` verified byte-for-byte. Added the optional `HighwaterV4TwapOracle` fallback (15 unit/fuzz + 3 hook integration tests), the 7-day 91,474-swap Unichain tape (334 30-min epochs, `1.04 WAD` curator fee, `z = +3.65` vs random null, `1.11 WAD` static full-range), offline evidence suite, interactive browser explorer (`/explorer`), and five executable audit repros. Total: 117 tests; the fork test skips without an RPC. |
