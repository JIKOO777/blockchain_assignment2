// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/AMM.sol";
import "../src/MockERC20.sol";
import "../src/LPToken.sol";

/**
 * @title AMMTest
 * @notice Comprehensive test suite for the constant-product AMM.
 *         Covers: liquidity management, swap correctness, k-invariant,
 *         slippage protection, edge cases, and fuzz testing.
 */
contract AMMTest is Test {
    AMM       amm;
    MockERC20 tokenA;
    MockERC20 tokenB;
    LPToken   lp;

    address alice = makeAddr("alice");
    address bob   = makeAddr("bob");
    address carol = makeAddr("carol");

    uint256 constant INITIAL_A = 100_000e18;
    uint256 constant INITIAL_B = 200_000e18; // 1A = 2B initial price

    function setUp() public {
        tokenA = new MockERC20("Token A", "TKA", 18);
        tokenB = new MockERC20("Token B", "TKB", 18);
        amm    = new AMM(address(tokenA), address(tokenB));
        lp     = amm.lpToken();

        // Fund actors
        tokenA.mint(alice, 1_000_000e18);
        tokenB.mint(alice, 2_000_000e18);
        tokenA.mint(bob,   500_000e18);
        tokenB.mint(bob,   1_000_000e18);
        tokenA.mint(carol, 500_000e18);
        tokenB.mint(carol, 1_000_000e18);

        // Pre-approve AMM
        vm.startPrank(alice);
        tokenA.approve(address(amm), type(uint256).max);
        tokenB.approve(address(amm), type(uint256).max);
        lp.approve(address(amm), type(uint256).max);
        vm.stopPrank();

        vm.startPrank(bob);
        tokenA.approve(address(amm), type(uint256).max);
        tokenB.approve(address(amm), type(uint256).max);
        lp.approve(address(amm), type(uint256).max);
        vm.stopPrank();

        vm.startPrank(carol);
        tokenA.approve(address(amm), type(uint256).max);
        tokenB.approve(address(amm), type(uint256).max);
        lp.approve(address(amm), type(uint256).max);
        vm.stopPrank();
    }

    // ─── Helper ───────────────────────────────────────────────────────────────

    /// @dev Seed pool with INITIAL_A / INITIAL_B from alice.
    function _seedPool() internal {
        vm.prank(alice);
        amm.addLiquidity(INITIAL_A, INITIAL_B, 0);
    }

    /// @dev Compute k = rA * rB.
    function _k() internal view returns (uint256) {
        (uint256 rA, uint256 rB,) = amm.getReserves();
        return rA * rB;
    }

    // ─── Add Liquidity ────────────────────────────────────────────────────────

    /// TC-AM-1: First provider receives LP tokens = sqrt(a*b).
    function test_addLiquidity_firstProvider() public {
        vm.prank(alice);
        uint256 lpMinted = amm.addLiquidity(INITIAL_A, INITIAL_B, 0);

        uint256 expectedLP = _sqrt(INITIAL_A * INITIAL_B);
        assertEq(lpMinted, expectedLP);
        assertEq(lp.balanceOf(alice), expectedLP);
        assertEq(amm.reserveA(), INITIAL_A);
        assertEq(amm.reserveB(), INITIAL_B);
    }

    /// TC-AM-2: Subsequent provider receives LP proportional to pool share.
    function test_addLiquidity_subsequentProvider() public {
        _seedPool();
        uint256 lpBefore = lp.totalSupply();

        // Bob deposits same ratio
        vm.prank(bob);
        uint256 lpBob = amm.addLiquidity(INITIAL_A, INITIAL_B, 0);

        // Bob should receive ~same amount as alice (deposited same ratio & amounts)
        assertApproxEqRel(lpBob, lpBefore, 0.001e18); // within 0.1 %
    }

    /// TC-AM-3: Reserves increase after liquidity add.
    function test_addLiquidity_reservesIncrease() public {
        _seedPool();
        (uint256 rA0, uint256 rB0,) = amm.getReserves();

        vm.prank(bob);
        amm.addLiquidity(50_000e18, 100_000e18, 0);

        assertGt(amm.reserveA(), rA0);
        assertGt(amm.reserveB(), rB0);
    }

    /// TC-AM-4: Zero amount reverts.
    function test_addLiquidity_revertZeroAmount() public {
        vm.prank(alice);
        vm.expectRevert(AMM.ZeroAmount.selector);
        amm.addLiquidity(0, INITIAL_B, 0);
    }

    // ─── Remove Liquidity ─────────────────────────────────────────────────────

    /// TC-AM-5: Remove full liquidity returns all tokens.
    function test_removeLiquidity_full() public {
        vm.prank(alice);
        uint256 lpMinted = amm.addLiquidity(INITIAL_A, INITIAL_B, 0);

        uint256 aliceA0 = tokenA.balanceOf(alice);
        uint256 aliceB0 = tokenB.balanceOf(alice);

        vm.prank(alice);
        (uint256 retA, uint256 retB) = amm.removeLiquidity(lpMinted, 0, 0);

        assertEq(tokenA.balanceOf(alice), aliceA0 + retA);
        assertEq(tokenB.balanceOf(alice), aliceB0 + retB);
        assertEq(lp.balanceOf(alice), 0);
        assertEq(amm.reserveA(), 0);
        assertEq(amm.reserveB(), 0);
    }

    /// TC-AM-6: Partial liquidity removal.
    function test_removeLiquidity_partial() public {
        vm.prank(alice);
        uint256 lpMinted = amm.addLiquidity(INITIAL_A, INITIAL_B, 0);

        vm.prank(alice);
        amm.removeLiquidity(lpMinted / 2, 0, 0);

        assertApproxEqRel(amm.reserveA(), INITIAL_A / 2, 0.001e18);
        assertApproxEqRel(amm.reserveB(), INITIAL_B / 2, 0.001e18);
    }

    /// TC-AM-7: Remove zero reverts.
    function test_removeLiquidity_revertZero() public {
        _seedPool();
        vm.prank(alice);
        vm.expectRevert(AMM.ZeroAmount.selector);
        amm.removeLiquidity(0, 0, 0);
    }

    // ─── Swap ─────────────────────────────────────────────────────────────────

    /// TC-AM-8: Swap tokenA → tokenB returns correct amount.
    function test_swap_AtoB() public {
        _seedPool();

        uint256 amountIn = 1000e18;
        uint256 expectedOut = amm.getAmountOut(amountIn, INITIAL_A, INITIAL_B);

        uint256 bobB0 = tokenB.balanceOf(bob);

        vm.prank(bob);
        uint256 amountOut = amm.swap(address(tokenA), amountIn, 0);

        assertEq(amountOut, expectedOut);
        assertEq(tokenB.balanceOf(bob), bobB0 + amountOut);
    }

    /// TC-AM-9: Swap tokenB → tokenA (reverse direction).
    function test_swap_BtoA() public {
        _seedPool();

        uint256 amountIn    = 2000e18;
        uint256 expectedOut = amm.getAmountOut(amountIn, INITIAL_B, INITIAL_A);

        uint256 bobA0 = tokenA.balanceOf(bob);

        vm.prank(bob);
        uint256 amountOut = amm.swap(address(tokenB), amountIn, 0);

        assertEq(amountOut, expectedOut);
        assertEq(tokenA.balanceOf(bob), bobA0 + amountOut);
    }

    /// TC-AM-10: k never decreases after swap (fee stays in pool).
    function test_swap_kNeverDecreases() public {
        _seedPool();
        uint256 kBefore = _k();

        vm.prank(bob);
        amm.swap(address(tokenA), 5000e18, 0);

        assertGe(_k(), kBefore, "k decreased after swap");
    }

    /// TC-AM-11: Slippage protection – swap reverts when output below minAmountOut.
    function test_swap_revertSlippage() public {
        _seedPool();

        uint256 amountIn    = 1000e18;
        uint256 expectedOut = amm.getAmountOut(amountIn, INITIAL_A, INITIAL_B);

        vm.prank(bob);
        vm.expectRevert(AMM.InsufficientOutput.selector);
        amm.swap(address(tokenA), amountIn, expectedOut + 1); // demand more than possible
    }

    /// TC-AM-12: Invalid token address reverts.
    function test_swap_revertInvalidToken() public {
        _seedPool();
        vm.prank(bob);
        vm.expectRevert(AMM.InvalidToken.selector);
        amm.swap(address(0xdead), 100e18, 0);
    }

    /// TC-AM-13: Zero amount swap reverts.
    function test_swap_revertZeroAmount() public {
        _seedPool();
        vm.prank(bob);
        vm.expectRevert(AMM.ZeroAmount.selector);
        amm.swap(address(tokenA), 0, 0);
    }

    /// TC-AM-14: Large swap causes high price impact (output < proportional share).
    function test_swap_largePriceImpact() public {
        _seedPool();

        // Swap 50 % of reserveA – should get significantly less than 50 % of reserveB
        uint256 amountIn = INITIAL_A / 2;
        uint256 out      = amm.getAmountOut(amountIn, INITIAL_A, INITIAL_B);

        // Without price impact: out ≈ INITIAL_B / 2 = 100_000e18
        // With constant-product formula + fee, out << 100_000e18
        assertLt(out, (INITIAL_B * 45) / 100, "Price impact not reflected");
    }

    /// TC-AM-15: Multiple providers then swap – LP withdrawals are fair.
    function test_multiProvider_fairWithdrawal() public {
        vm.prank(alice);
        uint256 lpAlice = amm.addLiquidity(INITIAL_A, INITIAL_B, 0);

        vm.prank(bob);
        uint256 lpBob = amm.addLiquidity(INITIAL_A, INITIAL_B, 0);

        // Carol swaps – generates fees that accrue to pool
        vm.prank(carol);
        amm.swap(address(tokenA), 10_000e18, 0);

        // Both withdraw their LP; they should get roughly equal amounts
        uint256 aliceA0 = tokenA.balanceOf(alice);
        vm.prank(alice);
        (uint256 aA,) = amm.removeLiquidity(lpAlice, 0, 0);

        uint256 bobA0 = tokenA.balanceOf(bob);
        vm.prank(bob);
        (uint256 bA,) = amm.removeLiquidity(lpBob, 0, 0);

        assertApproxEqRel(aA, bA, 0.001e18, "Withdrawal amounts differ too much");
        assertGt(tokenA.balanceOf(alice), aliceA0); // alice got tokens back
        assertGt(tokenA.balanceOf(bob), bobA0);
    }

    // ─── Fuzz Test ────────────────────────────────────────────────────────────

    /**
     * @dev Fuzz: swap any bounded input; verify k never decreases and output > 0.
     */
    function testFuzz_swap_kInvariant(uint256 amountIn) public {
        _seedPool();

        // Bound: don't drain pool (keep some liquidity)
        amountIn = bound(amountIn, 1, INITIAL_A / 10);
        uint256 kBefore = _k();

        vm.prank(bob);
        uint256 out = amm.swap(address(tokenA), amountIn, 0);

        assertGt(out, 0, "Output was zero");
        assertGe(_k(), kBefore, "k decreased");
    }

    // ─── Internal Helper ──────────────────────────────────────────────────────

    function _sqrt(uint256 y) internal pure returns (uint256 z) {
        if (y > 3) {
            z = y;
            uint256 x = y / 2 + 1;
            while (x < z) { z = x; x = (y / x + x) / 2; }
        } else if (y != 0) {
            z = 1;
        }
    }
}
