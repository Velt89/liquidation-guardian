// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console } from "forge-std/Script.sol";
import { Monitor } from "../src/Monitor.sol";
import { ReactiveGuardian } from "../src/ReactiveGuardian.sol";
import { Rescuer } from "../src/Rescuer.sol";
import { MockUSDC, MockPool } from "../test/mocks/MockAave.sol";
import { MockCallbackProxy, MockSystem } from "../test/mocks/MockSystem.sol";

/// @notice LOCAL-ONLY deployment rehearsal (simulation, no broadcast).
/// Measures real CREATE gas and proves the wiring order. Nothing is sent
/// to any chain: `forge script` without --broadcast only simulates.
/// NEVER point this at a live network: the mocks are not Aave, the proxy is
/// not the Reactive proxy, and the deployer key is anvil's public test key.
/// (On anvil the SYSTEM address has no code, so this rehearsal etches OUR
/// mock system contract there first — otherwise the Guardian's constructor
/// subscribe() reverts, because solc reverts high-level calls to an address
/// with no code. On Lasna the real system contract exists, so no etch is
/// needed there.)
contract DeployLocal is Script {
    function run() external {
        // In simulation the script contract executes the CREATEs, so the
        // owner tx (setRescuer) is simulated with a prank of the owner.
        // On live networks the owner is the Tzer0 wallet and calls
        // setRescuer() itself in its own transaction.
        address deployer = msg.sender;

        MockUSDC usdc = new MockUSDC();
        MockPool pool = new MockPool(usdc);
        Monitor monitor = new Monitor(address(pool));
        // The Guardian's constructor calls SYSTEM.subscribe(); solc reverts
        // high-level calls to an address with no code, so etch OUR mock
        // system contract at the SYSTEM address first (local only).
        MockSystem mockSystem = new MockSystem();
        address systemAddr = 0x8888888888888888888888888888888888888888;
        vm.etch(systemAddr, address(mockSystem).code);
        ReactiveGuardian guardian = new ReactiveGuardian{ value: 0.1 ether }(address(monitor), deployer);
        MockCallbackProxy proxy = new MockCallbackProxy();
        Rescuer rescuer = new Rescuer{ value: 0.01 ether }(
            address(proxy), address(guardian), address(pool), address(usdc), deployer
        );
        vm.prank(deployer);
        guardian.setRescuer(address(rescuer));
        usdc.mint(address(rescuer), 10_000_000); // 10 USDC reserve
        // Primary funding route (depositTo reserves), as in the live plan:
        // the payable-constructor balance above is only the fallback.
        mockSystem.depositTo{ value: 0.05 ether }(address(guardian));
        proxy.depositTo{ value: 0.005 ether }(address(rescuer));
        console.log("Guardian reserves:", mockSystem.reserves(address(guardian)));
        console.log("Rescuer reserves:", proxy.reserves(address(rescuer)));

        console.log("MockUSDC:", address(usdc));
        console.log("MockPool:", address(pool));
        console.log("Monitor:", address(monitor));
        console.log("ReactiveGuardian:", address(guardian));
        console.log("MockCallbackProxy:", address(proxy));
        console.log("Rescuer:", address(rescuer));
        console.log("deployer:", deployer);
    }
}
