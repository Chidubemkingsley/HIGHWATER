// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {IHighwaterOracle} from "../interfaces/IHighwaterOracle.sol";

/// @title HighwaterV4TwapOracle
/// @notice Optional external fallback price feed for HIGHWATER epoch settlement.
///
/// @dev Important semantics:
///
///   HIGHWATER's primary oracle is its own 128-slot, jump-clamped TWAP ring buffer,
///   which records one tick per block on swaps and liquidity changes. That internal
///   TWAP is always consulted first by `_settlePrice()`.
///
///   This contract is a FALLBACK, not an agreement check. `_settlePrice()` calls it
///   only when the internal TWAP returns 0 (e.g. the pool is too young or too quiet to
///   have two observations inside `oracleWindowSeconds`). Once the internal TWAP is
///   available, this feed is ignored. The hook still applies its spot-vs-reference
///   deviation check to whichever price it uses.
///
///   Design rationale:
///   - Chainlink publishes ETH/USD on Unichain. The mainnet feed is
///     0xBcE70e194940a157f3A80566505a7E96f5238CCa (18 decimals); the Sepolia feed is
///     0xd9c93081210dFc33326B2af4C2c11848095E6a9a (8 decimals). A Chainlink adapter is
///     a viable production alternative for an ETH/USDC deployment, but it is not wired
///     here because the live demo pair is a mock-token pair.
///   - Pyth is a pull oracle; it does not fit a permissionless `settleEpoch()` path
///     where no caller supplies signed data.
///   - The OpenZeppelin uniswap-hooks library ships `BaseOracleHook` and
///     `V3TruncatedOracleAdapter` (lib/uniswap-hooks/src/oracles/). A second v4 pool
///     for the same pair, running `OracleHookWithV3Adapters`, exposes a v3-compatible
///     `observe()` that is on-chain and view-callable. This contract wraps that adapter.
///
///   Security properties and limits:
///   (a) The reference pool is fixed at construction. This contract ignores the
///       `PoolKey` argument entirely; the deployer MUST verify that the reference pool's
///       currency pair, order, fee tier, and decimals match the HIGHWATER pool. A
///       mismatched reference is not detected on-chain.
///   (b) It is independent of HIGHWATER's ring buffer, but it is still a v4 pool TWAP
///       and can be manipulated if the reference pool is shallow. Seed the reference
///       pool with enough liquidity before relying on it.
///   (c) `OracleHookWithV3Adapters` deploys its adapter for a NEW v4 pool. It cannot
///       attach to an existing canonical pool because the hook address is part of the
///       v4 PoolId; a reference pool must be created and seeded.
///   (d) This contract does not enforce agreement with the internal TWAP. If the
///       internal TWAP is unavailable, the feed is used subject to the hook's
///       `priceDeviationBps` spot check.
///
///   Deployment:
///   1. Deploy an `OracleHookWithV3Adapters` hook and create/seed the reference pool.
///   2. Read the adapter address from the `AdaptersDeployed` event.
///   3. Deploy `HighwaterV4TwapOracle(truncatedAdapter, twapWindow)`.
///   4. Call `hook.setPriceOracle(address(feed))` on the HIGHWATER hook.
///
/// Sources:
///   - OZ BaseOracleHook + V3TruncatedOracleAdapter:
///     lib/uniswap-hooks/src/oracles/panoptic/ (installed, v1.2.0)
///   - TickMath.getSqrtPriceAtTick: v4-core (installed)
///   - Chainlink ETH/USD Unichain feed:
///     https://data.chain.link/feeds/unichain/unichain/eth-usd-svr
///     (addresses and decimals also confirmed by `latestRoundData()` on chain 130/1301)
///   - Truncated oracle design:
///     https://blog.uniswap.org/uniswap-v4-truncated-oracle-hook

/// @notice Minimal interface for the OZ V3TruncatedOracleAdapter's `observe` method.
/// @dev The full adapter ships at lib/uniswap-hooks/src/oracles/panoptic/adapters/.
///      We only need `observe` here — no dependency on the full adapter import.
interface IV3TruncatedOracleAdapter {
    /// @notice Returns truncated cumulative tick values over `secondsAgos`.
    /// @param secondsAgos [twapWindow, 0] to get the TWAP over the last `twapWindow` seconds.
    function observe(uint32[] calldata secondsAgos)
        external
        view
        returns (int56[] memory tickCumulativesTruncated, uint160[] memory secondsPerLiquidityCumulativeX128s);
}

contract HighwaterV4TwapOracle is IHighwaterOracle {
    // ─────────────────────────────────────────────────────────────────────────
    // Errors
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Returned when the reference adapter has too few observations to compute a TWAP.
    error InsufficientObservations();

    /// @notice Returned when the TWAP window is outside allowed bounds.
    error InvalidWindow();

    // ─────────────────────────────────────────────────────────────────────────
    // Constants
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Minimum TWAP window (5 minutes). Below this the TWAP offers little
    ///         manipulation resistance on fast chains like Unichain (1-second blocks).
    uint32 public constant MIN_TWAP_WINDOW = 300;

    /// @notice Maximum TWAP window (2 hours). Above this the oracle lags the market
    ///         so much that benign price moves look like manipulation.
    uint32 public constant MAX_TWAP_WINDOW = 7_200;

    // ─────────────────────────────────────────────────────────────────────────
    // State
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice The `V3TruncatedOracleAdapter` deployed for the reference pool.
    ///         Address is emitted in the `AdaptersDeployed` event when the reference
    ///         pool's `OracleHookWithV3Adapters` hook is initialized.
    IV3TruncatedOracleAdapter public immutable adapter;

    /// @notice Seconds over which the TWAP is computed.
    uint32 public immutable twapWindow;

    // ─────────────────────────────────────────────────────────────────────────
    // Constructor
    // ─────────────────────────────────────────────────────────────────────────

    /// @param _adapter   The `V3TruncatedOracleAdapter` for the reference v4 pool.
    /// @param _twapWindow  Seconds to average over (MIN_TWAP_WINDOW..MAX_TWAP_WINDOW).
    constructor(address _adapter, uint32 _twapWindow) {
        if (_twapWindow < MIN_TWAP_WINDOW || _twapWindow > MAX_TWAP_WINDOW) revert InvalidWindow();
        if (_adapter == address(0)) revert InvalidWindow();
        adapter = IV3TruncatedOracleAdapter(_adapter);
        twapWindow = _twapWindow;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // IHighwaterOracle
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Returns the truncated TWAP sqrtPriceX96 from the reference pool.
    /// @dev Reverts when the adapter has too few observations, `observe` reverts, or
    ///      arithmetic overflows. The hook's try/catch treats a revert as "fallback
    ///      unavailable" and fails closed.
    ///
    ///      The `PoolKey` parameter is accepted for interface compliance but ignored:
    ///      the reference pool is fixed at construction time. There is no on-chain check
    ///      that the reference pool matches the hook's pool; the deployer must verify it.
    function getReferenceSqrtPriceX96(PoolKey calldata /* key */ )
        external
        view
        override
        returns (uint160 sqrtPriceX96)
    {
        // Build the secondsAgos array: [twapWindow, 0]
        // This asks for the cumulative tick at (now - twapWindow) and at now.
        uint32[] memory secondsAgos = new uint32[](2);
        secondsAgos[0] = twapWindow;
        secondsAgos[1] = 0;

        // observe() returns int56 cumulative ticks. It reverts if the window is older
        // than the oldest stored observation (TargetPredatesOldestObservation).
        // The hook wraps this in a try/catch — any revert is treated as "unavailable".
        (int56[] memory tickCumulatives,) = adapter.observe(secondsAgos);

        // Arithmetic mean tick over the TWAP window.
        // tickCumulatives[1] - tickCumulatives[0] = sum of (tick_i * dt_i) over the window.
        // Dividing by twapWindow gives the time-weighted average tick.
        int56 delta = tickCumulatives[1] - tickCumulatives[0];

        // Safe: twapWindow >= 300 (non-zero), delta fits int56, result fits int24
        // because ticks are clamped by MAX_ABS_TICK_DELTA in the truncated oracle.
        int24 arithmeticMeanTick = int24(delta / int56(uint56(twapWindow)));

        // Floor toward negative infinity for negative remainders (matches v3 OracleLibrary).
        // Source: https://github.com/Uniswap/v3-periphery/blob/main/contracts/libraries/OracleLibrary.sol
        if (delta < 0 && (delta % int56(uint56(twapWindow)) != 0)) {
            arithmeticMeanTick--;
        }

        // Convert the mean tick back to sqrtPriceX96.
        // TickMath.getSqrtPriceAtTick reverts for ticks outside [MIN_TICK, MAX_TICK].
        // Clamped ticks from the truncated oracle stay well within those bounds.
        sqrtPriceX96 = TickMath.getSqrtPriceAtTick(arithmeticMeanTick);
    }
}
