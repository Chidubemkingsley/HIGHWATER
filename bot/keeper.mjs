// Optional HIGHWATER keeper: settles matured epochs and triggers out-of-range rebalances.
// The on-chain HighwaterKeeper.triggerRebalance() and settleEpoch() are permissionless;
// this bot is an operational liveness aid for a live demo, not a theme requirement.
// Usage: PRIVATE_KEY=0x... UNICHAIN_SEPOLIA_RPC_URL=https://... KEEPER_ADDRESS=0x... \
//        HOOK_ADDRESS=0x... node bot/keeper.mjs
import { createPublicClient, createWalletClient, http, parseAbi } from 'viem'
import { privateKeyToAccount } from 'viem/accounts'

const RPC = process.env.UNICHAIN_SEPOLIA_RPC_URL
const HOOK = process.env.HOOK_ADDRESS
const KEEPER = process.env.KEEPER_ADDRESS
if (!RPC || !HOOK || !KEEPER || !process.env.PRIVATE_KEY) {
  throw new Error('Set UNICHAIN_SEPOLIA_RPC_URL, HOOK_ADDRESS, KEEPER_ADDRESS and PRIVATE_KEY')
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
  'function settleEpoch() returns (uint256, uint256)'
])
const keeperAbi = parseAbi([
  'function shouldRebalance() view returns (bool)',
  'function triggerRebalance()'
])

async function tick() {
  try {
    const [start, duration, shouldRebalance, block] = await Promise.all([
      publicClient.readContract({ address: HOOK, abi: hookAbi, functionName: 'epochStartTimestamp' }),
      publicClient.readContract({ address: HOOK, abi: hookAbi, functionName: 'epochDuration' }),
      publicClient.readContract({ address: KEEPER, abi: keeperAbi, functionName: 'shouldRebalance' }),
      publicClient.getBlock()
    ])
    if (shouldRebalance) {
      const hash = await walletClient.writeContract({ address: KEEPER, abi: keeperAbi, functionName: 'triggerRebalance' })
      console.log('triggerRebalance', hash)
    }
    if (BigInt(block.timestamp) >= start + BigInt(duration)) {
      const hash = await walletClient.writeContract({ address: HOOK, abi: hookAbi, functionName: 'settleEpoch' })
      console.log('settleEpoch', hash)
    }
  } catch (err) {
    console.error('keeper tick failed:', err.message)
  }
}

console.log('HIGHWATER keeper started (optional liveness bot)')
setInterval(tick, 5_000)
tick()
