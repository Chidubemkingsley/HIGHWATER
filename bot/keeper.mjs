// Optional HIGHWATER liveness bot: pokes the hook to keep its internal TWAP fresh,
// settles matured epochs, and (if KEEPER_ADDRESS is set) triggers out-of-range rebalances.
// The on-chain HighwaterKeeper.triggerRebalance(), poke() and settleEpoch() are
// permissionless; this bot is an operational aid for a live demo, not a theme requirement.
// Usage: PRIVATE_KEY=0x... UNICHAIN_SEPOLIA_RPC_URL=https://... HOOK_ADDRESS=0x... \
//        [KEEPER_ADDRESS=0x...] [POKE_INTERVAL_SECONDS=60] node bot/keeper.mjs
import { createPublicClient, createWalletClient, http, parseAbi } from 'viem'
import { privateKeyToAccount } from 'viem/accounts'

const RPC = process.env.UNICHAIN_SEPOLIA_RPC_URL
const HOOK = process.env.HOOK_ADDRESS
const KEEPER = process.env.KEEPER_ADDRESS || ''
const POKE_INTERVAL = Number(process.env.POKE_INTERVAL_SECONDS || 60)
if (!RPC || !HOOK || !process.env.PRIVATE_KEY) {
  throw new Error('Set UNICHAIN_SEPOLIA_RPC_URL, HOOK_ADDRESS and PRIVATE_KEY')
}
if (!Number.isFinite(POKE_INTERVAL) || POKE_INTERVAL <= 0) {
  throw new Error('POKE_INTERVAL_SECONDS must be a positive number')
}

const chain = {
  id: 1301,
  name: 'Unichain Sepolia',
  nativeCurrency: { name: 'ETH', symbol: 'ETH', decimals: 18 },
  rpcUrls: { default: { http: [RPC] } }
}
const account = privateKeyToAccount(process.env.PRIVATE_KEY)
const publicClient = createPublicClient({ chain, transport: http(RPC) })
const walletClient = createWalletClient({ chain, transport: http(RPC), account })

const hookAbi = parseAbi([
  'function epochStartTimestamp() view returns (uint256)',
  'function epochDuration() view returns (uint32)',
  'function poke()',
  'function settleEpoch() returns (uint256, uint256)'
])
const keeperAbi = parseAbi([
  'function shouldRebalance() view returns (bool)',
  'function triggerRebalance()'
])

let lastPoke = 0
let running = false

async function tick() {
  // RPC latency can exceed the 5s interval; never overlap write attempts.
  if (running) return
  running = true
  try {
    const [start, duration, shouldRebalance, block] = await Promise.all([
      publicClient.readContract({ address: HOOK, abi: hookAbi, functionName: 'epochStartTimestamp' }),
      publicClient.readContract({ address: HOOK, abi: hookAbi, functionName: 'epochDuration' }),
      KEEPER
        ? publicClient.readContract({ address: KEEPER, abi: keeperAbi, functionName: 'shouldRebalance' })
        : Promise.resolve(false),
      publicClient.getBlock()
    ])
    if (shouldRebalance) {
      const hash = await walletClient.writeContract({ address: KEEPER, abi: keeperAbi, functionName: 'triggerRebalance' })
      console.log('triggerRebalance', hash)
    }

    // A quiet pool produces no observations, so the internal TWAP goes stale.
    // Poke on an interval to keep settlement live; settleEpoch() pokes too, but only
    // after its epoch is already mature.
    if (Number(block.timestamp) - lastPoke >= POKE_INTERVAL) {
      try {
        const hash = await walletClient.writeContract({ address: HOOK, abi: hookAbi, functionName: 'poke' })
        lastPoke = Number(block.timestamp)
        console.log('poke', hash)
      } catch (err) {
        console.error('poke failed:', err.message)
      }
    }

    if (BigInt(block.timestamp) >= start + BigInt(duration)) {
      try {
        const hash = await walletClient.writeContract({ address: HOOK, abi: hookAbi, functionName: 'settleEpoch' })
        console.log('settleEpoch', hash)
      } catch (err) {
        console.error('settleEpoch failed (will retry):', err.message)
      }
    }
  } catch (err) {
    console.error('keeper tick failed:', err.message)
  } finally {
    running = false
  }
}

console.log('HIGHWATER keeper started (optional liveness bot)')
setInterval(tick, 5_000)
tick()
