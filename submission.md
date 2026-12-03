# HIGHWATER — UHI11 Submission

**Managers don’t get paid for managing. They get paid for beating the LP they replaced.**

- **Live App:** https://high-water-delta.vercel.app/
- **Demo Video (4:30 walkthrough):** https://youtu.be/3Iw9j_-4vfM?si=fOj5te3qM5Nw-f40
- **Repository:** https://github.com/Chidubemkingsley/HIGHWATER
- **Track:** **UHI11 — Active Management & Curation**
- **Hook (Unichain Sepolia, chain 1301):** `0x87d998953C89ef5db0bfeDc720aB86f61786dA80` (all addresses & receipts in [`DEPLOYMENTS.md`](DEPLOYMENTS.md))

---

## What HIGHWATER builds

HIGHWATER is a Uniswap v4 vault-and-curation hook (`HWTR` ERC-20 shares) where curators set the active liquidity range, an optional permissionless keeper auto-rebalances out-of-range liquidity, and performance fees are paid **only** when the strategy beats a rolling HODL benchmark of deposited inventory **and** clears a post-dilution high-water mark (`HWM`).

### UHI11 alignment

| Track Pillar | Implementation |
|---|---|
| **Vault & Token-Gated Hooks** | `HighwaterHook` owns a single concentrated v4 position (`POSITION_SALT`); `beforeAddLiquidity` / `beforeRemoveLiquidity` revert for any external sender (`sender != address(this)`). Depositors hold `HWTR` shares; `DEAD_SHARES = 1000` locked on first deposit. |
| **Curated LP Network Hooks** | Designated `curator` directs `rebalance(newLower, newUpper)` on depositors' behalf without touching principal custody or diluting the book with external LPs. |
| **Auto-Rebalancing Hooks** | `HighwaterKeeper` (`0xA9aEe7ccA362Be628cfee1d2c5B1800E55580ff8`) triggers `keeperRebalance()` only when the active tick exits `[tickLower, tickUpper]` and enforces that the new range contains the current tick (`S3`). |
| **Performance & Strategy Hooks** | Dual-gated ex-post fee in `settleEpoch()` + `HighwaterLib.settleFee`, owner-gated `migrateStrategy()` (refreshing the HODL benchmark on forced rebalance, `S2`), and a reproducible 91,474-swap backtest + interactive browser `/explorer`. |

---

## Live Unichain Sepolia Deployment & On-Chain Receipts

| Component | Address / Proof |
|---|---|
| **HighwaterHook (v8)** | `0x87d998953C89ef5db0bfeDc720aB86f61786dA80` |
| **PoolManager (canonical)** | `0x00B036B58a818B1BC34d502D3fE730Db729e62AC` |
| **HighwaterKeeper (v8)** | `0xA9aEe7ccA362Be628cfee1d2c5B1800E55580ff8` |
| **Oracle** | Hook-native jump-clamped per-block TWAP (`priceOracle == address(0)` fallback unset on demo) |
| **Bytecode verification** | `HOOK_ADDRESS=0x87d9… python3 tools/verify_deployment.py` → `MATCH` (`22,683 B`, `39` immutable spans masked) |
| **Settlement receipt** | [`0x280bfd05…`](https://unichain-sepolia.blockscout.com/tx/0x280bfd05c02c7e978b981a81e73daac344c162a639f79e70523e9b7715d84a4a) (`epochId 1`, `HWM = 1.000024e18`) |

**Live `/vault` frontend deposit receipts (3-tx sequence: `token0` approve, `token1` approve, `hook.deposit`):**
- https://unichain-sepolia.blockscout.com/tx/0x1baeb43badcab61ed5c6a1e5342b1816a4615e946c1c13b542113977235daeec
- https://unichain-sepolia.blockscout.com/tx/0x7280487f527d67312a7bd45b4870c2708da28e7dbb5dca343a6872a4e8af8435
- https://unichain-sepolia.blockscout.com/tx/0xd5192037880150408b3e15b0d33c4e681ac60344674f7e5bebd5bdce6c190bda

---

## 7-Day Real-Data Backtest & Interactive Explorer

- **Live explorer:** https://high-water-delta.vercel.app/explorer (re-prices all **91,474** swaps in-browser)
- **Evidence page:** https://high-water-delta.vercel.app/evidence
- **Offline suite:** `python3 backtest/compare.py` (reproduced in CI against [`backtest/evidence.json`](backtest/evidence.json) and [`backtest/report.txt`](backtest/report.txt))

| Metric (91,474 Unichain ETH/USDC 5bp swaps · 334 × 30m epochs) | Result |
|---|---|
| **HIGHWATER curator fee (`halfwidth = ±5`)** | **1.04 WAD** |
| **Gross positive alpha** | **238.84 WAD** (`rho = 0.4%` effective capture) |
| **Random-range null (30 draws)** | **0.33 WAD** mean, **`z = +3.65`**, wins **30/30** |
| **Static full-range LP (same HWM rule)** | **1.11 WAD** |
| **Flat 5bp pool volume** | **9107.35 WAD** |
| **Horizon sensitivity (`2 / 5 / 10` spacings)** | **0.82 / 1.04 / 1.11 WAD** |

*Honest note:* Subgraph tape uses constant `Pool.liquidity = 107698588964217116` scaled by `5%`. Fixed `±5` centering beats all 30 random-range draws (`z = +3.65`), while still slightly trailing static full-range LP (`1.04` vs `1.11 WAD`) over this 7.09-day window.

---

## Security & Verification

- **Foundry suite:** **117 tests passing** (`forge test`; fork test in `test/fork/UnichainSepoliaFork.t.sol` runs with `UNICHAIN_SEPOLIA_RPC_URL` and skips loudly without RPC), including `1,024`-run fuzz suites and `64 × 32` (`256 × 64` intense) invariants.
- **7 structured internal & adversarial security rounds (`v1`–`v8`):** T1–T13 threat mitigations, S2/S3 keeper & migration fixes, B1/B2 Bunni-rounding and DAI zero-liquidity idle checks, P0 internal idle & benchmark tracking, fail-closed `PriceUntrusted` settlement, and 5 executable audit repros (`R1`–`R5` in [`test/AuditRepro.t.sol`](test/AuditRepro.t.sol)). Full inventory and open gaps (no external paid audit yet; standard 18-decimal ERC-20 scope; production Chainlink agreement/freshness check) are documented in [`DEPLOYMENTS.md`](DEPLOYMENTS.md).
