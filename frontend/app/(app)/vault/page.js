"use client";
import { useEffect, useState, useCallback } from "react";
import {
  createPublicClient,
  createWalletClient,
  custom,
  http,
  parseUnits,
  formatUnits,
} from "viem";
import {
  CHAIN_ID,
  CHAIN_NAME,
  RPC_URL,
  HOOK,
  TOKEN0,
  TOKEN1,
  KEEPER,
  hookAbi,
  keeperAbi,
  erc20Abi,
  fmtWad,
  fmtHWM,
  fmtAge,
  timeUntilSettle,
  WAD,
} from "../../../lib/config";

export const dynamic = "force-static";

// ── chain definition for viem ────────────────────────────────────────────────
const unichainSepolia = {
  id: CHAIN_ID,
  name: CHAIN_NAME,
  nativeCurrency: { name: "Ether", symbol: "ETH", decimals: 18 },
  rpcUrls: { default: { http: [RPC_URL] } },
  blockExplorers: {
    default: { name: "Uniscan", url: "https://sepolia.uniscan.xyz" },
  },
};

function usePublicClient() {
  return createPublicClient({
    chain: unichainSepolia,
    transport: http(RPC_URL),
  });
}

// ── small hook: read multiple contract views ─────────────────────────────────
function useVaultState() {
  const [state, setState] = useState(null);
  const [loading, setLoading] = useState(true);

  const refresh = useCallback(async () => {
    if (!HOOK) return;
    const client = createPublicClient({
      chain: unichainSepolia,
      transport: http(RPC_URL),
    });
    try {
      const [
        epochId,
        epochStart,
        epochDur,
        hwm,
        stratNav,
        benchNav,
        totalSupply,
        tickLower,
        tickUpper,
        owner,
        curator,
        hookKeeper,
        priceOracle,
        priceDeviationBps,
        performanceFeeBps,
        oracleWindowSeconds,
        preview,
        shouldRebalance,
        keeperHalfWidth,
        keeperNextRange,
      ] = await Promise.all([
        client.readContract({
          address: HOOK,
          abi: hookAbi,
          functionName: "epochId",
        }),
        client.readContract({
          address: HOOK,
          abi: hookAbi,
          functionName: "epochStartTimestamp",
        }),
        client.readContract({
          address: HOOK,
          abi: hookAbi,
          functionName: "epochDuration",
        }),
        client.readContract({
          address: HOOK,
          abi: hookAbi,
          functionName: "highWaterMark",
        }),
        client.readContract({
          address: HOOK,
          abi: hookAbi,
          functionName: "strategyNav",
        }),
        client.readContract({
          address: HOOK,
          abi: hookAbi,
          functionName: "benchmarkNav",
        }),
        client.readContract({
          address: HOOK,
          abi: hookAbi,
          functionName: "totalSupply",
        }),
        client.readContract({
          address: HOOK,
          abi: hookAbi,
          functionName: "tickLower",
        }),
        client.readContract({
          address: HOOK,
          abi: hookAbi,
          functionName: "tickUpper",
        }),
        client
          .readContract({
            address: HOOK,
            abi: hookAbi,
            functionName: "owner",
          })
          .catch(() => null),
        client.readContract({
          address: HOOK,
          abi: hookAbi,
          functionName: "curator",
        }),
        client
          .readContract({
            address: HOOK,
            abi: hookAbi,
            functionName: "keeper",
          })
          .catch(() => null),
        client
          .readContract({
            address: HOOK,
            abi: hookAbi,
            functionName: "priceOracle",
          })
          .catch(() => null),
        client
          .readContract({
            address: HOOK,
            abi: hookAbi,
            functionName: "priceDeviationBps",
          })
          .catch(() => null),
        client
          .readContract({
            address: HOOK,
            abi: hookAbi,
            functionName: "performanceFeeBps",
          })
          .catch(() => null),
        client
          .readContract({
            address: HOOK,
            abi: hookAbi,
            functionName: "oracleWindowSeconds",
          })
          .catch(() => null),
        client
          .readContract({
            address: HOOK,
            abi: hookAbi,
            functionName: "previewSettle",
          })
          .catch(() => null),
        KEEPER
          ? client
              .readContract({
                address: KEEPER,
                abi: keeperAbi,
                functionName: "shouldRebalance",
              })
              .catch(() => false)
          : Promise.resolve(false),
        KEEPER
          ? client
              .readContract({
                address: KEEPER,
                abi: keeperAbi,
                functionName: "halfWidthSpacings",
              })
              .catch(() => null)
          : Promise.resolve(null),
        KEEPER
          ? client
              .readContract({
                address: KEEPER,
                abi: keeperAbi,
                functionName: "computeNewRange",
              })
              .catch(() => null)
          : Promise.resolve(null),
      ]);
      setState({
        epochId,
        epochStart,
        epochDur,
        hwm,
        stratNav,
        benchNav,
        totalSupply,
        tickLower,
        tickUpper,
        owner,
        curator,
        hookKeeper,
        priceOracle,
        priceDeviationBps,
        performanceFeeBps,
        oracleWindowSeconds,
        preview,
        shouldRebalance,
        keeperHalfWidth,
        keeperNextRange,
      });
    } catch (e) {
      console.error("vault read error:", e);
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    refresh();
    const id = setInterval(refresh, 15000);
    return () => clearInterval(id);
  }, [refresh]);
  return { state, loading, refresh };
}

// ── wallet connection ─────────────────────────────────────────────────────────
function useWallet() {
  const [address, setAddress] = useState(null);
  const [walletClient, setWalletClient] = useState(null);

  const connect = async () => {
    if (typeof window === "undefined" || !window.ethereum) {
      alert("No wallet detected. Install MetaMask or Rabby.");
      return;
    }
    try {
      const [acc] = await window.ethereum.request({
        method: "eth_requestAccounts",
      });
      setAddress(acc);
      const wc = createWalletClient({
        account: acc,
        chain: unichainSepolia,
        transport: custom(window.ethereum),
      });
      setWalletClient(wc);
      // Switch to Unichain Sepolia
      try {
        await window.ethereum.request({
          method: "wallet_switchEthereumChain",
          params: [{ chainId: `0x${CHAIN_ID.toString(16)}` }],
        });
      } catch (switchErr) {
        if (switchErr.code === 4902) {
          await window.ethereum.request({
            method: "wallet_addEthereumChain",
            params: [
              {
                chainId: `0x${CHAIN_ID.toString(16)}`,
                chainName: CHAIN_NAME,
                rpcUrls: [RPC_URL],
                nativeCurrency: { name: "ETH", symbol: "ETH", decimals: 18 },
                blockExplorerUrls: ["https://sepolia.uniscan.xyz"],
              },
            ],
          });
        }
      }
    } catch (e) {
      console.error("wallet connect error:", e);
      alert("Connection failed: " + (e.message || String(e)));
    }
  };

  return { address, walletClient, connect };
}

// ── main page component ───────────────────────────────────────────────────────
export default function VaultPage() {
  const { state, loading, refresh } = useVaultState();
  const { address, walletClient, connect } = useWallet();
  const [userShares, setUserShares] = useState(null);
  const [amount0, setAmount0] = useState("100");
  const [amount1, setAmount1] = useState("100");
  const [withdrawShares, setWithdrawShares] = useState("");
  const [newLower, setNewLower] = useState("");
  const [newUpper, setNewUpper] = useState("");
  const [migCurator, setMigCurator] = useState("");
  const [migRebalance, setMigRebalance] = useState(true);
  const [status, setStatus] = useState("");
  const [statusKind, setStatusKind] = useState(""); // "ok" | "err" | ""

  useEffect(() => {
    if (!state) return;
    if (newLower === "" && newUpper === "") {
      const defLo = state.keeperNextRange
        ? state.keeperNextRange[0]
        : state.tickLower;
      const defHi = state.keeperNextRange
        ? state.keeperNextRange[1]
        : state.tickUpper;
      if (defLo != null && defHi != null) {
        setNewLower(String(defLo));
        setNewUpper(String(defHi));
      }
    }
    if (migCurator === "" && state.curator) {
      setMigCurator(state.curator);
    }
  }, [state, newLower, newUpper, migCurator]);

  // Fetch user share balance
  useEffect(() => {
    if (!address || !HOOK) return;
    const client = createPublicClient({
      chain: unichainSepolia,
      transport: http(RPC_URL),
    });
    client
      .readContract({
        address: HOOK,
        abi: hookAbi,
        functionName: "balanceOf",
        args: [address],
      })
      .then(setUserShares)
      .catch(() => {});
  }, [address, state]);

  const setMsg = (msg, kind = "") => {
    setStatus(msg);
    setStatusKind(kind);
  };

  async function approve(token, amount) {
    const client = createPublicClient({
      chain: unichainSepolia,
      transport: http(RPC_URL),
    });
    const allowance = await client.readContract({
      address: token,
      abi: erc20Abi,
      functionName: "balanceOf",
      args: [address],
    });
    const hash = await walletClient.writeContract({
      address: token,
      abi: erc20Abi,
      functionName: "approve",
      args: [HOOK, amount],
    });
    await createPublicClient({
      chain: unichainSepolia,
      transport: http(RPC_URL),
    }).waitForTransactionReceipt({ hash });
  }

  async function handleDeposit() {
    if (!walletClient) return;
    try {
      setMsg("Approving token0...");
      const a0 = parseUnits(amount0, 18);
      const a1 = parseUnits(amount1, 18);
      await approve(TOKEN0, a0);
      setMsg("Approving token1...");
      await approve(TOKEN1, a1);
      setMsg("Depositing...");
      const hash = await walletClient.writeContract({
        address: HOOK,
        abi: hookAbi,
        functionName: "deposit",
        args: [a0, a1, 0n],
      });
      await createPublicClient({
        chain: unichainSepolia,
        transport: http(RPC_URL),
      }).waitForTransactionReceipt({ hash });
      setMsg("Deposited ✓  " + hash.slice(0, 10) + "…", "ok");
      refresh();
    } catch (e) {
      setMsg(e.shortMessage || e.message, "err");
    }
  }

  async function handleWithdraw() {
    if (!walletClient || !withdrawShares) return;
    try {
      setMsg("Withdrawing...");
      const shares = parseUnits(withdrawShares, 18);
      const hash = await walletClient.writeContract({
        address: HOOK,
        abi: hookAbi,
        functionName: "withdraw",
        args: [shares, 0n, 0n],
      });
      await createPublicClient({
        chain: unichainSepolia,
        transport: http(RPC_URL),
      }).waitForTransactionReceipt({ hash });
      setMsg("Withdrawn ✓  " + hash.slice(0, 10) + "…", "ok");
      refresh();
    } catch (e) {
      setMsg(e.shortMessage || e.message, "err");
    }
  }

  async function handleSettle() {
    if (!walletClient) return;
    try {
      setMsg("Settling epoch...");
      const hash = await walletClient.writeContract({
        address: HOOK,
        abi: hookAbi,
        functionName: "settleEpoch",
        args: [],
      });
      await createPublicClient({
        chain: unichainSepolia,
        transport: http(RPC_URL),
      }).waitForTransactionReceipt({ hash });
      setMsg("Epoch settled ✓  " + hash.slice(0, 10) + "…", "ok");
      refresh();
    } catch (e) {
      setMsg(e.shortMessage || e.message, "err");
    }
  }

  async function handlePoke() {
    if (!walletClient) return;
    try {
      setMsg("Poking oracle...");
      const hash = await walletClient.writeContract({
        address: HOOK,
        abi: hookAbi,
        functionName: "poke",
        args: [],
      });
      await createPublicClient({
        chain: unichainSepolia,
        transport: http(RPC_URL),
      }).waitForTransactionReceipt({ hash });
      setMsg("Poked ✓", "ok");
      refresh();
    } catch (e) {
      setMsg(e.shortMessage || e.message, "err");
    }
  }

  async function handleRebalance() {
    if (!walletClient || !KEEPER) return;
    try {
      setMsg("Triggering rebalance...");
      const hash = await walletClient.writeContract({
        address: KEEPER,
        abi: keeperAbi,
        functionName: "triggerRebalance",
        args: [],
      });
      await createPublicClient({
        chain: unichainSepolia,
        transport: http(RPC_URL),
      }).waitForTransactionReceipt({ hash });
      setMsg("Rebalanced ✓  " + hash.slice(0, 10) + "…", "ok");
      refresh();
    } catch (e) {
      setMsg(e.shortMessage || e.message, "err");
    }
  }

  async function handleCuratorRebalance() {
    if (!walletClient) return;
    try {
      const lo = Number(newLower);
      const hi = Number(newUpper);
      if (!Number.isInteger(lo) || !Number.isInteger(hi) || lo >= hi) {
        setMsg("Enter valid integer ticks (newLower < newUpper)", "err");
        return;
      }
      setMsg("Curator rebalancing range...");
      const hash = await walletClient.writeContract({
        address: HOOK,
        abi: hookAbi,
        functionName: "rebalance",
        args: [lo, hi],
      });
      await createPublicClient({
        chain: unichainSepolia,
        transport: http(RPC_URL),
      }).waitForTransactionReceipt({ hash });
      setMsg("Curator rebalance ✓  " + hash.slice(0, 10) + "…", "ok");
      refresh();
    } catch (e) {
      setMsg(e.shortMessage || e.message, "err");
    }
  }

  async function handleMigrate() {
    if (!walletClient) return;
    try {
      const lo = Number(newLower);
      const hi = Number(newUpper);
      if (!/^0x[a-fA-F0-9]{40}$/.test(migCurator)) {
        setMsg("Enter a valid new curator address", "err");
        return;
      }
      if (migRebalance && (!Number.isInteger(lo) || !Number.isInteger(hi) || lo >= hi)) {
        setMsg("Enter valid integer ticks (newLower < newUpper)", "err");
        return;
      }
      setMsg("Migrating strategy...");
      const hash = await walletClient.writeContract({
        address: HOOK,
        abi: hookAbi,
        functionName: "migrateStrategy",
        args: [migCurator, Number.isInteger(lo) ? lo : 0, Number.isInteger(hi) ? hi : 0, migRebalance],
      });
      await createPublicClient({
        chain: unichainSepolia,
        transport: http(RPC_URL),
      }).waitForTransactionReceipt({ hash });
      setMsg("Strategy migrated ✓  " + hash.slice(0, 10) + "…", "ok");
      refresh();
    } catch (e) {
      setMsg(e.shortMessage || e.message, "err");
    }
  }

  async function handleMint() {
    if (!walletClient) return;
    try {
      setMsg("Minting demo tokens...");
      const amount = parseUnits("10000", 18);
      const pc = createPublicClient({
        chain: unichainSepolia,
        transport: http(RPC_URL),
      });
      const h0 = await walletClient.writeContract({
        address: TOKEN0,
        abi: erc20Abi,
        functionName: "mint",
        args: [address, amount],
      });
      await pc.waitForTransactionReceipt({ hash: h0 });
      const h1 = await walletClient.writeContract({
        address: TOKEN1,
        abi: erc20Abi,
        functionName: "mint",
        args: [address, amount],
      });
      await pc.waitForTransactionReceipt({ hash: h1 });
      setMsg("Minted 10,000 of each demo token ✓", "ok");
    } catch (e) {
      setMsg(e.shortMessage || e.message, "err");
    }
  }

  const isCurator = Boolean(
    address &&
      state?.curator &&
      address.toLowerCase() === state.curator.toLowerCase(),
  );
  const isOwner = Boolean(
    address &&
      state?.owner &&
      address.toLowerCase() === state.owner.toLowerCase(),
  );
  const zeroAddr = "0x0000000000000000000000000000000000000000";
  const hasExternalOracle = Boolean(
    state?.priceOracle && state.priceOracle.toLowerCase() !== zeroAddr,
  );

  // Epoch progress
  const epochPct = state
    ? Math.min(
        100,
        ((Date.now() / 1000 - Number(state.epochStart)) /
          Number(state.epochDur)) *
          100,
      )
    : 0;
  const canSettle = epochPct >= 100;
  const alpha = state?.preview ? state.preview[2] : null;
  const previewFee = state?.preview ? state.preview[3] : null;

  return (
    <div>
      <div className="section-head">
        <h2>Vault state</h2>
      </div>

      {/* Epoch progress */}
      {state && (
        <div style={{ marginBottom: "1.5rem" }}>
          <div
            style={{
              display: "flex",
              justifyContent: "space-between",
              marginBottom: "0.4rem",
            }}
          >
            <span className="label">
              Epoch {String(state.epochId)} ·{" "}
              {fmtAge(state.epochStart, state.epochDur)} elapsed
            </span>
            <span className="label">
              {canSettle
                ? "ready to settle"
                : timeUntilSettle(state.epochStart, state.epochDur)}
            </span>
          </div>
          <div className="epoch-bar">
            <i style={{ width: `${epochPct}%` }} />
          </div>
        </div>
      )}

      {/* Stats */}
      <div className="stat-grid">
        {[
          [
            "Strategy NAV",
            loading ? "…" : fmtWad(state?.stratNav),
            state?.stratNav > state?.benchNav,
          ],
          ["Benchmark NAV", loading ? "…" : fmtWad(state?.benchNav), false],
          ["High-water mark", loading ? "…" : fmtHWM(state?.hwm), false],
          ["Total supply", loading ? "…" : fmtWad(state?.totalSupply), false],
          [
            "Active ticks",
            loading ? "…" : `[${state?.tickLower}, ${state?.tickUpper}]`,
            false,
          ],
          [
            "Preview fee",
            loading ? "…" : previewFee ? fmtWad(previewFee) + " WAD" : "0",
            previewFee > 0n,
          ],
        ].map(([label, value, highlight]) => (
          <div className="stat-cell" key={label}>
            <div className="label">{label}</div>
            <div className={`value${highlight ? " sig" : ""}`}>{value}</div>
          </div>
        ))}
      </div>

      {/* Rebalance notice */}
      {state?.shouldRebalance && (
        <div
          style={{
            border: "1px solid var(--alert)",
            padding: "0.9rem 1.25rem",
            marginBottom: "1.5rem",
            color: "var(--alert)",
            fontFamily: "var(--mono)",
            fontSize: "0.85rem",
          }}
        >
          Tick is outside active range — keeper rebalance available
          {address && (
            <button
              className="btn"
              style={{
                marginLeft: "1rem",
                borderColor: "var(--alert)",
                color: "var(--alert)",
              }}
              onClick={handleRebalance}
            >
              Rebalance
            </button>
          )}
        </div>
      )}

      {/* Wallet connect */}
      {!address ? (
        <div className="connect-prompt">
          <p>Connect a wallet to deposit, withdraw, or settle.</p>
          <button className="btn primary" onClick={connect}>
            Connect wallet
          </button>
        </div>
      ) : (
        <div
          style={{
            marginBottom: "0.75rem",
            fontFamily: "var(--mono)",
            fontSize: "0.85rem",
            color: "var(--muted)",
          }}
        >
          Connected:{" "}
          <span style={{ color: "var(--ink)" }}>
            {address.slice(0, 6)}…{address.slice(-4)}
          </span>
          {userShares != null && (
            <>
              {" "}
              · Shares:{" "}
              <span style={{ color: "var(--signal)" }}>
                {fmtWad(userShares)} HWTR
              </span>
            </>
          )}
          <button
            className="btn"
            style={{ marginLeft: "1rem", padding: "0.3rem 0.75rem" }}
            onClick={handleMint}
          >
            Mint demo tokens
          </button>
        </div>
      )}

      {/* Deposit */}
      {address && (
        <>
          <div className="section-head">
            <h2>Deposit</h2>
          </div>
          <div className="input-row">
            <div className="field">
              <label>Token0 amount</label>
              <input
                type="number"
                value={amount0}
                onChange={(e) => setAmount0(e.target.value)}
                min="0"
                step="1"
              />
            </div>
            <div className="field">
              <label>Token1 amount</label>
              <input
                type="number"
                value={amount1}
                onChange={(e) => setAmount1(e.target.value)}
                min="0"
                step="1"
              />
            </div>
            <button className="btn primary" onClick={handleDeposit}>
              Deposit
            </button>
          </div>

          {/* Withdraw */}
          <div className="section-head">
            <h2>Withdraw</h2>
          </div>
          <div className="input-row">
            <div className="field">
              <label>Shares (HWTR)</label>
              <input
                type="number"
                value={withdrawShares}
                onChange={(e) => setWithdrawShares(e.target.value)}
                min="0"
                placeholder={userShares ? fmtWad(userShares) : "0"}
              />
            </div>
            <button
              className="btn"
              onClick={handleWithdraw}
              disabled={!withdrawShares}
            >
              Withdraw
            </button>
          </div>

          {/* Settle & Poke */}
          <div className="section-head">
            <h2>Settlement</h2>
          </div>
          <div style={{ display: "flex", gap: "0.75rem", flexWrap: "wrap" }}>
            <button
              className="btn primary"
              onClick={handleSettle}
              disabled={!canSettle}
            >
              {canSettle
                ? "Settle epoch"
                : `Settle (${timeUntilSettle(state?.epochStart, state?.epochDur)})`}
            </button>
            <button className="btn" onClick={handlePoke}>
              Poke oracle
            </button>
          </div>

          {status && <div className={`status ${statusKind}`}>{status}</div>}
        </>
      )}

      {/* Curator, keeper & oracle state */}
      <div className="section-head" style={{ marginTop: "3rem" }}>
        <h2>Curator, keeper &amp; oracle</h2>
      </div>
      <table className="ledger">
        <tbody>
          <tr>
            <td className="ink">Curator</td>
            <td>
              {state?.curator ? (
                <>
                  <a
                    className="u"
                    href={`https://sepolia.uniscan.xyz/address/${state.curator}`}
                    target="_blank"
                    rel="noreferrer"
                  >
                    {state.curator}
                  </a>
                  {isCurator && (
                    <span style={{ color: "var(--signal)", marginLeft: "0.6rem" }}>
                      (you)
                    </span>
                  )}
                </>
              ) : (
                "—"
              )}
            </td>
          </tr>
          <tr>
            <td className="ink">Owner</td>
            <td>
              {state?.owner ? (
                <>
                  <a
                    className="u"
                    href={`https://sepolia.uniscan.xyz/address/${state.owner}`}
                    target="_blank"
                    rel="noreferrer"
                  >
                    {state.owner}
                  </a>
                  {isOwner && (
                    <span style={{ color: "var(--signal)", marginLeft: "0.6rem" }}>
                      (you)
                    </span>
                  )}
                </>
              ) : (
                "—"
              )}
            </td>
          </tr>
          <tr>
            <td className="ink">Keeper</td>
            <td>
              {state?.hookKeeper && state.hookKeeper.toLowerCase() !== zeroAddr
                ? `${state.hookKeeper} · ±${state.keeperHalfWidth ?? "?"} spacings · ${
                    state.shouldRebalance ? "out of range (rebalance ready)" : "in range"
                  }`
                : "disabled"}
            </td>
          </tr>
          <tr>
            <td className="ink">Keeper target range</td>
            <td>
              {state?.keeperNextRange
                ? `[${state.keeperNextRange[0]}, ${state.keeperNextRange[1]}]`
                : "—"}
            </td>
          </tr>
          <tr>
            <td className="ink">Performance fee</td>
            <td>
              {state?.performanceFeeBps != null
                ? `${Number(state.performanceFeeBps) / 100}% (${state.performanceFeeBps} bps)`
                : "—"}
            </td>
          </tr>
          <tr>
            <td className="ink">Settlement oracle</td>
            <td>
              {state
                ? `hook-native TWAP (${state.oracleWindowSeconds ?? "—"}s window, ±${
                    state.priceDeviationBps != null
                      ? Number(state.priceDeviationBps) / 100
                      : "—"
                  }% max dev) · fallback: ${
                    hasExternalOracle ? state.priceOracle : "none (address(0))"
                  }`
                : "—"}
            </td>
          </tr>
        </tbody>
      </table>

      {address && (
        <>
          <div className="section-head">
            <h2>Curator rebalance &amp; strategy migration</h2>
          </div>
          <div className="input-row">
            <div className="field">
              <label>New lower tick</label>
              <input
                type="number"
                step="60"
                value={newLower}
                onChange={(e) => setNewLower(e.target.value)}
              />
            </div>
            <div className="field">
              <label>New upper tick</label>
              <input
                type="number"
                step="60"
                value={newUpper}
                onChange={(e) => setNewUpper(e.target.value)}
              />
            </div>
            <button
              className="btn"
              onClick={handleCuratorRebalance}
              disabled={!isCurator}
              title={isCurator ? "Call rebalance()" : "Connected wallet is not curator"}
            >
              {isCurator ? "Curator rebalance" : "Rebalance (curator only)"}
            </button>
          </div>

          <div className="input-row">
            <div className="field">
              <label>New curator address</label>
              <input
                type="text"
                style={{ width: "24rem", maxWidth: "100%" }}
                value={migCurator}
                onChange={(e) => setMigCurator(e.target.value)}
              />
            </div>
            <label
              style={{
                display: "inline-flex",
                alignItems: "center",
                gap: "0.45rem",
                fontFamily: "var(--mono)",
                fontSize: "var(--t-label)",
                color: "var(--muted)",
                paddingBottom: "0.65rem",
              }}
            >
              <input
                type="checkbox"
                checked={migRebalance}
                onChange={(e) => setMigRebalance(e.target.checked)}
              />
              Rebalance &amp; refresh bench
            </label>
            <button
              className="btn"
              onClick={handleMigrate}
              disabled={!isOwner}
              title={isOwner ? "Call migrateStrategy()" : "Connected wallet is not owner"}
            >
              {isOwner ? "Migrate strategy" : "Migrate (owner only)"}
            </button>
          </div>
        </>
      )}

      {/* Addresses */}
      <div className="section-head" style={{ marginTop: "3rem" }}>
        <h2>Addresses (Unichain Sepolia)</h2>
      </div>
      <table className="ledger">
        <tbody>
          {[
            ["Hook", HOOK],
            ["Keeper", KEEPER],
            ["Token0", TOKEN0],
            ["Token1", TOKEN1],
          ].map(
            ([name, addr]) =>
              addr && (
                <tr key={name}>
                  <td className="ink">{name}</td>
                  <td>
                    <a
                      className="u"
                      href={`https://sepolia.uniscan.xyz/address/${addr}`}
                      target="_blank"
                      rel="noreferrer"
                    >
                      {addr}
                    </a>
                  </td>
                </tr>
              ),
          )}
        </tbody>
      </table>

      {/* Live frontend deposit receipts */}
      <div className="section-head" style={{ marginTop: "3rem" }}>
        <h2>Verified frontend deposit receipts</h2>
      </div>
      <table className="ledger">
        <tbody>
          {[
            [
              "Tx 1 (approve / deposit flow)",
              "0x1baeb43badcab61ed5c6a1e5342b1816a4615e946c1c13b542113977235daeec",
            ],
            [
              "Tx 2 (approve / deposit flow)",
              "0x7280487f527d67312a7bd45b4870c2708da28e7dbb5dca343a6872a4e8af8435",
            ],
            [
              "Tx 3 (approve / deposit flow)",
              "0xd5192037880150408b3e15b0d33c4e681ac60344674f7e5bebd5bdce6c190bda",
            ],
          ].map(([label, hash]) => (
            <tr key={hash}>
              <td className="ink">{label}</td>
              <td>
                <a
                  className="u"
                  href={`https://unichain-sepolia.blockscout.com/tx/${hash}`}
                  target="_blank"
                  rel="noreferrer"
                >
                  {hash}
                </a>
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
