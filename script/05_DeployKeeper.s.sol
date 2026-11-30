// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {BaseScript} from "./base/BaseScript.sol";
import {HighwaterHook} from "../src/HighwaterHook.sol";
import {HighwaterKeeper} from "../src/HighwaterKeeper.sol";

/// @notice Deploy HighwaterKeeper and register it on the hook.
contract DeployKeeperScript is BaseScript {
    function run() external {
        require(address(hookContract) != address(0), "HOOK_ADDRESS is required");
        uint24 halfWidth = uint24(vm.envOr("HALF_WIDTH", uint256(10)));

        vm.startBroadcast();
        HighwaterKeeper keeper = new HighwaterKeeper(HighwaterHook(payable(address(hookContract))), halfWidth);
        HighwaterHook(payable(address(hookContract))).setKeeper(address(keeper));
        vm.stopBroadcast();
    }
}
