// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {IHighwaterOracle} from "../interfaces/IHighwaterOracle.sol";

/// @title HighwaterV4TwapOracle
/// @notice Second independent price feed for HIGHWATER epoch settlement.
///
/// @dev Architecture decision (grounded in research):
///
///   HIGHWATER's hook already has a first oracle: a 128-slot jump-clamped TWAP ring
///   buffer that records one tick per block on `beforeSwap`. This is the same pattern
///   as Uniswap's own truncated oracle hook:
///   https://blog.uniswap.org/uniswap-v4-truncated-oracle-hook
///
///   The settlement path (`_settlePrice`) requires a SECOND independent source to agree
///   with the hook's internal TWAP before minting curator fees. This contract provides
///   that second source.
///
///   Source selection:
///   - Chainlink does not have an ETH/USD feed on Unichain mainnet (chain 130) as of
///     the time of writing. The feed catalogue at data.chain.link confirms no Unichain
///     entry. Using a non-existent feed would cause permanent settlement failure.
///   - Pyth is a pull oracle (the caller must supply a fresh price attestation on each
///     call). That does not fit a permissionless `settleEpoch()` path where no caller
///     supplies signed data.
///   - The OpenZeppelin uniswap-hooks library ships `BaseOracleHook` and
///     `V3TruncatedOracleAdapter` (already installed at lib/uniswap-hooks/src/oracles/).
///     These expose a v3-compatible `observe()` from any v4 pool that runs the OZ oracle
///     hook. A second v4 pool for the SAME pair (e.g. 30bp ETH/USDC vs 5bp ETH/USDC)
///     with an `OracleHookWithV3Adapters` hook deployed provides a source that:
///     (a) is on-chain and view-callable — no signed payloads needed
///     (b) is independent of the HIGHWATER hook's own ring buffer
///     (c) would require an attacker to simultaneously manipulate two separate v4 pools
///         for the same pair, which is capital-prohibitive
///     (d) uses the same clamped-TWAP arithmetic, so the two sources are comparable
///         without decimal conversion
///
///   This is the same two-source pattern documented at:
///   https://inflexion.mintlify.app/security/forks
///   ...but without the fatal flaw described there: settlement DOES NOT revert forever
///   on divergence — it reverts with `PriceUntrusted` and can be retried once prices
///   converge. The epoch deadline stays open.
///
///   Deployment:
///   1. Deploy an `OracleHookWithV3Adapters` hook on the reference pool (e.g., the
///      30bp ETH/USDC pool on Unichain mainnet).
///   2. Deploy `HighwaterV4TwapOracle(truncatedAdapter, twapWindow)`.
///   3. Call `hook.setPriceOracle(address(feed))` on the HIGHWATER hook.
///
///   The `truncatedAdapter` address is emitted in the `AdaptersDeployed` event when the
///   `OracleHookWithV3Adapters` hook initializes the reference pool.
///
/// Sources:
///   - OZ BaseOracleHook + V3TruncatedOracleAdapter:
///     lib/uniswap-hooks/src/oracles/panoptic/ (installed, v1.2.0)
///   - TickMath.getSqrtPriceAtTick: v4-core (installed)
///   - Two-source settlement pattern:
///     https://inflexion.mintlify.app/security/price-pinning
///   - Truncated oracle design:
///     https://blog.uniswap.org/uniswap-v4-truncated-oracle-hook
///   - Why sqrtPriceX96 not slot0:
///     https://www.kucoin.com/news/insight/UNI/69b333292a5f3000074b052f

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
    /// @dev Reverts (returning 0 to the hook's try/catch) when:
    ///      - the adapter has fewer than 2 observations (pool too young)
    ///      - `observe` itself reverts (cardinality too low, window too old)
    ///      - arithmetic overflows (should not happen in practice with clamped ticks)
    ///
    ///      The `PoolKey` parameter is accepted for interface compliance but ignored:
    ///      the reference pool is fixed at construction time. The hook cross-checks
    ///      this result against its own TWAP; the currency pair must match.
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
