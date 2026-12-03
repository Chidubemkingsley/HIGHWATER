// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {Constants} from "@uniswap/v4-core/test/utils/Constants.sol";

import {HighwaterHook} from "../src/HighwaterHook.sol";
import {HighwaterV4TwapOracle} from "../src/oracles/HighwaterV4TwapOracle.sol";
import {BaseTest} from "./utils/BaseTest.sol";
import {MockV3TruncatedAdapter} from "./utils/MockV3TruncatedAdapter.sol";

/// @notice Hook-level integration tests for the optional external TWAP fallback.
///
/// These tests wire a real `HighwaterV4TwapOracle` into `HighwaterHook` via
/// `setPriceOracle` and verify the three behaviours that matter operationally:
///   1. The external feed is used when the internal TWAP is unavailable.
///   2. A divergent external feed fails closed (`PriceUntrusted`, no epoch roll).
///   3. The internal TWAP takes precedence when it is available, even if the external
///      feed is wildly divergent.
contract HighwaterV4TwapOracleIntegrationTest is BaseTest {
    using CurrencyLibrary for Currency;

    Currency internal c0;
    Currency internal c1;
    address internal alice = makeAddr("aliceTwapIntegration");
    uint160 internal seed = 0xBEEF;

    uint32 internal constant EPOCH = 300;
    uint32 internal constant TWAP_WINDOW = 1_800;

    MockV3TruncatedAdapter internal adapter;
    HighwaterV4TwapOracle internal externalOracle;

    function setUp() public {
        deployArtifactsAndLabel();
        (c0, c1) = deployCurrencyPair();

        adapter = new MockV3TruncatedAdapter();
        externalOracle = new HighwaterV4TwapOracle(address(adapter), TWAP_WINDOW);

        MockERC20(Currency.unwrap(c0)).mint(alice, 1_000_000e18);
        MockERC20(Currency.unwrap(c1)).mint(alice, 1_000_000e18);
    }

    function _deploy() internal returns (HighwaterHook h, PoolKey memory k) {
        uint160 flags = uint160(
            Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
                | Hooks.BEFORE_SWAP_FLAG | uint256(uint160(seed) << 144)
        );
        seed++;

        bytes memory ctor = abi.encode(poolManager, address(this), address(this), EPOCH, uint16(2000), true);
        deployCodeTo("HighwaterHook.sol:HighwaterHook", ctor, address(flags));
        h = HighwaterHook(payable(address(flags)));

        k = PoolKey(c0, c1, 3000, 60, IHooks(address(h)));
        poolManager.initialize(k, Constants.SQRT_PRICE_1_1);
    }

    function _deposit(HighwaterHook h) internal {
        vm.startPrank(alice);
        MockERC20(Currency.unwrap(c0)).approve(address(h), type(uint256).max);
        MockERC20(Currency.unwrap(c1)).approve(address(h), type(uint256).max);
        h.deposit(100e18, 100e18, 0);
        vm.stopPrank();
    }

    function _swap(PoolKey memory k, uint256 amount) internal {
        MockERC20(Currency.unwrap(c0)).mint(address(this), amount);
        MockERC20(Currency.unwrap(c0)).approve(address(swapRouter), amount);
        swapRouter.swapExactTokensForTokens({
            amountIn: amount,
            amountOutMin: 0,
            zeroForOne: true,
            poolKey: k,
            hookData: "",
            receiver: address(this),
            deadline: block.timestamp + 1
        });
    }

    /// @dev Fallback liveness: no internal observations inside the window, but the
    ///      external feed is available and agrees with spot. Settlement must succeed.
    function test_ExternalTwapUsedWhenInternalTwapUnavailable() public {
        (HighwaterHook h,) = _deploy();
        h.setPriceOracle(address(externalOracle));
        h.setOracleWindowSeconds(30);
        _deposit(h);

        // Mean tick 0 -> sqrtPrice 2^96, matching the 1:1 spot price.
        adapter.setObservations(0, 0);
        vm.warp(block.timestamp + EPOCH + 60);

        assertEq(h.referenceSqrtPriceX96(), 0, "internal TWAP should be unavailable");
        (uint256 fee, uint256 curatorShares) = h.settleEpoch();
        assertEq(fee, 0, "flat epoch should not pay a fee");
        assertEq(curatorShares, 0);
    }

    /// @dev Fail-closed: external fallback is available but wildly divergent from spot.
    ///      Settlement must revert without rolling the epoch.
    function test_ExternalTwapDivergenceFailsClosed() public {
        (HighwaterHook h,) = _deploy();
        h.setPriceOracle(address(externalOracle));
        h.setOracleWindowSeconds(30);
        _deposit(h);

        // Mean tick 100_000 is far outside the 5% spot-deviation band.
        adapter.setObservations(0, int56(int32(TWAP_WINDOW)) * int56(100_000));
        vm.warp(block.timestamp + EPOCH + 60);

        assertEq(h.referenceSqrtPriceX96(), 0, "internal TWAP should be unavailable");
        uint256 epochBefore = h.epochId();
        vm.expectRevert(HighwaterHook.PriceUntrusted.selector);
        h.settleEpoch();
        assertEq(h.epochId(), epochBefore, "untrusted settle must not roll the epoch");
    }

    /// @dev Precedence: once the internal TWAP has two observations, the external feed
    ///      is never consulted. A divergent external price must not block settlement.
    function test_InternalTwapTakesPrecedenceOverExternal() public {
        (HighwaterHook h, PoolKey memory k) = _deploy();
        h.setPriceOracle(address(externalOracle));
        h.setOracleWindowSeconds(3_600);
        _deposit(h);

        _swap(k, 1e14);
        vm.warp(block.timestamp + 60);
        _swap(k, 1e14);
        vm.warp(block.timestamp + EPOCH);

        assertGt(h.referenceSqrtPriceX96(), 0, "internal TWAP should be populated");

        // If the hook consulted this feed, settlement would revert PriceUntrusted.
        adapter.setObservations(0, int56(int32(TWAP_WINDOW)) * int56(100_000));
        h.settleEpoch();
    }
}
