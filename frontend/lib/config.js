// Chain config — Unichain Sepolia
export const CHAIN_ID = 1301;
export const CHAIN_NAME = "Unichain Sepolia";
export const RPC_URL =
  process.env.NEXT_PUBLIC_RPC_URL ?? "https://sepolia.unichain.org";

export const HOOK =
  process.env.NEXT_PUBLIC_HOOK ?? "0x87d998953C89ef5db0bfeDc720aB86f61786dA80";
export const KEEPER =
  process.env.NEXT_PUBLIC_KEEPER ?? "0xA9aEe7ccA362Be628cfee1d2c5B1800E55580ff8";
export const TOKEN0 =
  process.env.NEXT_PUBLIC_TOKEN0 ?? "0x214e2316EAEeE24c1dc5d8433329fFC7544DA331";
export const TOKEN1 =
  process.env.NEXT_PUBLIC_TOKEN1 ?? "0xc97B2fe5ba7e68ed7b52a657a137Cf636149cd25";

// Block at which the hook was deployed (anchor for event scans).
export const HOOK_BLOCK = (() => {
  const raw = (process.env.NEXT_PUBLIC_HOOK_BLOCK ?? "").trim() || "64957085";
  return /^[0-9]+$/.test(raw) ? BigInt(raw) : null;
})();

// Pool parameters (fee 3000, spacing 60, tokens sorted by address)
export const POOL_KEY = {
  currency0: TOKEN0,
  currency1: TOKEN1,
  fee: 3000,
  tickSpacing: 60,
  hooks: HOOK,
};

// Epoch config (1 day)
export const EPOCH_DURATION = 86400n; // seconds

// ─── ABIs (minimal — only what the UI calls) ──────────────────────────────

export const hookAbi = [
  // Views
  { type: "function", name: "epochId",             stateMutability: "view", inputs: [], outputs: [{ type: "uint256" }] },
  { type: "function", name: "epochStartTimestamp", stateMutability: "view", inputs: [], outputs: [{ type: "uint256" }] },
  { type: "function", name: "epochDuration",       stateMutability: "view", inputs: [], outputs: [{ type: "uint32"  }] },
  { type: "function", name: "highWaterMark",       stateMutability: "view", inputs: [], outputs: [{ type: "uint256" }] },
  { type: "function", name: "owner",               stateMutability: "view", inputs: [], outputs: [{ type: "address" }] },
  { type: "function", name: "curator",             stateMutability: "view", inputs: [], outputs: [{ type: "address" }] },
  { type: "function", name: "keeper",              stateMutability: "view", inputs: [], outputs: [{ type: "address" }] },
  { type: "function", name: "priceOracle",         stateMutability: "view", inputs: [], outputs: [{ type: "address" }] },
  { type: "function", name: "priceDeviationBps",   stateMutability: "view", inputs: [], outputs: [{ type: "uint16"  }] },
  { type: "function", name: "performanceFeeBps",   stateMutability: "view", inputs: [], outputs: [{ type: "uint16"  }] },
  { type: "function", name: "oracleWindowSeconds", stateMutability: "view", inputs: [], outputs: [{ type: "uint32"  }] },
  { type: "function", name: "tickLower",           stateMutability: "view", inputs: [], outputs: [{ type: "int24"   }] },
  { type: "function", name: "tickUpper",           stateMutability: "view", inputs: [], outputs: [{ type: "int24"   }] },
  { type: "function", name: "strategyNav",         stateMutability: "view", inputs: [], outputs: [{ type: "uint256" }] },
  { type: "function", name: "benchmarkNav",        stateMutability: "view", inputs: [], outputs: [{ type: "uint256" }] },
  { type: "function", name: "totalSupply",         stateMutability: "view", inputs: [], outputs: [{ type: "uint256" }] },
  { type: "function", name: "balanceOf",           stateMutability: "view", inputs: [{ type: "address" }], outputs: [{ type: "uint256" }] },
  {
    type: "function", name: "previewSettle", stateMutability: "view",
    inputs: [],
    outputs: [
      { name: "strategyNavWad",  type: "uint256" },
      { name: "benchmarkNavWad", type: "uint256" },
      { name: "alphaWad",        type: "uint256" },
      { name: "feeWad",          type: "uint256" },
      { name: "curatorShares",   type: "uint256" },
    ],
  },
  // Writes
  {
    type: "function", name: "deposit", stateMutability: "nonpayable",
    inputs: [
      { name: "amount0Max", type: "uint256" },
      { name: "amount1Max", type: "uint256" },
      { name: "minShares",  type: "uint256" },
    ],
    outputs: [
      { name: "shares",  type: "uint256" },
      { name: "amount0", type: "uint256" },
      { name: "amount1", type: "uint256" },
    ],
  },
  {
    type: "function", name: "withdraw", stateMutability: "nonpayable",
    inputs: [
      { name: "shares",     type: "uint256" },
      { name: "minAmount0", type: "uint256" },
      { name: "minAmount1", type: "uint256" },
    ],
    outputs: [{ name: "amount0", type: "uint256" }, { name: "amount1", type: "uint256" }],
  },
  { type: "function", name: "settleEpoch", stateMutability: "nonpayable", inputs: [], outputs: [{ type: "uint256" }, { type: "uint256" }] },
  { type: "function", name: "poke",        stateMutability: "nonpayable", inputs: [], outputs: [] },
  {
    type: "function", name: "rebalance", stateMutability: "nonpayable",
    inputs: [{ name: "newLower", type: "int24" }, { name: "newUpper", type: "int24" }],
    outputs: [],
  },
  {
    type: "function", name: "migrateStrategy", stateMutability: "nonpayable",
    inputs: [
      { name: "newCurator",  type: "address" },
      { name: "newLower",    type: "int24"   },
      { name: "newUpper",    type: "int24"   },
      { name: "doRebalance", type: "bool"    },
    ],
    outputs: [],
  },
  // Events
  {
    type: "event", name: "EpochSettled",
    inputs: [
      { indexed: true,  name: "epochId",        type: "uint256" },
      { indexed: false, name: "strategyNavWad",  type: "uint256" },
      { indexed: false, name: "benchmarkNavWad", type: "uint256" },
      { indexed: false, name: "alphaWad",        type: "uint256" },
      { indexed: false, name: "feeWad",          type: "uint256" },
      { indexed: false, name: "curatorShares",   type: "uint256" },
      { indexed: false, name: "highWaterMark",   type: "uint256" },
    ],
  },
  {
    type: "event", name: "Deposited",
    inputs: [
      { indexed: true,  name: "user",    type: "address" },
      { indexed: false, name: "shares",  type: "uint256" },
      { indexed: false, name: "amount0", type: "uint256" },
      { indexed: false, name: "amount1", type: "uint256" },
      { indexed: false, name: "navWad",  type: "uint256" },
    ],
  },
  {
    type: "event", name: "Rebalanced",
    inputs: [
      { indexed: true,  name: "curator",   type: "address" },
      { indexed: false, name: "tickLower", type: "int24"   },
      { indexed: false, name: "tickUpper", type: "int24"   },
      { indexed: false, name: "liquidity", type: "uint128" },
    ],
  },
];

export const keeperAbi = [
  { type: "function", name: "shouldRebalance",   stateMutability: "view",        inputs: [], outputs: [{ type: "bool" }] },
  { type: "function", name: "computeNewRange",   stateMutability: "view",        inputs: [], outputs: [{ name: "newLower", type: "int24" }, { name: "newUpper", type: "int24" }] },
  { type: "function", name: "triggerRebalance",  stateMutability: "nonpayable", inputs: [], outputs: [] },
  { type: "function", name: "halfWidthSpacings", stateMutability: "view",        inputs: [], outputs: [{ type: "uint24" }] },
];

export const erc20Abi = [
  { type: "function", name: "approve",   stateMutability: "nonpayable", inputs: [{ type: "address" }, { type: "uint256" }], outputs: [{ type: "bool" }] },
  { type: "function", name: "balanceOf", stateMutability: "view",       inputs: [{ type: "address" }],                     outputs: [{ type: "uint256" }] },
  { type: "function", name: "symbol",    stateMutability: "view",       inputs: [],                                        outputs: [{ type: "string"  }] },
  { type: "function", name: "decimals",  stateMutability: "view",       inputs: [],                                        outputs: [{ type: "uint8"   }] },
  { type: "function", name: "mint",      stateMutability: "nonpayable", inputs: [{ type: "address" }, { type: "uint256" }], outputs: []                    },
];

// Helpers
export const WAD = 10n ** 18n;
export function fmtWad(wad) {
  if (!wad && wad !== 0n) return "—";
  const n = Number(wad) / 1e18;
  return n.toLocaleString(undefined, { maximumFractionDigits: 6 });
}
export function fmtBps(wad) {
  if (!wad && wad !== 0n) return "—";
  return (Number(wad) / 1e18 * 10000).toFixed(2) + " bps";
}
export function fmtHWM(wad) {
  if (!wad) return "—";
  return (Number(wad) / 1e18).toFixed(6);
}
export function fmtAge(epochStart, epochDur) {
  if (!epochStart || !epochDur) return "—";
  const elapsed = Math.floor(Date.now() / 1000) - Number(epochStart);
  const pct = Math.min(100, (elapsed / Number(epochDur)) * 100);
  return pct.toFixed(1) + "%";
}
export function timeUntilSettle(epochStart, epochDur) {
  if (!epochStart || !epochDur) return null;
  const remaining = Number(epochStart) + Number(epochDur) - Math.floor(Date.now() / 1000);
  if (remaining <= 0) return "ready to settle";
  const h = Math.floor(remaining / 3600);
  const m = Math.floor((remaining % 3600) / 60);
  const s = remaining % 60;
  if (h > 0) return `${h}h ${m}m`;
  if (m > 0) return `${m}m ${s}s`;
  return `${s}s`;
}
