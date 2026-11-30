// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Constants} from "@uniswap/v4-core/test/utils/Constants.sol";

import {BaseScript} from "./base/BaseScript.sol";
import {HighwaterHook} from "../src/HighwaterHook.sol";

/// @notice Initialize the hooked pool and seed the vault through `deposit()`.
///         PositionManager cannot be used: the hook gates liquidity to itself.
contract InitializeAndDepositScript is BaseScript {
    function run() external {
        require(address(hookContract) != address(0), "HOOK_ADDRESS is required");
        uint256 amount0 = vm.envOr("SEED_AMOUNT0", uint256(1e18));
        uint256 amount1 = vm.envOr("SEED_AMOUNT1", uint256(1e18));

        PoolKey memory key = PoolKey(currency0, currency1, 3000, 60, hookContract);

        vm.startBroadcast();
        poolManager.initialize(key, Constants.SQRT_PRICE_1_1);
        token0.approve(address(hookContract), type(uint256).max);
        token1.approve(address(hookContract), type(uint256).max);
        (uint256 shares,,) = HighwaterHook(payable(address(hookContract))).deposit(amount0, amount1, 0);
        require(shares > 0, "seed produced no shares");
        vm.stopBroadcast();
    }
}
