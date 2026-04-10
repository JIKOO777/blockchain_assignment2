// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/LendingPool.sol";
import "../src/MockERC20.sol";

/**
 * @title LendingPoolTest
 * @notice Test suite for the LendingPool contract.
 *         Covers: deposit/withdraw, borrow/repay, interest accrual,
 *         liquidation, health factor, and edge cases.
 */
contract LendingPoolTest is Test {
    LendingPool pool;
    MockERC20   asset;

    address alice = makeAddr("alice");
    address bob   = makeAddr("bob");
    address carol = makeAddr("carol"); // liquidator

    uint256 constant DEPOSIT  = 10_000e18;
    uint256 constant BORROW   = 7_000e18;  // 70 % LTV – within limit

    function setUp() public {
        asset = new MockERC20("USDC Mock", "mUSDC", 18);
        pool  = new LendingPool(address(asset));

        // Fund actors
        asset.mint(alice, 100_000e18);
        asset.mint(bob,   100_000e18);
        asset.mint(carol, 100_000e18);

        // Fund pool with some liquidity so borrows can go through
        asset.mint(address(pool), 1_000_000e18);

        // Approvals
        vm.prank(alice); asset.approve(address(pool), type(uint256).max);
        vm.prank(bob);   asset.approve(address(pool), type(uint256).max);
        vm.prank(carol); asset.approve(address(pool), type(uint256).max);
    }

    // ─── Deposit ──────────────────────────────────────────────────────────────

    /// TC-LP-1: Deposit records collateral correctly.
    function test_deposit_basic() public {
        vm.prank(alice);
        pool.deposit(DEPOSIT);

        (uint256 deposited,,, ) = pool.positions(alice);
        assertEq(deposited, DEPOSIT);
        assertEq(asset.balanceOf(alice), 100_000e18 - DEPOSIT);
    }

    /// TC-LP-2: Deposit zero reverts.
    function test_deposit_revertZero() public {
        vm.prank(alice);
        vm.expectRevert(LendingPool.ZeroAmount.selector);
        pool.deposit(0);
    }

    // ─── Withdraw ─────────────────────────────────────────────────────────────

    /// TC-LP-3: Withdraw without debt succeeds.
    function test_withdraw_noDebt() public {
        vm.startPrank(alice);
        pool.deposit(DEPOSIT);
        pool.withdraw(DEPOSIT);
        vm.stopPrank();

        (uint256 deposited,,,) = pool.positions(alice);
        assertEq(deposited, 0);
    }

    /// TC-LP-4: Withdraw while undercollateralised reverts.
    function test_withdraw_revertHealthFactor() public {
        vm.startPrank(alice);
        pool.deposit(DEPOSIT);
        pool.borrow(BORROW);
        vm.expectRevert(LendingPool.HealthFactorTooLow.selector);
        pool.withdraw(DEPOSIT); // would make HF < 1
        vm.stopPrank();
    }

    // ─── Borrow ───────────────────────────────────────────────────────────────

    /// TC-LP-5: Borrow within LTV succeeds.
    function test_borrow_withinLTV() public {
        vm.startPrank(alice);
        pool.deposit(DEPOSIT);
        pool.borrow(BORROW); // 70 % of 10_000 = 7_000
        vm.stopPrank();

        (, uint256 borrowed,,) = pool.positions(alice);
        assertEq(borrowed, BORROW);
    }

    /// TC-LP-6: Borrow exceeding LTV reverts.
    function test_borrow_revertExceedsLTV() public {
        vm.startPrank(alice);
        pool.deposit(DEPOSIT);
        vm.expectRevert(LendingPool.ExceedsLTV.selector);
        pool.borrow(8_000e18); // 80 % > 75 %
        vm.stopPrank();
    }

    /// TC-LP-7: Borrow with zero collateral reverts.
    function test_borrow_revertNoCollateral() public {
        vm.prank(alice);
        vm.expectRevert(LendingPool.InsufficientCollateral.selector);
        pool.borrow(1e18);
    }

    // ─── Repay ────────────────────────────────────────────────────────────────

    /// TC-LP-8: Full repayment clears debt.
    function test_repay_full() public {
        vm.startPrank(alice);
        pool.deposit(DEPOSIT);
        pool.borrow(BORROW);

        // Mint extra to cover interest
        asset.mint(alice, 100e18);
        asset.approve(address(pool), type(uint256).max);

        pool.repay(BORROW + 100e18); // overpay – capped internally
        vm.stopPrank();

        (, uint256 borrowed,, uint256 interest) = pool.positions(alice);
        assertEq(borrowed, 0);
        assertEq(interest, 0);
    }

    /// TC-LP-9: Partial repayment reduces debt.
    function test_repay_partial() public {
        vm.startPrank(alice);
        pool.deposit(DEPOSIT);
        pool.borrow(BORROW);
        pool.repay(2_000e18);
        vm.stopPrank();

        (, uint256 borrowed,,) = pool.positions(alice);
        assertEq(borrowed, BORROW - 2_000e18);
    }

    // ─── Interest Accrual ─────────────────────────────────────────────────────

    /// TC-LP-10: Interest accrues over time (vm.warp).
    function test_interest_accrualOverTime() public {
        vm.startPrank(alice);
        pool.deposit(DEPOSIT);
        pool.borrow(BORROW);
        vm.stopPrank();

        uint256 pendingBefore = pool.pendingInterest(alice);
        assertEq(pendingBefore, 0); // just borrowed

        // Advance 1 year
        vm.warp(block.timestamp + 365 days);

        uint256 pendingAfter = pool.pendingInterest(alice);
        // 5 % APR on 7_000e18 ≈ 350e18
        assertApproxEqRel(pendingAfter, 350e18, 0.01e18); // within 1 %
    }

    // ─── Liquidation ──────────────────────────────────────────────────────────

    /**
     * TC-LP-11: Liquidation scenario.
     * Simulate collateral losing value by making borrow exceed safe threshold.
     * Here we achieve this by having alice borrow at ~74.9 % LTV (very close to limit)
     * then warping time so interest pushes debt > 75 % of collateral.
     */
    function test_liquidation_scenario() public {
        // Alice deposits 10_000 and borrows 7_480 (close to 75 % = 7_500)
        uint256 depositAmt = 10_000e18;
        uint256 borrowAmt  = 7_490e18;

        vm.startPrank(alice);
        pool.deposit(depositAmt);
        pool.borrow(borrowAmt);
        vm.stopPrank();

        // Warp ~6 months – interest pushes debt above collateral threshold
        vm.warp(block.timestamp + 180 days);

        // Confirm alice is now liquidatable
        uint256 hf = pool.healthFactor(alice);
        assertLt(hf, 1e18, "Alice should be undercollateralised");

        // Carol liquidates
        uint256 carolBefore = asset.balanceOf(carol);

        vm.prank(carol);
        pool.liquidate(alice);

        uint256 carolAfter = asset.balanceOf(carol);
        assertGt(carolAfter, carolBefore, "Liquidator did not receive collateral");
    }

    /// TC-LP-12: Liquidate a healthy position reverts.
    function test_liquidation_revertHealthy() public {
        vm.startPrank(alice);
        pool.deposit(DEPOSIT);
        pool.borrow(5_000e18); // 50 % – healthy
        vm.stopPrank();

        vm.prank(carol);
        vm.expectRevert(LendingPool.HealthFactorOk.selector);
        pool.liquidate(alice);
    }
}
