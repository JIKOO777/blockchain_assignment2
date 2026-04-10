// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";

/**
 * @title ForkTest
 * @notice Fork tests against Ethereum mainnet.
 *
 *  Run with:
 *    forge test --match-contract ForkTest \
 *               --fork-url $MAINNET_RPC_URL \
 *               -vvv
 *
 *  Or set MAINNET_RPC_URL in .env and use:
 *    forge test --match-contract ForkTest -vvv
 *
 *  How vm.createSelectFork works
 *  ─────────────────────────────
 *  vm.createSelectFork(url)        → fork from latest block, activate it.
 *  vm.createSelectFork(url, block) → fork from a specific block number.
 *  vm.rollFork(block)              → roll the active fork to a different block
 *                                    without creating a new fork object.
 *  Multiple forks can exist simultaneously; vm.selectFork(forkId) switches
 *  the active fork.
 */
contract ForkTest is Test {
    // ── Mainnet contract addresses ────────────────────────────────────────────
    address constant USDC            = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
    address constant UNISWAP_V2_ROUTER = 0x7a250d5630B4cF539739dF2C5dAcb4c659F2488D;
    address constant WETH            = 0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2;
    address constant DAI             = 0x6B175474E89094C44Da98b954EedeAC495271d0F;

    // Minimal ERC-20 interface
    interface IERC20 {
        function totalSupply() external view returns (uint256);
        function balanceOf(address) external view returns (uint256);
        function approve(address, uint256) external returns (bool);
    }

    // Minimal Uniswap V2 Router interface
    interface IUniswapV2Router {
        function swapExactETHForTokens(
            uint256 amountOutMin,
            address[] calldata path,
            address to,
            uint256 deadline
        ) external payable returns (uint256[] memory amounts);

        function getAmountsOut(uint256 amountIn, address[] calldata path)
            external view returns (uint256[] memory amounts);
    }

    uint256 mainnetFork;

    function setUp() public {
        // Create a fork from the environment variable; skip if not set.
        string memory rpcUrl = vm.envOr("MAINNET_RPC_URL", string(""));
        if (bytes(rpcUrl).length == 0) {
            // Allow tests to be skipped gracefully in CI without a key
            return;
        }
        mainnetFork = vm.createSelectFork(rpcUrl);
    }

    // ─── USDC total supply ────────────────────────────────────────────────────

    /**
     * @dev Fork-TC-1: Read USDC total supply directly from the real contract.
     *      USDC has 6 decimals; total supply is consistently in the billions.
     */
    function test_fork_usdcTotalSupply() public {
        if (vm.envOr("MAINNET_RPC_URL", string("")).length == 0) return;

        uint256 supply = IERC20(USDC).totalSupply();
        // USDC supply (6 decimals) – sanity check: > 10 billion USDC
        assertGt(supply, 10_000_000_000e6, "USDC supply unexpectedly low");
        console2.log("USDC total supply (6 dec):", supply);
    }

    /**
     * @dev Fork-TC-2: Roll fork to a specific block and re-read supply.
     *      Demonstrates vm.rollFork usage.
     */
    function test_fork_rollFork_usdcSupplyAtBlock() public {
        if (vm.envOr("MAINNET_RPC_URL", string("")).length == 0) return;

        uint256 supplyLatest = IERC20(USDC).totalSupply();

        // Roll back ~1000 blocks
        uint256 targetBlock = block.number - 1000;
        vm.rollFork(targetBlock);

        uint256 supplyOld = IERC20(USDC).totalSupply();
        console2.log("Latest block supply :", supplyLatest);
        console2.log("Block -1000 supply  :", supplyOld);

        // Historically USDC supply has grown, so earlier block should be <= current
        assertLe(supplyOld, supplyLatest);
    }

    // ─── Uniswap V2 Swap Simulation ───────────────────────────────────────────

    /**
     * @dev Fork-TC-3: Simulate swapping 1 ETH for DAI on Uniswap V2.
     *      Uses vm.deal to fund a test address, then calls the real router.
     */
    function test_fork_uniswapV2_swapETHForDAI() public {
        if (vm.envOr("MAINNET_RPC_URL", string("")).length == 0) return;

        address trader = makeAddr("trader");
        vm.deal(trader, 10 ether);

        IUniswapV2Router router = IUniswapV2Router(UNISWAP_V2_ROUTER);
        address[] memory path = new address[](2);
        path[0] = WETH;
        path[1] = DAI;

        uint256 amountIn = 1 ether;
        uint256[] memory amountsExpected = router.getAmountsOut(amountIn, path);
        console2.log("Expected DAI out for 1 ETH:", amountsExpected[1]);

        uint256 daiBefore = IERC20(DAI).balanceOf(trader);

        vm.prank(trader);
        uint256[] memory amounts = router.swapExactETHForTokens{value: amountIn}(
            0,               // minAmountOut = 0 (test only; use slippage in prod)
            path,
            trader,
            block.timestamp + 60
        );

        uint256 daiAfter = IERC20(DAI).balanceOf(trader);
        assertGt(daiAfter, daiBefore, "No DAI received");
        assertEq(daiAfter - daiBefore, amounts[1]);
        console2.log("Actual DAI received  :", amounts[1]);
    }

    /**
     * @dev Fork-TC-4: getAmountsOut quote is consistent with swap result.
     */
    function test_fork_uniswapV2_quoteMatchesSwap() public {
        if (vm.envOr("MAINNET_RPC_URL", string("")).length == 0) return;

        address[] memory path = new address[](2);
        path[0] = WETH;
        path[1] = DAI;

        uint256 amountIn = 0.5 ether;
        uint256[] memory quoted = IUniswapV2Router(UNISWAP_V2_ROUTER).getAmountsOut(amountIn, path);

        address trader = makeAddr("trader2");
        vm.deal(trader, 1 ether);

        vm.prank(trader);
        uint256[] memory actual = IUniswapV2Router(UNISWAP_V2_ROUTER).swapExactETHForTokens{
            value: amountIn
        }(0, path, trader, block.timestamp + 60);

        // Quote and execution should match exactly (same block)
        assertEq(quoted[1], actual[1], "Quote != actual swap output");
    }
}
