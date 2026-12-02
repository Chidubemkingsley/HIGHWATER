# HIGHWATER evidence harness

Reproducible, offline re-pricing of real Uniswap v4 swaps on Unichain mainnet.
No RPC is needed to reproduce published numbers once the tape is committed.

---

## Status

**Current committed tape: 1,844 swaps / ~1 hour (smoke tape only).**
This is not an evidence-grade dataset. The harness itself prints:

> _"No skill claim is made from this tape — a 7-day archive tape is still required
> before drawing conclusions."_

The report.txt currently shows:

- curator fee = 0.00 WAD (not enough epochs to establish a signal)
- random-range null z = -1.12 (does not beat chance)

These numbers are correct — but they reflect too little data, not a broken model.
A 7-day tape with ~50,000+ swaps is needed.

---

## How to get a 7-day tape

Three paths, in order of preference:

### Path 1 — The Graph subgraph (recommended, free)

No RPC key required. Uses the official Uniswap v4 Unichain subgraph.

```bash
# Public gateway — no key, rate-limited (~20 req/min). Works for a one-off fetch.
python3 backtest/fetch_subgraph.py 7

# Authenticated gateway — faster, higher limits.
GRAPH_API_KEY=<your_key> python3 backtest/fetch_subgraph.py 7
```

Get a free Graph API key at [thegraph.com/studio](https://thegraph.com/studio).

Sources:

- Subgraph id: `EoCvJ5tyMLMJcTnLQwWpjAtPdn74PcrZgzfcT5bYxNBH`
  — [developers.uniswap.org/docs/ecosystem/subgraphs/overview](https://developers.uniswap.org/docs/ecosystem/subgraphs/overview)
- v4 swap schema: [developers.uniswap.org/docs/ecosystem/subgraphs/concepts/v4/queries](https://developers.uniswap.org/docs/ecosystem/subgraphs/concepts/v4/queries)

---

### Path 2 — Chainstack archive RPC (best raw-log option)

Chainstack supports Unichain mainnet with flat 1 RU/call pricing regardless of
method — `eth_getLogs` costs the same as `eth_blockNumber`, unlike Alchemy (60 CU)
or Infura (255 credits). Block range up to 10,000 per call.
Source: [docs.chainstack.com/docs/unichain-methods](https://docs.chainstack.com/docs/unichain-methods)

Chainstack also has a published tutorial for exactly this use case:
[docs.chainstack.com/docs/unichain-collecting-uniswapv4-eth-usdc-trades](https://docs.chainstack.com/docs/unichain-collecting-uniswapv4-eth-usdc-trades)

```bash
UNICHAIN_RPC_URL=https://unichain-mainnet.core.chainstack.com/<your_key> \
FETCH_BATCH=10000 python3 backtest/fetch.py 7
```

Get a node at [console.chainstack.com](https://console.chainstack.com) —
select Unichain, Global Node, Archive mode.

---

### Path 3 — Alchemy archive RPC

Alchemy supports Unichain mainnet.
Source: [alchemy.com/docs/chains/unichain](https://www.alchemy.com/docs/reference/unichain-api-quickstart)

RPC URL format: `https://unichain-mainnet.g.alchemy.com/v2/<your_key>`

Note: `eth_getLogs` costs 60 CU per call; archive calls cost ~26.7× a standard call.
On the free tier (300M CU/month) a 7-day fetch uses roughly 7M–15M CU depending
on how many blocks span 7 days (~600k blocks at ~1s/block).

```bash
UNICHAIN_RPC_URL=https://unichain-mainnet.g.alchemy.com/v2/<your_key> \
FETCH_BATCH=2000 python3 backtest/fetch.py 7
```

Get a key at [dashboard.alchemy.com/get-started](https://dashboard.alchemy.com/get-started).

---

### Path 4 — QuickNode (paid plans only)

QuickNode supports Unichain mainnet archive with 10,000 block ranges on paid plans
(5 blocks on free tier — not usable for this fetch).
Source: [quicknode.com/docs/unichain/eth_getLogs](https://www.quicknode.com/docs/unichain/eth_getLogs)

```bash
UNICHAIN_RPC_URL=https://<slug>.quiknode.pro/<key>/ \
FETCH_BATCH=10000 python3 backtest/fetch.py 7
```

---

### Path 5 — Infura

Infura supports Unichain mainnet.
Source: [docs.infura.io/reference/unichain/](https://docs.infura.io/reference/unichain/)

`eth_getLogs` costs 255 credits per call; the free tier is 100,000 credits/day.
A 7-day fetch at 1,000 blocks/call needs ~600 calls = ~153,000 credits over 7 days.

```bash
UNICHAIN_RPC_URL=https://unichain-mainnet.infura.io/v3/<your_key> \
FETCH_BATCH=1000 python3 backtest/fetch.py 7
```

---

## Run the evidence suite

```bash
# Reproduce published numbers from the committed tape (no RPC needed):
python3 backtest/compare.py

# After fetching a 7-day tape:
python3 backtest/compare.py

# Regenerate browser explorer data:
python3 backtest/export_explorer.py
```

---

## What it compares

Identical realized swaps re-priced under:

1. **HIGHWATER** — curated range centered on epoch-open tick. 20% ex-post fee
   only when strategy NAV beats the rolling HODL benchmark **and** clears the
   post-dilution high-water mark.
2. **Frozen HODL** of the epoch-start inventory at current price.
3. **Static full-range LP** at the same 5bp fee tier.
4. **Flat 5bp fee** on all volume.

The null runs 30 random ranges and prints the z-score. The script publishes
negative results and does not claim curation skill unless the null is defeated
(z > 2).

---

## Caveat

This is a replay model on realized swaps, not a claim about an on-chain HIGHWATER
position. It excludes gas, slippage, JIT, and MEV rebates. Fee accrual is
approximated with the documented in-range pro-rata rule. It is evidence about the
_decision rule_, not live PnL.

---

## Online sources

| Fact                                                                               | Source                                                                                                                                                                         |
| ---------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Unichain v4 PoolManager `0x1F98400000000000000000000000000000000004` (chain 130)   | [developers.uniswap.org/docs/protocols/v4/deployments](https://developers.uniswap.org/docs/protocols/v4/deployments)                                                           |
| WETH `0x4200…0006`, USDC `0x078d…57ad6`                                            | [developers.uniswap.org/docs/unichain/technical-information/contract-addresses](https://developers.uniswap.org/docs/unichain/technical-information/contract-addresses)         |
| ETH/USDC 5bp pool id `0x3258f413…acc39d9`                                          | [docs.chainstack.com/docs/unichain-collecting-uniswapv4-eth-usdc-trades](https://docs.chainstack.com/docs/unichain-collecting-uniswapv4-eth-usdc-trades)                       |
| Uniswap v4 Unichain subgraph id `EoCvJ5tyMLMJcTnLQwWpjAtPdn74PcrZgzfcT5bYxNBH`     | [developers.uniswap.org/docs/ecosystem/subgraphs/overview](https://developers.uniswap.org/docs/ecosystem/subgraphs/overview)                                                   |
| `Swap(bytes32,address,int128,int128,uint160,uint128,int24,uint24)` + PoolId filter | [github.com/Uniswap/v4-core/blob/main/src/interfaces/IPoolManager.sol](https://github.com/Uniswap/v4-core/blob/main/src/interfaces/IPoolManager.sol)                           |
| Fees accrue only in-range, pro-rata to active liquidity                            | [developers.uniswap.org/docs/get-started/concepts/fees](https://developers.uniswap.org/docs/get-started/concepts/fees)                                                         |
| `unclaimed = (feeGrowthCurrent - feeGrowthLast) * liquidity / Q128`                | [developers.uniswap.org/docs/protocols/v4/guides/managing-liquidity/calculate-fees](https://developers.uniswap.org/docs/protocols/v4/guides/managing-liquidity/calculate-fees) |
| Chainstack flat 1 RU/call pricing                                                  | [docs.chainstack.com/docs/unichain-methods](https://docs.chainstack.com/docs/unichain-methods)                                                                                 |
| Alchemy 60 CU per eth_getLogs                                                      | [alchemy.com/blog/how-we-rebuilt-historical-logs-for-speed](https://www.alchemy.com/blog/how-we-rebuilt-historical-logs-for-speed)                                             |
| Archive calls ~26.7x CU multiplier                                                 | [dev.to/openchainbench/the-archive-multiplier](https://dev.to/openchainbench/the-archive-multiplier-why-ethcall-at-a-historical-block-4c7g)                                    |
| QuickNode 10,000 block range (paid)                                                | [quicknode.com/docs/unichain/eth_getLogs](https://www.quicknode.com/docs/unichain/eth_getLogs)                                                                                 |
| Infura 255 credits per eth_getLogs                                                 | [chainstack.com/learn/compare/top-5-infura-alternatives](https://chainstack.com/learn/compare/top-5-infura-alternatives/)                                                      |
