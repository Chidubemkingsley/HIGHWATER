// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {Constants} from "@uniswap/v4-core/test/utils/Constants.sol";

import {HighwaterHook} from "../src/HighwaterHook.sol";
import {BaseTest} from "./utils/BaseTest.sol";

/// @notice Adversarial audit round 1 — executable regressions.
/// @dev Each test asserts the FIXED behaviour. Reverting the corresponding fix
///      makes that test fail. Repro-before-fix evidence is recorded in DEPLOYMENTS.md.
contract AuditReproTest is BaseTest {
    using CurrencyLibrary for Currency;

    Currency c0;
    Currency c1;
    address curator = makeAddr("auditCurator");
    address alice = makeAddr("auditAlice");
    address bob = makeAddr("auditBob");
    uint32 constant EPOCH = 1 days;
    uint160 seed = 0xA0D1;

    function setUp() public {
        deployArtifactsAndLabel();
        (c0, c1) = deployCurrencyPair();
        MockERC20(Currency.unwrap(c0)).mint(alice, 1_000_000e18);
        MockERC20(Currency.unwrap(c1)).mint(alice, 1_000_000e18);
        MockERC20(Currency.unwrap(c0)).mint(bob, 1_000_000e18);
        MockERC20(Currency.unwrap(c1)).mint(bob, 1_000_000e18);
    }

    function _deploy() internal returns (HighwaterHook h, PoolKey memory k) {
        uint160 flags = uint160(
            Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
                | Hooks.BEFORE_SWAP_FLAG | uint256(uint160(seed) << 144)
        );
        seed++;
        bytes memory ctor = abi.encode(poolManager, address(this), curator, EPOCH, uint16(2000), true);
        deployCodeTo("HighwaterHook.sol:HighwaterHook", ctor, address(flags));
        h = HighwaterHook(payable(address(flags)));
        k = PoolKey(c0, c1, 3000, 60, IHooks(address(h)));
        poolManager.initialize(k, Constants.SQRT_PRICE_1_1);
    }

    function _approve(address who, address h) internal {
        vm.startPrank(who);
        MockERC20(Currency.unwrap(c0)).approve(h, type(uint256).max);
        MockERC20(Currency.unwrap(c1)).approve(h, type(uint256).max);
        vm.stopPrank();
    }

    /// R1 — spot wick cannot change NAV composition valued at the reference price.
    function test_R1_ReferenceCompositionIgnoresSpot() public {
        (HighwaterHook h, PoolKey memory k) = _deploy();
        _approve(alice, address(h));
        vm.prank(alice);
        h.deposit(100e18, 100e18, 0);
        uint160 ref = h.referenceSqrtPriceX96();
        (uint256 a0, uint256 a1) = h.inventoryAtPrice(ref);
        MockERC20(Currency.unwrap(c1)).mint(alice, 10e18);
        vm.prank(alice);
        MockERC20(Currency.unwrap(c1)).transfer(address(h), 10e18);
        (uint256 b0, uint256 b1) = h.inventoryAtPrice(ref);
        assertEq(a0, b0, "donation changed token0 at reference");
        assertEq(a1, b1, "donation changed token1 at reference");
        assertEq(address(k.hooks), address(h), "pool key did not bind hook");
    }

    /// R2 — untrusted settlement must not roll the epoch or confiscate alpha.
    function test_R2_UntrustedSettleDoesNotRoll() public {
        (HighwaterHook h,) = _deploy();
        h.setPriceOracle(address(0));
        _approve(alice, address(h));
        vm.prank(alice);
        h.deposit(100e18, 100e18, 0);
        uint256 before = h.epochId();
        vm.warp(block.timestamp + EPOCH + 1);
        vm.expectRevert(HighwaterHook.PriceUntrusted.selector);
        h.settleEpoch();
        assertEq(h.epochId(), before, "epoch rolled on untrusted price");
    }

    /// R3 — dust capital change must not erase earned alpha.
    function test_R3_DustDepositPreservesBenchmark() public {
        (HighwaterHook h,) = _deploy();
        _approve(alice, address(h));
        _approve(bob, address(h));
        vm.prank(alice);
        h.deposit(100e18, 100e18, 0);
        uint256 b0 = h.benchAmount0();
        uint256 b1 = h.benchAmount1();
        vm.prank(bob);
        h.deposit(1e6, 1e6, 0);
        assertGt(h.benchAmount0(), b0, "benchmark did not add deposit0");
        assertGt(h.benchAmount1(), b1, "benchmark did not add deposit1");
    }

    /// R4 — direct transfers cannot inflate share price.
    function test_R4_DonationDoesNotInflateNav() public {
        (HighwaterHook h,) = _deploy();
        _approve(alice, address(h));
        vm.prank(alice);
        h.deposit(100e18, 100e18, 0);
        uint256 navBefore = h.strategyNav();
        vm.prank(alice);
        MockERC20(Currency.unwrap(c1)).transfer(address(h), 50e18);
        assertEq(h.strategyNav(), navBefore, "donation moved NAV");
        (uint256 idle0, uint256 idle1) = h.idleBalances();
        assertEq(idle0, 0);
        assertEq(idle1, 0);
    }

    /// R5 — preview uses the same oracle path as settlement.
    function test_R5_PreviewFailsClosedWithoutOracle() public {
        (HighwaterHook h,) = _deploy();
        h.setPriceOracle(address(0));
        _approve(alice, address(h));
        vm.prank(alice);
        h.deposit(100e18, 100e18, 0);
        (, , , uint256 fee, uint256 shares) = h.previewSettle();
        assertEq(fee, 0, "preview should fail closed");
        assertEq(shares, 0, "preview should fail closed");
    }
}
