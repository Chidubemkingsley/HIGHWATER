import Link from "next/link";
import "../site.css";

export const metadata = {
  title: "Evidence",
  description:
    "Backtest numbers from the committed Unichain swap tape, the random-range null, and what we do not claim.",
};

export default function Evidence() {
  return (
    <>
      <section
        className="band"
        style={{ borderTop: "none", paddingTop: "clamp(5rem, 12vw, 8rem)" }}
      >
        <div className="stamp label">Evidence</div>
        <div className="bandbody">
          <h1 className="display h-section">
            The numbers, the null, and the retracted claims
          </h1>
          <p className="lede" style={{ marginTop: "1.5rem" }}>
            All figures come from{" "}
            <code style={{ fontFamily: "var(--mono)", fontSize: "0.9em" }}>
              backtest/compare.py
            </code>{" "}
            run against the committed Unichain swap tape. No claim is made that
            is not reproducible offline.
          </p>
        </div>
      </section>

      <section className="band">
        <div className="stamp label">Current tape</div>
        <div className="bandbody">
          <h2 className="display h-sub" style={{ marginBottom: "1rem" }}>
            7-day Unichain tape — beats random null, trails static full-range
          </h2>
          <p style={{ color: "var(--muted)", maxWidth: "60ch" }}>
            The committed tape holds 91,474 real Unichain mainnet ETH/USDC 5bp
            swaps across 7.09 continuous days (2026-11-26 to 2026-12-03, 334
            epochs of 30 minutes), fetched via the Uniswap v4 subgraph with
            constant{" "}
            <code style={{ fontFamily: "var(--mono)", fontSize: "0.9em" }}>
              Pool.liquidity
            </code>
            . On the default epoch-open-centered range (±5 spacings), HIGHWATER
            accrues 1.04 WAD curator fee on 238.84 WAD gross positive alpha
            (0.4% effective capture). That defeats the 30-draw random-range null
            (0.33 WAD mean, z = +3.65, wins 30/30), but still slightly trails a
            static full-range LP under the same HWM rule (1.11 WAD) — showing
            that naive fixed-width centering alone is not enough to outperform
            full-range liquidity.
          </p>
          <div
            style={{
              display: "grid",
              gridTemplateColumns: "repeat(auto-fit, minmax(10rem, 1fr))",
              gap: "1px",
              background: "var(--hairline)",
              border: "var(--rule)",
              marginTop: "2rem",
            }}
          >
            {[
              ["Swaps", "91,474"],
              ["Window", "7.09 days (334 epochs)"],
              ["Curator fee", "1.04 WAD"],
              ["Gross alpha", "238.84 WAD"],
              ["Capture (rho)", "0.4%"],
              ["Null z", "+3.65 (30/30)"],
              ["vs Full-range", "1.04 vs 1.11 WAD"],
            ].map(([k, v]) => (
              <div
                key={k}
                style={{ background: "var(--ground)", padding: "1.25rem" }}
              >
                <div className="label" style={{ marginBottom: "0.4rem" }}>
                  {k}
                </div>
                <div
                  className="num"
                  style={{ fontSize: "1.1rem", color: "var(--ink)" }}
                >
                  {v}
                </div>
              </div>
            ))}
          </div>

          <div
            style={{
              display: "grid",
              gridTemplateColumns: "repeat(auto-fit, minmax(14rem, 1fr))",
              gap: "1px",
              background: "var(--hairline)",
              border: "var(--rule)",
              marginTop: "1rem",
            }}
          >
            {[
              ["HIGHWATER (hw = 5)", "1.04 WAD"],
              ["Static full-range LP", "1.11 WAD"],
              ["Random-range null mean", "0.33 WAD"],
              ["Flat 5bp on all volume", "9,107.35 WAD"],
              ["Halfwidth 2 spacings", "0.82 WAD"],
              ["Halfwidth 10 spacings", "1.11 WAD"],
            ].map(([k, v]) => (
              <div
                key={k}
                style={{ background: "var(--ground)", padding: "1rem 1.25rem" }}
              >
                <div className="label" style={{ marginBottom: "0.3rem" }}>
                  {k}
                </div>
                <div
                  className="num"
                  style={{ fontSize: "1rem", color: "var(--ink)" }}
                >
                  {v}
                </div>
              </div>
            ))}
          </div>

          <p style={{ color: "var(--muted)", marginTop: "1.25rem", maxWidth: "60ch" }}>
            Subgraph caveat: the v4 subgraph{" "}
            <code style={{ fontFamily: "var(--mono)", fontSize: "0.9em" }}>
              Swap
            </code>{" "}
            entity omits per-swap liquidity, so the tape uses the pool&apos;s
            in-range snapshot (
            <code style={{ fontFamily: "var(--mono)", fontSize: "0.9em" }}>
              107698588964217116
            </code>
            ) scaled by 5%. You can also{" "}
            <Link className="u" href="/explorer">
              re-price all 91,474 swaps in the interactive explorer
            </Link>
            .
          </p>
        </div>
      </section>

      <section className="band">
        <div className="stamp label">Methodology</div>
        <div className="bandbody">
          <h2 className="display h-sub" style={{ marginBottom: "1rem" }}>
            What the model measures
          </h2>
          <p style={{ color: "var(--muted)", maxWidth: "60ch" }}>
            The model re-prices identical realized swaps under four strategies:
            HIGHWATER (curated range, 20% fee on billable alpha above HWM),
            frozen HODL of epoch-start inventory, static full-range LP, and flat
            5bp fee on all volume. The curated position holds 5% of observed
            pool liquidity. The null reruns with 30 random tick ranges; we claim
            skill only if the z-score exceeds 2. All numbers match the on-chain
            contract integer arithmetic exactly.
          </p>
        </div>
      </section>

      <section className="band">
        <div className="stamp label">Reproduce</div>
        <div className="bandbody">
          <h2 className="display h-sub" style={{ marginBottom: "1rem" }}>
            Run it yourself
          </h2>
          <pre
            style={{
              background: "var(--ground-lift)",
              padding: "1.25rem",
              overflowX: "auto",
              fontSize: "0.85rem",
              color: "var(--ink)",
              border: "var(--rule)",
              margin: "0 0 1rem",
            }}
          >
            {`# No RPC needed — tape is committed
python3 backtest/compare.py

# Fetch a 7-day tape (requires a paid archive RPC or Graph API key)
GRAPH_API_KEY=<key> python3 backtest/fetch_subgraph.py 7
python3 backtest/compare.py`}
          </pre>
          <p style={{ color: "var(--muted)" }}>
            See{" "}
            <a
              className="u"
              href="https://github.com/Chidubemkingsley/HIGHWATER/blob/master/backtest/README.md"
            >
              backtest/README.md
            </a>{" "}
            for all five provider paths (Chainstack, Alchemy, QuickNode, Infura,
            The Graph).
          </p>
        </div>
      </section>
    </>
  );
}
