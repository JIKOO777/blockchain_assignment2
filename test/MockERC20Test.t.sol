// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/MockERC20.sol";

/**
 * @title MockERC20Test
 * @notice Standard unit tests + fuzz tests for the MockERC20 contract.
 *         Covers: mint, transfer, approve, transferFrom, and edge cases.
 */
contract MockERC20Test is Test {
    MockERC20 token;

    address alice = makeAddr("alice");
    address bob   = makeAddr("bob");
    address carol = makeAddr("carol");

    function setUp() public {
        token = new MockERC20("Test Token", "TST", 18);
    }

    // ─── Mint ─────────────────────────────────────────────────────────────────

    /// @dev TC-1: Mint increases balance and total supply.
    function test_mint_increasesBalance() public {
        token.mint(alice, 1000e18);
        assertEq(token.balanceOf(alice), 1000e18);
        assertEq(token.totalSupply(), 1000e18);
    }

    /// @dev TC-2: Multiple mints accumulate correctly.
    function test_mint_accumulates() public {
        token.mint(alice, 500e18);
        token.mint(alice, 300e18);
        assertEq(token.balanceOf(alice), 800e18);
        assertEq(token.totalSupply(), 800e18);
    }

    /// @dev TC-3: Mint to zero address reverts.
    function test_mint_revertZeroAddress() public {
        vm.expectRevert(MockERC20.ZeroAddress.selector);
        token.mint(address(0), 100e18);
    }

    // ─── Transfer ─────────────────────────────────────────────────────────────

    /// @dev TC-4: Transfer moves balance between accounts.
    function test_transfer_basic() public {
        token.mint(alice, 1000e18);
        vm.prank(alice);
        token.transfer(bob, 300e18);
        assertEq(token.balanceOf(alice), 700e18);
        assertEq(token.balanceOf(bob), 300e18);
    }

    /// @dev TC-5: Transfer full balance leaves sender with zero.
    function test_transfer_fullBalance() public {
        token.mint(alice, 500e18);
        vm.prank(alice);
        token.transfer(bob, 500e18);
        assertEq(token.balanceOf(alice), 0);
        assertEq(token.balanceOf(bob), 500e18);
    }

    /// @dev TC-6: Transfer more than balance reverts.
    function test_transfer_revertInsufficientBalance() public {
        token.mint(alice, 100e18);
        vm.prank(alice);
        vm.expectRevert(MockERC20.InsufficientBalance.selector);
        token.transfer(bob, 200e18);
    }

    /// @dev TC-7: Transfer to zero address reverts.
    function test_transfer_revertZeroAddress() public {
        token.mint(alice, 100e18);
        vm.prank(alice);
        vm.expectRevert(MockERC20.ZeroAddress.selector);
        token.transfer(address(0), 50e18);
    }

    // ─── Approve & TransferFrom ───────────────────────────────────────────────

    /// @dev TC-8: Approve sets allowance.
    function test_approve_setsAllowance() public {
        vm.prank(alice);
        token.approve(bob, 500e18);
        assertEq(token.allowance(alice, bob), 500e18);
    }

    /// @dev TC-9: TransferFrom deducts allowance and moves balance.
    function test_transferFrom_basic() public {
        token.mint(alice, 1000e18);
        vm.prank(alice);
        token.approve(bob, 400e18);

        vm.prank(bob);
        token.transferFrom(alice, carol, 400e18);

        assertEq(token.balanceOf(alice), 600e18);
        assertEq(token.balanceOf(carol), 400e18);
        assertEq(token.allowance(alice, bob), 0);
    }

    /// @dev TC-10: TransferFrom with max allowance does not reduce allowance.
    function test_transferFrom_maxAllowance() public {
        token.mint(alice, 1000e18);
        vm.prank(alice);
        token.approve(bob, type(uint256).max);

        vm.prank(bob);
        token.transferFrom(alice, carol, 300e18);

        assertEq(token.allowance(alice, bob), type(uint256).max); // unchanged
    }

    /// @dev TC-11: TransferFrom reverts when allowance is insufficient.
    function test_transferFrom_revertInsufficientAllowance() public {
        token.mint(alice, 1000e18);
        vm.prank(alice);
        token.approve(bob, 100e18);

        vm.prank(bob);
        vm.expectRevert(MockERC20.InsufficientAllowance.selector);
        token.transferFrom(alice, carol, 200e18);
    }

    /// @dev TC-12: Approve zero address reverts.
    function test_approve_revertZeroAddress() public {
        vm.prank(alice);
        vm.expectRevert(MockERC20.ZeroAddress.selector);
        token.approve(address(0), 100e18);
    }

    // ─── Fuzz Tests ───────────────────────────────────────────────────────────

    /**
     * @dev Fuzz-TC-1: transfer(to, amount) never changes totalSupply.
     *      Foundry will call this thousands of times with random `amount`.
     */
    function testFuzz_transfer_totalSupplyInvariant(uint256 amount) public {
        uint256 mintAmount = 1_000_000e18;
        token.mint(alice, mintAmount);

        amount = bound(amount, 0, mintAmount);
        uint256 supplyBefore = token.totalSupply();

        vm.prank(alice);
        token.transfer(bob, amount);

        assertEq(token.totalSupply(), supplyBefore, "Total supply changed after transfer");
    }

    /**
     * @dev Fuzz-TC-2: transferFrom(from, to, amount) preserves sum of balances.
     */
    function testFuzz_transferFrom_balancePreservation(uint96 amount) public {
        uint256 mintAmount = type(uint96).max;
        token.mint(alice, mintAmount);
        vm.prank(alice);
        token.approve(bob, mintAmount);

        uint256 a = token.balanceOf(alice);
        uint256 c = token.balanceOf(carol);

        vm.prank(bob);
        token.transferFrom(alice, carol, amount);

        assertEq(token.balanceOf(alice) + token.balanceOf(carol), a + c);
    }

    /**
     * @dev Fuzz-TC-3: No address can hold more than totalSupply.
     */
    function testFuzz_balanceNeverExceedsTotalSupply(uint256 amount) public {
        amount = bound(amount, 0, type(uint128).max);
        token.mint(alice, amount);
        assertLe(token.balanceOf(alice), token.totalSupply());
    }
}

// ─── Invariant Handler ────────────────────────────────────────────────────────

/**
 * @title ERC20InvariantTest
 * @notice Invariant tests that hold for any sequence of mint / transfer calls.
 *         The handler contract performs random actions; Foundry's invariant
 *         engine checks the properties after every action sequence.
 */
contract ERC20Handler is Test {
    MockERC20 public token;
    address[] public actors;

    constructor(MockERC20 _token) {
        token = _token;
        actors.push(makeAddr("actor0"));
        actors.push(makeAddr("actor1"));
        actors.push(makeAddr("actor2"));
    }

    function mint(uint256 actorSeed, uint256 amount) external {
        amount = bound(amount, 1, 1_000_000e18);
        address actor = actors[actorSeed % actors.length];
        token.mint(actor, amount);
    }

    function transfer(uint256 fromSeed, uint256 toSeed, uint256 amount) external {
        address from = actors[fromSeed % actors.length];
        address to   = actors[toSeed   % actors.length];
        if (from == to) return;
        amount = bound(amount, 0, token.balanceOf(from));
        vm.prank(from);
        token.transfer(to, amount);
    }
}

contract ERC20InvariantTest is Test {
    MockERC20    token;
    ERC20Handler handler;

    function setUp() public {
        token   = new MockERC20("Invariant Token", "INV", 18);
        handler = new ERC20Handler(token);
        targetContract(address(handler));
    }

    /// @dev Invariant-1: Sum of all actor balances == totalSupply.
    function invariant_totalSupplyMatchesSumOfBalances() public view {
        uint256 sum;
        for (uint256 i; i < 3; i++) {
            sum += token.balanceOf(handler.actors(i));
        }
        // Also account for tokens held by the handler itself
        sum += token.balanceOf(address(handler));
        assertEq(sum, token.totalSupply(), "Balance sum != totalSupply");
    }

    /// @dev Invariant-2: No individual balance exceeds totalSupply.
    function invariant_noBalanceExceedsTotalSupply() public view {
        uint256 ts = token.totalSupply();
        for (uint256 i; i < 3; i++) {
            assertLe(
                token.balanceOf(handler.actors(i)),
                ts,
                "Balance > totalSupply"
            );
        }
    }
}
