# HIGHWATER — path to a UHI11 prize

## Current state (v7)

Done:

- Mechanism hardening: tracked idle, rolling benchmark adjustment, oracle-composition fix,
  non-destructive fail-closed settlement, dual fee gate, post-dilution HWM.
- 91 Foundry tests passing + 1 fork test skipped without RPC.
- Smoke evidence harness with a real ~83-minute Unichain tape, reproducible defaults,
  published random-range null, and CI reproducibility check.
- Canonical Unichain Sepolia fork test and bytecode verifier.
- CI on push/PR with build sizes, tests, and evidence diff.

Still missing:

- Live Sepolia deployment + receipts + byte-level verification run.
- Real two-source oracle adapter (push feed + v3 TWAP).
- Keeper deployment script + off-chain bot.
- Frontend/explorer/brand/deck.
- 2–3 adversarial audit rounds with repros committed before fixes.
- 7-day archive tape (current tape is a smoke test, not evidence of skill).

## Why this is the right track

UHI11's published examples match HIGHWATER almost one-to-one: vault-managed hook,
curated LP network, auto-rebalance, performance fee, migration, backtesting.
The UHI10 theme-prize pattern (Hindsight) was won by verifiable evidence, not by
perfect code: live address, byte-for-byte proof, real tape with published nulls
and retracted claims, browser explorer, repro-before-fix audit rounds, and honest
cost disclosure.

## Order of operations

1. Deploy to Unichain Sepolia; publish address, pool id, tx hashes; run `verify_deployment.py`.
2. Wire the real oracle and keeper; publish receipts.
3. Replace the smoke tape with a 7-day archive tape; keep nulls and negative results.
4. Run adversarial rounds; preserve repros before fixes.
5. Build a minimal frontend/explorer and deck from the HWM/benchmark instruments.

Do not claim skill or production readiness before items 1–4.

Still open before calling it competitive
Live Sepolia deployment + receipts + bytecode-verification run, real two-source oracle adapter, a 7-day archive tape, 2–3 adversarial audit rounds with repros, and a minimal frontend/explorer/deck.
