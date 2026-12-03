"use client";
import { useEffect, useState } from "react";
import Link from "next/link";
import "./site.css";

function HwmWidget() {
  const [cleared, setCleared] = useState(false);
  const [n, setN] = useState(0);
  useEffect(() => {
    const id = setInterval(() => {
      setN((v) => {
        if (v >= 11) {
          setCleared(true);
          clearInterval(id);
        }
        return v + 1;
      });
    }, 400);
    return () => clearInterval(id);
  }, []);
  const hwm = (1 + n * 0.000002).toFixed(6);
  return (
    <div className={`hwm-widget${cleared ? " is-cleared" : ""}`}>
      <div className="label">High-water mark</div>
      <div className="hwm-value num">{hwm}</div>
      <div className="hwm-row">
        <span className="label">Verdict</span>
        <span className="hwm-desc num">
          {cleared ? "new HWM — curator earns" : "waiting for epoch..."}
        </span>
      </div>
      <div className="bar" aria-hidden="true">
        <i />
      </div>
    </div>
  );
}

export default function Landing() {
  return (
    <>
      <section className="hero" data-reveal>
        <div className="hero-stamp">
          <img
            src="/logo.jpg"
            alt="HIGHWATER mark"
            width={72}
            height={72}
            style={{
              display: "block",
              border: "var(--rule)",
              marginBottom: "1rem",
            }}
          />
          <HwmWidget />
        </div>
        <div className="hero-body">
          <h1 className="display h-hero hero-title">
            <span className="rv">
              <span>Managers</span>
            </span>
            <span className="rv">
              <span style={{ "--rv-delay": "80ms" }}>don't get paid</span>
            </span>
            <span className="rv">
              <span style={{ "--rv-delay": "160ms" }}>for managing</span>
            </span>
          </h1>
          <p className="lede" style={{ "--rv-delay": "420ms" }}>
            Depositors hold vault shares. A curator sets the active tick range.
            At epoch end, the hook compares strategy NAV against a frozen HODL
            baseline — the curator only earns if they beat the unmanaged
            position and clear the high-water mark.
          </p>
          <div className="hero-foot fade" style={{ "--rv-delay": "560ms" }}>
            <span className="label">Scroll to understand</span>
          </div>
        </div>
      </section>

      <Act
        n="01"
        stamp="deposit"
        title="Depositors follow, not fund"
        body="Users mint HWTR vault shares backed by a single shared concentrated position.
        No LP position is opened directly — the hook owns it. The curator directs rebalances;
        depositors participate in the strategy without managing ranges themselves."
      />
      <Act
        n="02"
        stamp="rebalance"
        title="The curator moves the range"
        body="Only the curator (or the auto-rebalance keeper) may call rebalance. External
        liquidity modifications are gated by beforeAddLiquidity and beforeRemoveLiquidity —
        every other sender reverts. This keeps the book clean."
      />
      <Act
        n="03"
        stamp="epoch end"
        title="The pool decides the verdict"
        body="Anyone may call settleEpoch after the epoch elapses. The hook computes strategy
        NAV from position amounts, uncollected fee growth, and idle tokens — all from on-chain
        state, no oracle required for the benchmark itself. The HODL baseline is the epoch-open
        inventory re-valued at the live pool price."
        stat={{ v: "0%", k: "fee if strategy underperforms HODL" }}
      />
      <Act
        n="04"
        stamp="pay"
        title="Only alpha above the mark earns"
        body="Billable alpha is min(strategy-beat-HODL, gain-above-HWM). The curator receives
        shares, not cash — diluting existing holders by exactly the fee. The HWM is set to
        the post-dilution NAV per share, so it cannot be farmed by oscillating NAV."
        stat={{ v: "20%", k: "of billable alpha (configurable, capped 50%)" }}
      />

      <section className="band handoff" data-reveal>
        <div className="stamp label">Next</div>
        <div className="bandbody">
          <div className="handoff-grid">
            <Card
              href="/mechanism"
              k="Mechanism"
              v="How deposit, rebalance, and settle connect in code."
            />
            <Card
              href="/evidence"
              k="Evidence"
              v="Backtest numbers, the null, and what we don't claim."
            />
            <Card
              href="/explorer"
              k="Explorer"
              v="Re-price 91,474 Unichain swaps with your own range parameters."
            />
            <Card
              href="/vault"
              k="Open vault"
              v="Deposit, withdraw, or settle on the live hook."
            />
          </div>
        </div>
      </section>
    </>
  );
}

function Act({ n, stamp, title, body, stat }) {
  return (
    <section className="band act" data-reveal>
      <div className="stamp">
        <div className="label">{stamp}</div>
        <div className="act-n num">{n}</div>
      </div>
      <div className="bandbody">
        <h2 className="display h-section act-title">
          <span className="rv">
            <span>{title}</span>
          </span>
        </h2>
        <p className="act-body" style={{ "--rv-delay": "180ms" }}>
          {body}
        </p>
        {stat && (
          <div className="stat" style={{ "--rv-delay": "300ms" }}>
            <div className="stat-v display num">{stat.v}</div>
            <div className="stat-k label">{stat.k}</div>
          </div>
        )}
      </div>
    </section>
  );
}

function Card({ href, k, v }) {
  return (
    <Link href={href} className="hcard">
      <span className="label">{k}</span>
      <span className="hcard-v">{v}</span>
      <span className="hcard-arrow" aria-hidden="true">
        →
      </span>
    </Link>
  );
}
