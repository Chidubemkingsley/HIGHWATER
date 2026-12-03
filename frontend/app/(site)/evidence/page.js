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
            Smoke tape — not evidence of skill
          </h2>
          <p style={{ color: "var(--muted)", maxWidth: "60ch" }}>
            The committed tape is 1,844 real Unichain ETH/USDC swaps from two
            ~1-hour windows 96 hours apart. This is too small to draw
            conclusions: the curator fee is 0.00 WAD and the random-range null
            z-score is -1.12 — the strategy does not beat chance on this tape.
            We publish it anyway because the model and the null methodology are
            correct; a 7-day archive tape is the next step.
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
              ["Swaps", "1,844"],
              ["Window", "~1 hr (smoke)"],
              ["Curator fee", "0.00 WAD"],
              ["Null z", "-1.12"],
              ["Verdict", "no claim"],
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
