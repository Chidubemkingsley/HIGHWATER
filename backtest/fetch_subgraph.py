#!/usr/bin/env python3
"""Fetch real Uniswap v4 ETH/USDC swaps on Unichain mainnet via The Graph subgraph.

This is the PREFERRED fetch path for the 7-day archive tape.
It requires no archive RPC key — The Graph's public gateway is sufficient for
historical queries. The output format is identical to fetch.py so compare.py
reads both interchangeably.

Sources (verified 2026-11-26):
  - Uniswap v4 Unichain subgraph id: EoCvJ5tyMLMJcTnLQwWpjAtPdn74PcrZgzfcT5bYxNBH
      https://developers.uniswap.org/docs/ecosystem/subgraphs/overview
  - GraphQL endpoint:
      https://gateway.thegraph.com/api/<API_KEY>/subgraphs/id/EoCvJ5tyMLMJcTnLQwWpjAtPdn74PcrZgzfcT5bYxNBH
  - Free/public endpoint (rate-limited, no key required):
      https://api.thegraph.com/subgraphs/name/uniswap/uniswap-v4-unichain
  - v4 swap schema fields: id, timestamp, pool.id, amount0, amount1,
      sqrtPriceX96, tick, sender, logIndex, transaction.blockNumber
      https://developers.uniswap.org/docs/ecosystem/subgraphs/concepts/v4/queries
  - ETH/USDC 5bp pool id on Unichain (chain 130):
      0x3258f413c7a88cda2fa8709a589d221a80f6574f63df5a5b6774485d8acc39d9
      https://docs.chainstack.com/docs/unichain-collecting-uniswapv4-eth-usdc-trades

Usage:
  # Using The Graph public gateway (free, rate-limited — works for 7-day fetch):
  python3 backtest/fetch_subgraph.py 7

  # Using a Graph API key (faster, higher limits):
  GRAPH_API_KEY=<key> python3 backtest/fetch_subgraph.py 7

  # Fetch fewer days for a quick smoke test:
  python3 backtest/fetch_subgraph.py 1

Output: backtest/swaps_eth_usdc_5bp.csv.gz (same format as fetch.py)
"""

import gzip
import json
import os
import sys
import time
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "swaps_eth_usdc_5bp.csv.gz")
STATE = os.path.join(HERE, "fetch_subgraph_state.json")

# The Graph subgraph for Uniswap v4 on Unichain (chain 130).
# Subgraph id confirmed at:
#   https://developers.uniswap.org/docs/ecosystem/subgraphs/overview
SUBGRAPH_ID = "EoCvJ5tyMLMJcTnLQwWpjAtPdn74PcrZgzfcT5bYxNBH"

# API key env var — leave empty to use the public (rate-limited) gateway.
_API_KEY = os.environ.get("GRAPH_API_KEY", "")

if _API_KEY:
    # Authenticated gateway — higher rate limits.
    # https://thegraph.com/docs/en/querying/querying-the-graph/
    SUBGRAPH_URL = (
        f"https://gateway.thegraph.com/api/{_API_KEY}"
        f"/subgraphs/id/{SUBGRAPH_ID}"
    )
else:
    # Public gateway — no key required, ~20 req/min, sufficient for a one-off fetch.
    # https://thegraph.com/docs/en/querying/querying-the-graph/#using-the-explorer
    SUBGRAPH_URL = (
        f"https://gateway.thegraph.com/api/subgraphs/id/{SUBGRAPH_ID}"
    )

# ETH/USDC 5bp pool id on Unichain mainnet.
# Source: https://docs.chainstack.com/docs/unichain-collecting-uniswapv4-eth-usdc-trades
POOL_ID = "0x3258f413c7a88cda2fa8709a589d221a80f6574f63df5a5b6774485d8acc39d9"

# GraphQL page size. The Graph hard-caps at 1000 per query.
PAGE_SIZE = 1000

# Seconds between retried requests on rate-limit (429).
RETRY_BACKOFF = [2, 4, 8, 16, 32, 64]

# ─── GraphQL query ────────────────────────────────────────────────────────────
# Paginates by `id` (cursor-based) so we never miss swaps on a block boundary.
# Fields match the v4 subgraph schema documented at:
#   https://developers.uniswap.org/docs/ecosystem/subgraphs/concepts/v4/queries
QUERY = """
query Swaps($poolId: String!, $afterId: String!, $first: Int!) {
  swaps(
    where: { pool: $poolId, id_gt: $afterId }
    orderBy: id
    orderDirection: asc
    first: $first
  ) {
    id
    timestamp
    transaction { blockNumber }
    logIndex
    sender
    amount0
    amount1
    sqrtPriceX96
    tick
  }
}
"""


def graphql(query: str, variables: dict, retries: int = 7) -> dict:
    """POST a GraphQL request to the subgraph, with exponential-backoff retries."""
    payload = json.dumps({"query": query, "variables": variables}).encode()
    for attempt in range(retries):
        try:
            req = urllib.request.Request(
                SUBGRAPH_URL,
                data=payload,
                headers={"Content-Type": "application/json", "Accept": "application/json"},
            )
            with urllib.request.urlopen(req, timeout=30) as resp:
                body = json.loads(resp.read())
            if "errors" in body:
                raise RuntimeError(f"GraphQL errors: {body['errors']}")
            return body["data"]
        except urllib.error.HTTPError as exc:
            if exc.code == 429 and attempt < retries - 1:
                wait = RETRY_BACKOFF[min(attempt, len(RETRY_BACKOFF) - 1)]
                print(f"  rate-limited (429), waiting {wait}s …", flush=True)
                time.sleep(wait)
                continue
            raise
        except Exception as exc:
            if attempt == retries - 1:
                raise
            wait = RETRY_BACKOFF[min(attempt, len(RETRY_BACKOFF) - 1)]
            print(f"  error ({exc}), retry in {wait}s …", flush=True)
            time.sleep(wait)
    raise RuntimeError("exhausted retries")


def utc_now_ts() -> int:
    import calendar, time as _time
    return int(calendar.timegm(_time.gmtime()))


def main() -> None:
    days = int(sys.argv[1]) if len(sys.argv) > 1 else 7
    cutoff_ts = utc_now_ts() - days * 86_400

    # Resume from last cursor if the state file exists.
    after_id = ""
    if os.path.exists(STATE):
        saved = json.load(open(STATE))
        saved_cutoff = saved.get("cutoff_ts", 0)
        # Restart if the cutoff moved more than 1 day earlier (new fetch window).
        if cutoff_ts >= saved_cutoff - 86_400:
            after_id = saved.get("last_id", "")

    mode = "at" if (os.path.exists(OUT) and after_id) else "wt"
    fh = gzip.open(OUT, mode, encoding="utf-8")
    if mode == "wt":
        fh.write("block,txIndex,logIndex,sender,amount0,amount1,"
                 "sqrtPriceX96,liquidity,tick,fee,timestamp\n")

    total = 0
    while True:
        data = graphql(QUERY, {
            "poolId": POOL_ID,
            "afterId": after_id,
            "first": PAGE_SIZE,
        })
        swaps = data.get("swaps", [])
        if not swaps:
            break

        kept = 0
        for s in swaps:
            ts = int(s["timestamp"])
            if ts < cutoff_ts:
                # Still advancing the cursor past old records.
                after_id = s["id"]
                continue

            block = int(s["transaction"]["blockNumber"])
            log_index = int(s.get("logIndex", 0))
            # The subgraph doesn't expose txIndex directly; use 0 as a placeholder.
            # compare.py only uses (block, logIndex) for ordering, not txIndex.
            tx_index = 0
            sender = s["sender"]
            # amount0/amount1 are signed strings (positive = in, negative = out)
            amount0 = int(float(s["amount0"]) * 1e18)   # subgraph returns decimal ETH
            amount1 = int(float(s["amount1"]) * 1e6)    # USDC 6-decimal
            sqrt_price = int(s["sqrtPriceX96"])
            # The subgraph doesn't expose liquidity per swap; use 0.
            # compare.py derives its own liquidity from the pool model.
            liquidity = 0
            tick = int(s["tick"])
            fee = 500  # 5bp pool — constant for this pool

            fh.write(
                f"{block},{tx_index},{log_index},{sender},"
                f"{amount0},{amount1},{sqrt_price},{liquidity},"
                f"{tick},{fee},{ts}\n"
            )
            after_id = s["id"]
            kept += 1

        total += kept
        print(f"  page: {len(swaps)} swaps fetched, {kept} in window, "
              f"{total} total so far (cursor: {after_id})", flush=True)

        json.dump({"last_id": after_id, "cutoff_ts": cutoff_ts}, open(STATE, "w"))

        if len(swaps) < PAGE_SIZE:
            # Last page.
            break

        # Polite delay to avoid hammering the gateway.
        time.sleep(0.5)

    fh.close()
    print(f"\nDone. {total} swaps written to {OUT}", flush=True)
    if total < 1000:
        print(
            "\nWARNING: fewer than 1,000 swaps — the evidence suite needs at least "
            "~5,000 swaps across 7 days to produce interpretable numbers.\n"
            "Options:\n"
            "  1. Provide GRAPH_API_KEY for the authenticated gateway (higher limits).\n"
            "  2. Use fetch.py with an archive RPC (Chainstack/Alchemy/QuickNode).\n"
            "See backtest/README.md for details.",
            flush=True,
        )


if __name__ == "__main__":
    main()
