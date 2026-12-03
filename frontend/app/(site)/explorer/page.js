"use client";

import { useEffect, useMemo, useState } from "react";
import Link from "next/link";
import "../site.css";

const STRIDE = 9;
const Q96 = 2 ** 96;
const WAD = 1e18;

const DEFAULTS = {
  epoch: 1800,
  hw: 5,
  share: 0.05,
  feeBps: 2000,
};

const PRESETS = [
  { label: "Default (30m · ±5)", epoch: 1800, hw: 5, share: 0.05, feeBps: 2000 },
  { label: "Tight (±2 spacings)", epoch: 1800, hw: 2, share: 0.05, feeBps: 2000 },
  { label: "Wide (±10 spacings)", epoch: 1800, hw: 10, share: 0.05, feeBps: 2000 },
  { label: "2h epoch (±5)", epoch: 7200, hw: 5, share: 0.05, feeBps: 2000 },
];

function sqrtAtTick(tick) {
  return Math.exp((tick * Math.log(1.0001)) / 2) * Q96;
}

function priceFromSqrt(sqrtP) {
  return (sqrtP / Q96) ** 2;
}

function amountsForLiquidity(sqrtP, sqrtA, sqrtB, liq) {
  const [sa, sb] = sqrtA < sqrtB ? [sqrtA, sqrtB] : [sqrtB, sqrtA];
  if (sqrtP <= sa) {
    return [(liq * Q96 * (sb - sa)) / sb / sa, 0];
  }
  if (sqrtP < sb) {
    return [(liq * Q96 * (sb - sqrtP)) / sb / sqrtP, (liq * (sqrtP - sa)) / Q96];
  }
  return [0, (liq * (sb - sa)) / Q96];
}

function navWad(a0, a1, sqrtP) {
  return (a0 * priceFromSqrt(sqrtP) + a1) * 1e12;
}

function runTape(data, meta, params) {
  const { epoch, hw, share, feeBps } = params;
  const fullLo = sqrtAtTick(-887272);
  const fullHi = sqrtAtTick(887272);

  let i = 0;
  let hwm = 0;
  let hwmFull = 0;
  let totalFee = 0;
  let totalAlpha = 0;
  let fullFee = 0;
  let flatFee = 0;
  let epochs = 0;
  let payingEpochs = 0;
  const series = [];
  const sampleRows = [];

  while (i < meta.n) {
    const first = i;
    const startTs = data[i * STRIDE + 5];
    let j = i;
    while (j < meta.n && data[j * STRIDE + 5] < startTs + epoch) {
      j++;
    }

    if (j - first >= 2) {
      let poolLiq = 0;
      for (let k = first; k < j; k++) {
        const l = data[k * STRIDE + 3];
        if (l > 0) {
          poolLiq = l;
          break;
        }
      }

      const liq = poolLiq * share;
      if (liq > 0) {
        const startTick = data[first * STRIDE + 2];
        const sp0 = data[first * STRIDE + 8] * Q96;
        const sp1 = data[(j - 1) * STRIDE + 8] * Q96;
        const center = Math.round(startTick / meta.spacing);
        const lo = (center - hw) * meta.spacing;
        const hi = (center + hw) * meta.spacing;
        const sl = sqrtAtTick(lo);
        const sh = sqrtAtTick(hi);

        const [b0, b1] = amountsForLiquidity(sp0, sl, sh, liq);
        const [fb0, fb1] = amountsForLiquidity(sp0, fullLo, fullHi, liq);

        let idle = 0;
        let idleFull = 0;
        for (let k = first; k < j; k++) {
          const o = k * STRIDE;
          const tick = data[o + 2];
          const feeRate = data[o + 1];
          const liqR = data[o + 3];
          const isToken0 = data[o + 4] > 0.5;
          const inp = isToken0 ? Math.abs(data[o + 6]) : Math.abs(data[o + 7]);
          const spR = data[o + 8] * Q96;
          const pScale = isToken0 ? priceFromSqrt(spR) : 1;
          flatFee += inp * 0.0005 * pScale * 1e12;
          if (liqR > 0) {
            const shareFactor = Math.min(1, liq / liqR);
            const feeWad = inp * feeRate * pScale * shareFactor * 1e12;
            idleFull += feeWad;
            if (tick >= lo && tick <= hi) {
              idle += feeWad;
            }
          }
        }

        const [a0, a1] = amountsForLiquidity(sp1, sl, sh, liq);
        const strat = navWad(a0, a1, sp1) + idle;
        const bench = navWad(b0, b1, sp1);
        const alpha = Math.max(0, strat - bench);
        if (hwm <= 0) hwm = strat;
        let fee = 0;
        if (alpha > 0 && strat > hwm) {
          const billable = Math.min(alpha, strat - hwm);
          fee = (billable * feeBps) / 10000;
          if (strat - fee > hwm) hwm = strat - fee;
        }

        const [fa0, fa1] = amountsForLiquidity(sp1, fullLo, fullHi, liq);
        const fStrat = navWad(fa0, fa1, sp1) + idleFull;
        const fBench = navWad(fb0, fb1, sp1);
        const fAlpha = Math.max(0, fStrat - fBench);
        if (hwmFull <= 0) hwmFull = fStrat;
        let fFee = 0;
        if (fAlpha > 0 && fStrat > hwmFull) {
          const fBillable = Math.min(fAlpha, fStrat - hwmFull);
          fFee = (fBillable * feeBps) / 10000;
          if (fStrat - fFee > hwmFull) hwmFull = fStrat - fFee;
        }

        totalFee += fee;
        totalAlpha += alpha;
        fullFee += fFee;
        epochs++;
        if (fee > 0) payingEpochs++;

        series.push({
          epoch: epochs,
          cumAlpha: totalAlpha / WAD,
          cumFee: totalFee / WAD,
          fee: fee / WAD,
        });

        sampleRows.push({
          epoch: epochs,
          swaps: j - first,
          range: `${lo}..${hi}`,
          alphaWad: alpha / WAD,
          feeWad: fee / WAD,
        });
      }
    }
    i = j;
  }

  sampleRows.sort((a, b) => b.feeWad - a.feeWad || b.alphaWad - a.alphaWad);

  return {
    epochs,
    payingEpochs,
    totalAlphaWad: totalAlpha / WAD,
    totalFeeWad: totalFee / WAD,
    rhoPct: totalAlpha > 0 ? (totalFee / totalAlpha) * 100 : 0,
    fullFeeWad: fullFee / WAD,
    flatFeeWad: flatFee / WAD,
    series,
    topEpochs: sampleRows.slice(0, 8),
  };
}

function CumulativeChart({ series }) {
  if (!series.length) return null;
  const width = 680;
  const height = 200;
  const pad = { top: 14, right: 14, bottom: 26, left: 48 };
  const plotW = width - pad.left - pad.right;
  const plotH = height - pad.top - pad.bottom;

  const maxAlpha = Math.max(1e-6, ...series.map((d) => d.cumAlpha));
  const maxFee = Math.max(1e-6, ...series.map((d) => d.cumFee));

  const x = (idx) =>
    pad.left + (series.length <= 1 ? 0 : (idx / (series.length - 1)) * plotW);
  const yAlpha = (v) => pad.top + plotH - (v / maxAlpha) * plotH;
  const yFee = (v) => pad.top + plotH - (v / maxFee) * plotH;

  const alphaPath = series
    .map((d, idx) => `${idx === 0 ? "M" : "L"}${x(idx).toFixed(1)},${yAlpha(d.cumAlpha).toFixed(1)}`)
    .join(" ");
  const feePath = series
    .map((d, idx) => `${idx === 0 ? "M" : "L"}${x(idx).toFixed(1)},${yFee(d.cumFee).toFixed(1)}`)
    .join(" ");

  return (
    <div style={{ marginTop: "1.5rem", border: "var(--rule)", background: "var(--ground-lift)", padding: "1rem" }}>
      <div style={{ display: "flex", flexWrap: "wrap", justifyContent: "space-between", gap: "0.75rem", marginBottom: "0.75rem" }}>
        <span className="label">Cumulative alpha vs. HWM-gated fee across epochs</span>
        <div className="mono" style={{ display: "flex", gap: "1.25rem", fontSize: "0.72rem" }}>
          <span style={{ color: "var(--muted)" }}>— Alpha (left max {maxAlpha.toFixed(1)} WAD)</span>
          <span style={{ color: "var(--signal)" }}>— Curator fee (right max {maxFee.toFixed(2)} WAD)</span>
        </div>
      </div>
      <svg viewBox={`0 0 ${width} ${height}`} style={{ width: "100%", height: "auto", display: "block" }} role="img" aria-label="Cumulative gross alpha and HWM-gated curator fee across epochs">
        <line x1={pad.left} y1={pad.top + plotH} x2={pad.left + plotW} y2={pad.top + plotH} stroke="#22262a" strokeWidth="1" />
        <line x1={pad.left} y1={pad.top} x2={pad.left} y2={pad.top + plotH} stroke="#22262a" strokeWidth="1" />
        <path d={alphaPath} fill="none" stroke="#82888b" strokeWidth="1.5" />
        <path d={feePath} fill="none" stroke="#00e5c3" strokeWidth="2" />
        <text x={pad.left} y={height - 6} fill="#82888b" fontSize="10" fontFamily="monospace">
          Epoch 1
        </text>
        <text x={pad.left + plotW} y={height - 6} fill="#82888b" fontSize="10" fontFamily="monospace" textAnchor="end">
          Epoch {series.length}
        </text>
      </svg>
    </div>
  );
}

export default function Explorer() {
  const [params, setParams] = useState(DEFAULTS);
  const [tape, setTape] = useState(null);
  const [error, setError] = useState("");

  useEffect(() => {
    let cancelled = false;
    const base = process.env.NEXT_PUBLIC_BASE_PATH ?? "";
    async function load() {
      const [metaRes, binRes] = await Promise.all([
        fetch(`${base}/explorer-meta.json`),
        fetch(`${base}/explorer-data.bin`),
      ]);
      if (!metaRes.ok || !binRes.ok) {
        throw new Error("Failed to load committed swap tape");
      }
      const meta = await metaRes.json();
      const buf = await binRes.arrayBuffer();
      if (!cancelled) {
        setTape({ meta, data: new Float32Array(buf) });
      }
    }
    load().catch((err) => {
      if (!cancelled) setError(err?.message || "Failed to load tape");
    });
    return () => {
      cancelled = true;
    };
  }, []);

  const result = useMemo(() => {
    if (!tape) return null;
    return runTape(tape.data, tape.meta, params);
  }, [tape, params]);

  return (
    <>
      <section
        className="band"
        style={{ borderTop: "none", paddingTop: "clamp(5rem, 12vw, 8rem)" }}
      >
        <div className="stamp label">Explorer</div>
        <div className="bandbody">
          <h1 className="display h-section">
            Re-price 91,474 Unichain swaps in your browser
          </h1>
          <p className="lede" style={{ marginTop: "1.5rem" }}>
            Stress-test HIGHWATER&apos;s dual benchmark + high-water mark gate
            against the committed 7-day ETH/USDC 5bp tape. Move the curator
            parameters below to see when fees accrue — and when the gate holds
            fees at zero.
          </p>
        </div>
      </section>

      <section className="band">
        <div className="stamp label">Parameters</div>
        <div className="bandbody">
          <div style={{ display: "flex", flexWrap: "wrap", gap: "0.5rem", marginBottom: "1.75rem" }}>
            {PRESETS.map((p) => (
              <button
                key={p.label}
                type="button"
                className="exp-btn"
                onClick={() =>
                  setParams({
                    epoch: p.epoch,
                    hw: p.hw,
                    share: p.share,
                    feeBps: p.feeBps,
                  })
                }
              >
                {p.label}
              </button>
            ))}
            <button
              type="button"
              className="exp-btn"
              onClick={() => setParams(DEFAULTS)}
            >
              Reset
            </button>
          </div>

          <div className="exp-controls">
            <label className="exp-field">
              <div className="exp-field-top">
                <span className="label">Epoch length</span>
                <span className="num">{params.epoch}s ({(params.epoch / 3600).toFixed(2)}h)</span>
              </div>
              <input
                type="range"
                min={300}
                max={14400}
                step={300}
                value={params.epoch}
                onChange={(e) => setParams((s) => ({ ...s, epoch: Number(e.target.value) }))}
              />
            </label>

            <label className="exp-field">
              <div className="exp-field-top">
                <span className="label">Curated half-width</span>
                <span className="num">±{params.hw} spacings (±{params.hw * (tape?.meta?.spacing ?? 60)} ticks)</span>
              </div>
              <input
                type="range"
                min={1}
                max={30}
                step={1}
                value={params.hw}
                onChange={(e) => setParams((s) => ({ ...s, hw: Number(e.target.value) }))}
              />
            </label>

            <label className="exp-field">
              <div className="exp-field-top">
                <span className="label">Pool liquidity share</span>
                <span className="num">{(params.share * 100).toFixed(0)}%</span>
              </div>
              <input
                type="range"
                min={0.01}
                max={0.5}
                step={0.01}
                value={params.share}
                onChange={(e) => setParams((s) => ({ ...s, share: Number(e.target.value) }))}
              />
            </label>

            <label className="exp-field">
              <div className="exp-field-top">
                <span className="label">Performance fee</span>
                <span className="num">{params.feeBps} bps ({(params.feeBps / 100).toFixed(1)}%)</span>
              </div>
              <input
                type="range"
                min={100}
                max={5000}
                step={100}
                value={params.feeBps}
                onChange={(e) => setParams((s) => ({ ...s, feeBps: Number(e.target.value) }))}
              />
            </label>
          </div>
        </div>
      </section>

      <section className="band">
        <div className="stamp label">Verdict</div>
        <div className="bandbody">
          {error ? (
            <p className="alt num">{error}</p>
          ) : !result ? (
            <p className="dim num">Loading 91,474 swaps…</p>
          ) : (
            <>
              <div
                style={{
                  display: "grid",
                  gridTemplateColumns: "repeat(auto-fit, minmax(11rem, 1fr))",
                  gap: "1px",
                  background: "var(--hairline)",
                  border: "var(--rule)",
                }}
              >
                {[
                  ["HIGHWATER curator fee", `${result.totalFeeWad.toFixed(2)} WAD`, true],
                  ["Gross positive alpha", `${result.totalAlphaWad.toFixed(2)} WAD`, false],
                  ["Capture (rho)", `${result.rhoPct.toFixed(1)}%`, false],
                  ["Fee-paying epochs", `${result.payingEpochs} / ${result.epochs}`, false],
                  ["Static full-range LP", `${result.fullFeeWad.toFixed(2)} WAD`, false],
                  ["Flat 5bp on all volume", `${result.flatFeeWad.toFixed(2)} WAD`, false],
                ].map(([k, v, highlight]) => (
                  <div
                    key={k}
                    style={{ background: "var(--ground)", padding: "1.15rem 1.25rem" }}
                  >
                    <div className="label" style={{ marginBottom: "0.35rem" }}>
                      {k}
                    </div>
                    <div
                      className="num"
                      style={{
                        fontSize: "1.15rem",
                        color: highlight ? "var(--signal)" : "var(--ink)",
                      }}
                    >
                      {v}
                    </div>
                  </div>
                ))}
              </div>

              <CumulativeChart series={result.series} />

              <div style={{ marginTop: "2rem" }}>
                <div className="label" style={{ marginBottom: "0.75rem" }}>
                  Top fee-paying / alpha epochs under current sliders
                </div>
                <div style={{ overflowX: "auto", border: "var(--rule)" }}>
                  <table className="exp-table num">
                    <thead>
                      <tr>
                        <th>Epoch</th>
                        <th>Swaps</th>
                        <th>Tick range</th>
                        <th>Alpha (WAD)</th>
                        <th>Curator fee (WAD)</th>
                      </tr>
                    </thead>
                    <tbody>
                      {result.topEpochs.map((r) => (
                        <tr key={r.epoch}>
                          <td>#{r.epoch}</td>
                          <td>{r.swaps}</td>
                          <td>{r.range}</td>
                          <td>{r.alphaWad.toFixed(3)}</td>
                          <td style={{ color: r.feeWad > 0 ? "var(--signal)" : "var(--muted)" }}>
                            {r.feeWad.toFixed(3)}
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              </div>

              <p style={{ color: "var(--muted)", marginTop: "1.25rem", maxWidth: "62ch" }}>
                Browser calculation uses the float32 tape exported from{" "}
                <code style={{ fontFamily: "var(--mono)", fontSize: "0.9em" }}>
                  backtest/export_explorer.py
                </code>{" "}
                ({tape.meta.n.toLocaleString()} swaps · {tape.meta.pool}). Python{" "}
                <code style={{ fontFamily: "var(--mono)", fontSize: "0.9em" }}>
                  backtest/compare.py
                </code>{" "}
                remains the number of record. See{" "}
                <Link className="u" href="/evidence">
                  /evidence
                </Link>{" "}
                for the random-range null (<span className="num">z = +3.65</span>, beats 30/30 random draws; still slightly below static full-range LP at <span className="num">1.11 WAD</span>) or{" "}
                <a className="u" href="/explorer.html">
                  standalone raw HTML explorer
                </a>
                .
              </p>
            </>
          )}
        </div>
      </section>

      <style>{`
        .exp-controls {
          display: grid;
          grid-template-columns: repeat(auto-fit, minmax(15rem, 1fr));
          gap: 1.5rem 2rem;
        }
        .exp-field {
          display: flex;
          flex-direction: column;
          gap: 0.65rem;
          padding: 1rem 1.25rem;
          border: var(--rule);
          background: var(--ground-lift);
        }
        .exp-field-top {
          display: flex;
          justify-content: space-between;
          align-items: baseline;
          gap: 0.75rem;
          font-size: 0.85rem;
        }
        .exp-field input[type="range"] {
          width: 100%;
          accent-color: var(--signal);
          cursor: pointer;
        }
        .exp-btn {
          background: var(--ground-lift);
          color: var(--ink);
          border: var(--rule);
          padding: 0.45rem 0.85rem;
          font-family: var(--mono);
          font-size: 0.75rem;
          letter-spacing: 0.05em;
          text-transform: uppercase;
          cursor: pointer;
          transition: border-color 0.2s var(--ease-out), color 0.2s var(--ease-out);
        }
        .exp-btn:hover {
          border-color: var(--signal);
          color: var(--signal);
        }
        .exp-table {
          width: 100%;
          border-collapse: collapse;
          font-size: 0.85rem;
        }
        .exp-table th,
        .exp-table td {
          padding: 0.65rem 0.9rem;
          border-bottom: 1px solid var(--hairline);
          text-align: right;
        }
        .exp-table th:first-child,
        .exp-table td:first-child,
        .exp-table th:nth-child(3),
        .exp-table td:nth-child(3) {
          text-align: left;
        }
        .exp-table th {
          color: var(--muted);
          font-weight: 500;
          text-transform: uppercase;
          font-size: 0.72rem;
          letter-spacing: 0.08em;
          background: var(--ground-lift);
        }
      `}</style>
    </>
  );
}
