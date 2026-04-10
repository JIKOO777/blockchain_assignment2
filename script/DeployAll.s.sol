// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Script.sol";
import "../src/MockERC20.sol";
import "../src/AMM.sol";
import "../src/LendingPool.sol";

contract DeployAll is Script {
    function run() external {
        uint256 deployerKey = vm.envUint("PRIVATE_KEY");
        address deployer    = vm.addr(deployerKey);

        vm.startBroadcast(deployerKey);

        // Deploy token pair
        MockERC20 tokenA = new MockERC20("Token Alpha", "ALPHA", 18);
        MockERC20 tokenB = new MockERC20("Token Beta",  "BETA",  18);

        // Deploy AMM
        AMM amm = new AMM(address(tokenA), address(tokenB));

        // Deploy LendingPool (uses tokenA as collateral asset)
        LendingPool lendingPool = new LendingPool(address(tokenA));

        // Seed deployer with initial tokens
        tokenA.mint(deployer, 1_000_000e18);
        tokenB.mint(deployer, 1_000_000e18);

        vm.stopBroadcast();

        // Log addresses
        console2.log("=== Deployment Addresses ===");
        console2.log("TokenA      :", address(tokenA));
        console2.log("TokenB      :", address(tokenB));
        console2.log("AMM         :", address(amm));
        console2.log("LP Token    :", address(amm.lpToken()));
        console2.log("LendingPool :", address(lendingPool));
    }
}
