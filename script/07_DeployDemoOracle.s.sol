// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {console2} from "forge-std/console2.sol";
import {Script} from "forge-std/Script.sol";

import {HighwaterHook} from "../src/HighwaterHook.sol";
import {SpotPriceOracle} from "../test/utils/SpotPriceOracle.sol";

/// @notice TESTNET-ONLY demo oracle. Returns current pool spot, so it is manipulable and
///         must never be used in production. It only makes the Sepolia demo functional.
contract DeployDemoOracleScript is Script {
    function run() external {
        address hookAddress = vm.envAddress("HOOK_ADDRESS");
        require(hookAddress != address(0), "HOOK_ADDRESS required");
        address poolManager = 0x00B036B58a818B1BC34d502D3fE730Db729e62AC;

        vm.startBroadcast();
        SpotPriceOracle oracle = new SpotPriceOracle(IPoolManager(poolManager));
        HighwaterHook(payable(hookAddress)).setPriceOracle(address(oracle));
        vm.stopBroadcast();
        console2.log("DEMO_ORACLE", address(oracle));
    }
}
