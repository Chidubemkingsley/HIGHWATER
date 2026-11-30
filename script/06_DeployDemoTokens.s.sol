// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {console2} from "forge-std/console2.sol";
import {Script} from "forge-std/Script.sol";

/// @notice TESTNET-ONLY demo tokens. Not a production asset list.
contract DeployDemoTokensScript is Script {
    function run() external {
        vm.startBroadcast();
        MockERC20 token0 = new MockERC20("Demo Token0", "DT0", 18);
        MockERC20 token1 = new MockERC20("Demo Token1", "DT1", 18);
        token0.mint(msg.sender, 1_000_000 ether);
        token1.mint(msg.sender, 1_000_000 ether);
        vm.stopBroadcast();
        console2.log("DEMO_TOKEN0", address(token0));
        console2.log("DEMO_TOKEN1", address(token1));
    }
}
