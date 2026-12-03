// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";

import {HighwaterV4TwapOracle} from "../src/oracles/HighwaterV4TwapOracle.sol";
import {MockV3TruncatedAdapter} from "./utils/MockV3TruncatedAdapter.sol";

/// @notice Unit tests for HighwaterV4TwapOracle.
///
/// Testing strategy:
///   The oracle wraps a V3TruncatedOracleAdapter (a real on-chain contract deployed
///   automatically by OracleHookWithV3Adapters when a pool initializes). In tests
///   there is no such pool, so MockV3TruncatedAdapter stubs the boundary.
///
///   The tests verify:
///   1. Correct TWAP arithmetic — arithmetic mean tick, floor rounding, sqrtPriceX96 output
///   2. Correct handling of zero tick (pool at 1:1 price)
///   3. Positive and negative tick averages
///   4. Floor-toward-negative-infinity rounding for negative remainders
///   5. Fail-closed: revert from adapter propagates out (hook's try/catch catches it)
///   6. Constructor guards: zero address and out-of-range window
///   7. Hook integration (fallback, divergence, internal-TWAP precedence) is covered in
///      `HighwaterV4TwapOracleIntegration.t.sol`; this file covers the oracle in isolation.
contract HighwaterV4TwapOracleTest is Test {
    MockV3TruncatedAdapter internal adapter;
    HighwaterV4TwapOracle internal oracle;

    // Dummy PoolKey — the oracle ignores the key, it is accepted for interface compliance.
    PoolKey internal dummyKey;

    uint32 constant WINDOW = 1_800; // 30 minutes

    function setUp() public {
        adapter = new MockV3TruncatedAdapter();
        oracle = new HighwaterV4TwapOracle(address(adapter), WINDOW);

        dummyKey = PoolKey({
            currency0: Currency.wrap(address(0x1)),
            currency1: Currency.wrap(address(0x2)),
            fee: 3000,
            tickSpacing: 60,
            hooks: IHooks(address(0))
        });
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 1. Arithmetic — tick 0 (pool at 1:1 price)
    // ─────────────────────────────────────────────────────────────────────────

    function test_ZeroTick_ReturnsOneToOnePrice() public {
        // If cumulative tick never moved, delta = 0, mean tick = 0.
        adapter.setObservations(0, 0);

        uint160 result = oracle.getReferenceSqrtPriceX96(dummyKey);

        // tick 0 → sqrtPrice = 2^96
        assertEq(result, TickMath.getSqrtPriceAtTick(0));
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 2. Positive mean tick (price above 1:1)
    // ─────────────────────────────────────────────────────────────────────────

    function test_PositiveMeanTick_ExactDivision() public {
        // delta = 3600, window = 1800 → mean tick = 2 (exact, no rounding needed)
        int56 delta = int56(int32(WINDOW)) * 2; // 3600
        adapter.setObservations(0, delta);

        uint160 result = oracle.getReferenceSqrtPriceX96(dummyKey);
        assertEq(result, TickMath.getSqrtPriceAtTick(2));
    }

    function test_PositiveMeanTick_WithRemainder() public {
        // delta = 1801, window = 1800 → 1801 / 1800 = 1 remainder 1
        // positive remainder: floor = 1 (no downward adjustment)
        adapter.setObservations(0, 1801);

        uint160 result = oracle.getReferenceSqrtPriceX96(dummyKey);
        assertEq(result, TickMath.getSqrtPriceAtTick(1));
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 3. Negative mean tick (price below 1:1)
    // ─────────────────────────────────────────────────────────────────────────

    function test_NegativeMeanTick_ExactDivision() public {
        // delta = -3600, window = 1800 → mean tick = -2 (exact)
        adapter.setObservations(0, -3600);

        uint160 result = oracle.getReferenceSqrtPriceX96(dummyKey);
        assertEq(result, TickMath.getSqrtPriceAtTick(-2));
    }

    function test_NegativeMeanTick_FloorRounding() public {
        // delta = -1801, window = 1800 → -1801 / 1800 = -1 in Solidity (truncation toward zero)
        // but correct floor toward -inf = -2 (because remainder != 0)
        // This matches Uniswap's OracleLibrary:
        //   if (delta < 0 && (delta % window != 0)) arithmeticMeanTick--;
        adapter.setObservations(0, -1801);

        uint160 result = oracle.getReferenceSqrtPriceX96(dummyKey);
        assertEq(result, TickMath.getSqrtPriceAtTick(-2));
    }

    function test_NegativeMeanTick_ExactNegative_NoExtraFloor() public {
        // delta = -3600 exactly divisible → remainder 0 → no floor adjustment
        adapter.setObservations(0, -3600);

        uint160 result = oracle.getReferenceSqrtPriceX96(dummyKey);
        assertEq(result, TickMath.getSqrtPriceAtTick(-2));
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 4. Cumulative values that don't start at 0
    // ─────────────────────────────────────────────────────────────────────────

    function test_NonZeroBase_DeltaIsCorrect() public {
        // old = 10_000_000, new = 10_003_600 → delta = 3600, mean = 2
        adapter.setObservations(10_000_000, 10_003_600);

        uint160 result = oracle.getReferenceSqrtPriceX96(dummyKey);
        assertEq(result, TickMath.getSqrtPriceAtTick(2));
    }

    function test_NegativeCumulatives_DeltaIsCorrect() public {
        // old = -5_000_000, new = -4_996_400 → delta = 3600, mean = 2
        adapter.setObservations(-5_000_000, -4_996_400);

        uint160 result = oracle.getReferenceSqrtPriceX96(dummyKey);
        assertEq(result, TickMath.getSqrtPriceAtTick(2));
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 5. Fail-closed: adapter revert propagates
    // ─────────────────────────────────────────────────────────────────────────

    function test_AdapterRevert_PropagatesOut() public {
        // When the adapter reverts (e.g. TargetPredatesOldestObservation),
        // the oracle reverts too. The hook's try/catch in _settlePrice() catches
        // this and returns (spotX96, false), preventing curator payment.
        adapter.setRevert(true);

        vm.expectRevert();
        oracle.getReferenceSqrtPriceX96(dummyKey);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 6. Constructor guards
    // ─────────────────────────────────────────────────────────────────────────

    function test_Constructor_ZeroAddress_Reverts() public {
        vm.expectRevert(HighwaterV4TwapOracle.InvalidWindow.selector);
        new HighwaterV4TwapOracle(address(0), WINDOW);
    }

    function test_Constructor_WindowTooSmall_Reverts() public {
        vm.expectRevert(HighwaterV4TwapOracle.InvalidWindow.selector);
        new HighwaterV4TwapOracle(address(adapter), 299); // MIN is 300
    }

    function test_Constructor_WindowTooLarge_Reverts() public {
        vm.expectRevert(HighwaterV4TwapOracle.InvalidWindow.selector);
        new HighwaterV4TwapOracle(address(adapter), 7_201); // MAX is 7200
    }

    function test_Constructor_BoundaryValues_Succeed() public {
        // Exactly at the boundaries — should not revert.
        HighwaterV4TwapOracle minOracle = new HighwaterV4TwapOracle(address(adapter), 300);
        HighwaterV4TwapOracle maxOracle = new HighwaterV4TwapOracle(address(adapter), 7_200);
        assertEq(minOracle.twapWindow(), 300);
        assertEq(maxOracle.twapWindow(), 7_200);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 7. Fuzz: mean tick is always derivable and within TickMath bounds
    // ─────────────────────────────────────────────────────────────────────────

    function testFuzz_AlwaysReturnsValidSqrtPrice(int32 tickDelta) public {
        // Clamp delta to a range that fits int56 and produces a tick within [-887272, 887272].
        // The truncated oracle caps per-block delta at ~9116, so over a 1800s window the
        // maximum cumulative delta is 1800 * 9116 = 16,408,800 — well within int56.
        int56 delta = int56(bound(int256(tickDelta), -887272 * 1800, 887272 * 1800));
        adapter.setObservations(0, delta);

        // Must not revert.
        uint160 result = oracle.getReferenceSqrtPriceX96(dummyKey);

        // Result must be within TickMath's valid sqrtPrice range.
        assertGe(result, TickMath.MIN_SQRT_PRICE);
        assertLe(result, TickMath.MAX_SQRT_PRICE);
    }

    // ─────────────────────────────────────────────────────────────────────────
    // 8. PoolKey parameter is ignored (oracle is pair-agnostic at the adapter level)
    // ─────────────────────────────────────────────────────────────────────────

    function test_PoolKeyIgnored_SameResultForAnyKey() public {
        adapter.setObservations(0, 3600);

        PoolKey memory key2 = PoolKey({
            currency0: Currency.wrap(address(0xABC)),
            currency1: Currency.wrap(address(0xDEF)),
            fee: 500,
            tickSpacing: 10,
            hooks: IHooks(address(0))
        });

        uint160 r1 = oracle.getReferenceSqrtPriceX96(dummyKey);
        uint160 r2 = oracle.getReferenceSqrtPriceX96(key2);
        assertEq(r1, r2, "oracle must ignore PoolKey - reference pool is fixed at construction");
    }
}
