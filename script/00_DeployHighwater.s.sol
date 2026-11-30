// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {HookMiner} from "@uniswap/v4-periphery/src/utils/HookMiner.sol";
import {console2} from "forge-std/console2.sol";

import {BaseScript} from "./base/BaseScript.sol";
import {HighwaterHook} from "../src/HighwaterHook.sol";

/// @notice Mines a CREATE2 salt for HIGHWATER permissions and deploys the hook.
contract DeployHighwaterScript is BaseScript {
    function run() public {
        uint160 flags = uint160(
            Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
        );

        address owner_ = getDeployer();
        address curator_ = vm.envOr("CURATOR", owner_);
        uint32 epochDuration = uint32(vm.envOr("EPOCH_DURATION", uint256(1 days)));
        uint16 feeBps = uint16(vm.envOr("PERFORMANCE_FEE_BPS", uint256(2000)));
        bool numeraireIsToken1 = vm.envOr("NUMERAIRE_IS_TOKEN1", true);
        address priceOracle = vm.envOr("PRICE_ORACLE", address(0));

        bytes memory constructorArgs =
            abi.encode(poolManager, owner_, curator_, epochDuration, feeBps, numeraireIsToken1);

        (address hookAddress, bytes32 salt) =
            HookMiner.find(CREATE2_FACTORY, flags, type(HighwaterHook).creationCode, constructorArgs);
        console2.log("flags", uint256(flags));
        console2.log("CREATE2_FACTORY", CREATE2_FACTORY);
        console2.log("mined hookAddress", hookAddress);
        console2.log("salt", uint256(salt));
        console2.logBytes32(keccak256(abi.encodePacked(type(HighwaterHook).creationCode, constructorArgs)));

        bytes memory initCode = abi.encodePacked(type(HighwaterHook).creationCode, constructorArgs);

        vm.startBroadcast();
        // Call the canonical CREATE2 proxy directly. Forge's `new {salt}` may use a
        // different deployer; raw calldata is salt || initCode for this proxy.
        (bool ok,) = CREATE2_FACTORY.call(abi.encodePacked(salt, initCode));
        require(ok, "DeployHighwater: CREATE2 factory call failed");
        vm.stopBroadcast();

        HighwaterHook hook = HighwaterHook(payable(hookAddress));
        require(address(hook).code.length > 0, "DeployHighwater: no code at mined address");

        if (priceOracle != address(0)) {
            vm.startBroadcast();
            hook.setPriceOracle(priceOracle);
            vm.stopBroadcast();
        }

        require(address(hook) == hookAddress, "DeployHighwater: Hook Address Mismatch");
    }
}
