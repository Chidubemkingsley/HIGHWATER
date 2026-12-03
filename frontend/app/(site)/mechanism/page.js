import "../site.css";

export const metadata = {
  title: "Mechanism",
  description:
    "How deposit, rebalance, epoch settle, and the HWM fee gate connect in code.",
};

const STEPS = [
  {
    n: "01",
    stamp: "deposit",
    t: "One shared position, one hook",
    b: `The hook owns a single concentrated position identified by POSITION_SALT. When a user
    deposits, the hook calls modifyLiquidity on their behalf inside an unlock callback —
    external modifyLiquidity is gated to revert unless sender == address(this). Users receive
    HWTR ERC-20 shares priced at depositNav / navBefore. The first depositor burns 1,000 dead
    shares to 0xdead, eliminating the ERC-4626 inflation attack.`,
    keys: [
      ["Gate", "beforeAddLiquidity reverts for external senders"],
      ["Anti-inflation", "DEAD_SHARES = 1000 to 0xdead"],
    ],
  },
  {
    n: "02",
    stamp: "rebalance",
    t: "The curator moves the active range",
    b: `rebalance() is guarded by onlyCurator. It exits the current range (realising fees into
    hook idle), then re-enters at the new ticks using all available tokens. The HighwaterKeeper
    contract mirrors this — it fires keeperRebalance() only when the current pool tick is
    outside [tickLower, tickUpper], and the new range must contain the current tick. The
    benchmark snapshot refreshes after migrateStrategy so a forced range change cannot create
    billable alpha.`,
    keys: [
      ["Keeper guard", "tick must leave active range before keeper fires"],
      ["S2 fix", "benchmark refreshes on migrate-with-rebalance"],
    ],
  },
  {
    n: "03",
    stamp: "epoch end",
    t: "Settlement: strategy vs frozen HODL",
    b: `After epochDuration, anyone calls settleEpoch. The hook pokes the position
    (liquidityDelta=0) to realise fee growth into idle, then reads strategyNav — position
    amounts + fee growth + idle — using the hook's internal jump-clamped TWAP as the
    settlement price. The benchmark is the epoch-open inventory re-valued at the same price.
    No external price feed is needed to compute the HODL comparison; the oracle gate only
    blocks a manipulated price from being used at settle.`,
    keys: [
      ["Oracle", "internal 128-slot jump-clamped TWAP; fail-closed if stale"],
      ["Benchmark", "rolling snapshot on every deposit and withdrawal"],
    ],
  },
  {
    n: "04",
    stamp: "fee",
    t: "Billable alpha and the HWM gate",
    b: `alpha = strategyNav - benchmarkNav. Billable = min(alpha, strategyNav - HWM×shares).
    Fee = billable × performanceFeeBps / 10000. If feeWad floors to 0, the HWM does not move —
    this prevents the Tokemak-class bug where a dust fee ratchets out future yield. The curator
    receives shares minted at the post-dilution NAV per share, which becomes the new HWM. No
    fee if strategy underperforms HODL; no fee if NAV/share has not set a new high.`,
    keys: [
      ["Cap", "max 50% of billable alpha; constructor-immutable"],
      ["HWM", "post-dilution NAV/share; never decreases"],
    ],
  },
];

export default function Mechanism() {
  return (
    <>
      {/* Page header — no reveal so it shows immediately */}
      <section
        className="band"
        style={{ borderTop: "none", paddingTop: "clamp(5rem, 12vw, 8rem)" }}
      >
        <div className="stamp label">Mechanism</div>
        <div className="bandbody">
          <h1 className="display h-section">
            How a vault epoch becomes a verdict
          </h1>
          <p className="lede" style={{ marginTop: "1.5rem" }}>
            Four steps, in the order they happen on-chain.
          </p>
        </div>
      </section>

      {STEPS.map((s) => (
        <section className="band mech-step" key={s.n}>
          <div className="stamp">
            <div className="label">{s.stamp}</div>
            <div className="act-n num">{s.n}</div>
          </div>
          <div className="bandbody">
            <h2 className="display h-sub" style={{ marginBottom: "1.25rem" }}>
              {s.t}
            </h2>
            <p
              style={{
                color: "var(--muted)",
                maxWidth: "52ch",
                margin: "0 0 1.75rem",
              }}
            >
              {s.b}
            </p>
            <dl className="mech-keys">
              {s.keys.map(([k, v]) => (
                <div key={k} className="mech-key">
                  <dt className="label">{k}</dt>
                  <dd>{v}</dd>
                </div>
              ))}
            </dl>
          </div>
        </section>
      ))}

      <section className="band">
        <div className="stamp label">Source</div>
        <div className="bandbody">
          <h2 className="display h-sub" style={{ marginBottom: "1rem" }}>
            Read the code
          </h2>
          <p style={{ color: "var(--muted)" }}>
            Every claim above maps directly to a function in{" "}
            <a
              className="u"
              href="https://github.com/Chidubemkingsley/HIGHWATER/blob/master/src/HighwaterHook.sol"
            >
              src/HighwaterHook.sol
            </a>{" "}
            and a test in{" "}
            <a
              className="u"
              href="https://github.com/Chidubemkingsley/HIGHWATER/tree/master/test"
            >
              test/
            </a>
            . 117 tests pass; invariants cover HWM monotonicity, fee bounded by
            alpha, dead shares locked, and live shares implying positive NAV.
          </p>
        </div>
      </section>

      <style>{`
        .mech-step .bandbody { padding-block: clamp(2rem, 5vw, 4rem); }
        .mech-keys {
          display: flex;
          flex-wrap: wrap;
          gap: 1.5rem 3rem;
          margin: 0;
          padding: 0;
        }
        .mech-key {
          display: flex;
          flex-direction: column;
          gap: 0.3rem;
          list-style: none;
        }
        .mech-key dd {
          margin: 0;
          color: var(--muted);
          font-size: 0.9rem;
          max-width: 28ch;
        }
      `}</style>
    </>
  );
}
