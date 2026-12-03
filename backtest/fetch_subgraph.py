#!/usr/bin/env python3
"""Fetch real Uniswap v4 ETH/USDC swaps on Unichain mainnet via The Graph subgraph.

This is an alternative to the archive-RPC path in fetch.py. It requires a Graph
API key: The Graph gateway no longer serves this query unauthenticated (verified
2026-12-03: `auth error: missing authorization header`). A free key is enough.

The subgraph `Swap` entity does not expose per-swap active liquidity. To avoid
writing an all-zero liquidity tape that compare.py would silently treat as zero
volume, this script reads the pool's current in-range `Pool.liquidity` once and
uses it as a constant for every row. That matches compare.py's fixed
POSITION_SHARE model, but it is an approximation; use fetch.py with an archive
RPC when you need true per-swap liquidity.

Sources (verified 2026-12-03):
  - Uniswap v4 Unichain subgraph id: EoCvJ5tyMLMJcTnLQwWpjAtPdn74PcrZgzfcT5bYxNBH
      https://developers.uniswap.org/docs/ecosystem/subgraphs/overview
  - GraphQL endpoint (API key required):
      https://gateway.thegraph.com/api/<API_KEY>/subgraphs/id/EoCvJ5tyMLMJcTnLQwWpjAtPdn74PcrZgzfcT5bYxNBH
  - v4 swap schema fields: id, timestamp, pool.id, amount0, amount1,
      sqrtPriceX96, tick, sender, logIndex, transaction.blockNumber
      https://developers.uniswap.org/docs/ecosystem/subgraphs/concepts/v4/queries
  - `Pool.liquidity` (no `Swap.liquidity` field exists):
      https://github.com/Uniswap/v4-subgraph/blob/main/schema.graphql
  - ETH/USDC 5bp pool id on Unichain (chain 130):
      0x3258f413c7a88cda2fa8709a589d221a80f6574f63df5a5b6774485d8acc39d9
      https://docs.chainstack.com/docs/unichain-collecting-uniswapv4-eth-usdc-trades

Usage:
  # Get a free key at https://thegraph.com/studio, then:
  GRAPH_API_KEY=<key> python3 backtest/fetch_subgraph.py 7

  # Fetch fewer days for a quick smoke test:
  GRAPH_API_KEY=<key> python3 backtest/fetch_subgraph.py 1

  # For true per-swap liquidity, use an archive RPC instead:
  UNICHAIN_RPC_URL=<archive> FETCH_BATCH=10000 python3 backtest/fetch.py 7

Output: backtest/swaps_eth_usdc_5bp.csv.gz (same format as fetch.py)
"""

from decimal import Decimal, InvalidOperation
import gzip
import json
import os
import sys
import time
import urllib.error
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "swaps_eth_usdc_5bp.csv.gz")
STATE = os.path.join(HERE, "fetch_subgraph_state.json")

# The Graph subgraph for Uniswap v4 on Unichain (chain 130).
# Subgraph id confirmed at:
#   https://developers.uniswap.org/docs/ecosystem/subgraphs/overview
SUBGRAPH_ID = "EoCvJ5tyMLMJcTnLQwWpjAtPdn74PcrZgzfcT5bYxNBH"

# API key env var. The gateway currently rejects unauthenticated requests with
# `auth error: missing authorization header`.
# https://thegraph.com/docs/en/querying/querying-the-graph/
_API_KEY = os.environ.get("GRAPH_API_KEY", "").strip()

if not _API_KEY:
    sys.exit(
        "ERROR: GRAPH_API_KEY is required.\n"
        "The Graph gateway returns 'auth error: missing authorization header' without it.\n"
        "Get a free key at https://thegraph.com/studio, then run:\n"
        "  GRAPH_API_KEY=<key> python3 backtest/fetch_subgraph.py 7\n"
        "Or use the archive-RPC path:\n"
        "  UNICHAIN_RPC_URL=<archive> FETCH_BATCH=10000 python3 backtest/fetch.py 7"
    )

SUBGRAPH_URL = (
    f"https://gateway.thegraph.com/api/{_API_KEY}"
    f"/subgraphs/id/{SUBGRAPH_ID}"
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
query Swaps($poolId: String!, $cutoffTs: BigInt!, $afterId: String!, $first: Int!) {
  swaps(
    where: { pool: $poolId, timestamp_gte: $cutoffTs, id_gt: $afterId }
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

# The Swap entity has no liquidity field. Pool.liquidity is the current in-range
# liquidity, which we use as a constant for the model.
POOL_QUERY = """
query Pool($poolId: String!) {
  pool(id: $poolId) {
    id
    liquidity
  }
}
"""


def parse_units(value: str, decimals: int) -> int:
    """Parse a subgraph BigDecimal string without float precision loss."""
    try:
        scaled = Decimal(str(value)) * (10 ** decimals)
    except InvalidOperation as exc:
        raise ValueError(f"invalid decimal amount: {value!r}") from exc
    if scaled != scaled.to_integral_value():
        raise ValueError(f"amount {value!r} has more than {decimals} decimals")
    return int(scaled)


def graphql(query: str, variables: dict, retries: int = 7) -> dict:
    """POST a GraphQL request to the subgraph, with exponential-backoff retries."""
    payload = json.dumps({"query": query, "variables": variables}).encode()
    for attempt in range(retries):
        try:
            req = urllib.request.Request(
                SUBGRAPH_URL,
                data=payload,
                headers={
                    "Content-Type": "application/json",
                    "Accept": "application/json",
                    # Cloudflare in front of gateway.thegraph.com rejects Python-urllib's default User-Agent with HTTP 403.
                    "User-Agent": "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36",
                },
            )
            with urllib.request.urlopen(req, timeout=30) as resp:
                body = json.loads(resp.read())
            if "errors" in body:
                message = str(body["errors"])
                if "auth error" in message or "missing authorization" in message:
                    raise SystemExit(
                        "ERROR: The Graph rejected the request (auth). Check GRAPH_API_KEY.\n"
                        f"  {message}"
                    )
                raise RuntimeError(f"GraphQL errors: {message}")
            return body["data"]
        except urllib.error.HTTPError as exc:
            if exc.code in (401, 403):
                detail = ""
                try:
                    detail = exc.read().decode("utf-8", errors="replace").strip()
                    if _API_KEY:
                        detail = detail.replace(_API_KEY, "<REDACTED>")
                except Exception:
                    detail = ""
                msg = f"ERROR: The Graph returned HTTP {exc.code}. Check GRAPH_API_KEY."
                if detail:
                    msg += f"\n  {detail[:300]}"
                raise SystemExit(msg) from exc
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


def is_valid_gzip(path: str) -> bool:
    """Return True iff path exists and is a complete, readable gzip stream."""
    try:
        with gzip.open(path, "rb") as fh:
            while fh.read(65536):
                pass
        return True
    except (OSError, EOFError):
        return False


def utc_now_ts() -> int:
    import calendar, time as _time
    return int(calendar.timegm(_time.gmtime()))


def main() -> None:
    days = int(sys.argv[1]) if len(sys.argv) > 1 else 7
    cutoff_ts = utc_now_ts() - days * 86_400

    # Resume from last cursor if the state file exists.
    after_id = ""
    saved_state = {}
    if os.path.exists(STATE):
        with open(STATE) as state_fh:
            saved_state = json.load(state_fh)
        saved_cutoff = saved_state.get("cutoff_ts", 0)
        # Restart if the cutoff moved more than 1 day earlier (new fetch window).
        if cutoff_ts >= saved_cutoff - 86_400:
            after_id = saved_state.get("last_id", "")
            if after_id and saved_cutoff:
                cutoff_ts = int(saved_cutoff)

    # The Swap entity has no liquidity field. Use the pool's current in-range
    # liquidity as a constant, and refuse to write a zero-liquidity tape.
    pool_data = graphql(POOL_QUERY, {"poolId": POOL_ID})
    pool = pool_data.get("pool")
    if not pool:
        raise SystemExit(f"ERROR: pool {POOL_ID} not found in subgraph")
    pool_liquidity = int(pool["liquidity"])
    if pool_liquidity <= 0:
        raise SystemExit(
            "ERROR: subgraph reports zero in-range liquidity for the pool.\n"
            "Refusing to write a zero-liquidity tape. Use fetch.py with an archive RPC "
            "for true per-swap liquidity."
        )
    print(f"pool in-range liquidity: {pool_liquidity}", flush=True)

    # A resume must use the same constant liquidity, or the tape mixes models.
    if after_id and saved_state.get("pool_liquidity") not in (None, pool_liquidity):
        print("pool liquidity changed since the last run; restarting tape", flush=True)
        after_id = ""

    # Without a complete tape on disk there is nothing to append to; restart cleanly.
    if after_id and (not os.path.exists(OUT) or not is_valid_gzip(OUT)):
        print("tape file missing or truncated; restarting from the first swap", flush=True)
        after_id = ""

    mode = "at" if (os.path.exists(OUT) and after_id) else "wt"
    fh = gzip.open(OUT, mode, encoding="utf-8")
    total = 0
    try:
        if mode == "wt":
            fh.write("block,txIndex,logIndex,sender,amount0,amount1,"
                     "sqrtPriceX96,liquidity,tick,fee,timestamp\n")

        while True:
            data = graphql(QUERY, {
                "poolId": POOL_ID,
                "cutoffTs": str(cutoff_ts),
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
                    after_id = s["id"]
                    continue

                block = int(s["transaction"]["blockNumber"])
                log_index = int(s.get("logIndex", 0))
                # The subgraph doesn't expose txIndex directly; use 0 as a placeholder.
                # logIndex is globally monotonic within a block, so compare.py's
                # (block, txIndex, logIndex) order still preserves execution order.
                tx_index = 0
                sender = s["sender"]
                # amount0/amount1 are signed decimal strings (positive = in, negative = out).
                # Parse exactly; float conversion loses wei-level precision.
                amount0 = parse_units(s["amount0"], 18)  # WETH
                amount1 = parse_units(s["amount1"], 6)   # USDC
                sqrt_price = int(s["sqrtPriceX96"])
                # No per-swap liquidity exists in the subgraph. Use the pool's current
                # in-range liquidity as a constant; compare.py scales it by POSITION_SHARE.
                liquidity = pool_liquidity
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

            with open(STATE, "w") as state_fh:
                json.dump(
                    {"last_id": after_id, "cutoff_ts": cutoff_ts, "pool_liquidity": pool_liquidity},
                    state_fh,
                )

            if len(swaps) < PAGE_SIZE:
                # Last page.
                break

            # Polite delay to avoid hammering the gateway.
            time.sleep(0.1)
    finally:
        fh.close()
    print(f"\nDone. {total} swaps written to {OUT}", flush=True)
    if total < 1000:
        print(
            "\nWARNING: fewer than 1,000 swaps — the evidence suite needs at least "
            "~5,000 swaps across 7 days to produce interpretable numbers.\n"
            "Options:\n"
            "  1. Use fetch.py with an archive RPC (Chainstack/Alchemy/QuickNode) for\n"
            "     true per-swap liquidity.\n"
            "  2. Re-run the subgraph fetch with a longer window.\n"
            "See backtest/README.md for details.",
            flush=True,
        )


if __name__ == "__main__":
    main()
