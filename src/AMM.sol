// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./LPToken.sol";
import "./MockERC20.sol";

/**
 * @title AMM
 * @notice Constant-product automated market maker (x * y = k).
 *
 *  Features
 *  ─────────
 *  • addLiquidity()    – deposit tokenA + tokenB proportionally, receive LP tokens
 *  • removeLiquidity() – burn LP tokens, withdraw proportional reserves
 *  • swap()            – swap one token for the other with 0.3 % fee
 *  • getAmountOut()    – pure helper: quote output given input amount
 *  • Slippage guard    – every swap accepts a minAmountOut parameter
 *
 *  Fee maths
 *  ─────────
 *  amountInWithFee = amountIn * 997
 *  amountOut       = (amountInWithFee * reserveOut) /
 *                    (reserveIn * 1000 + amountInWithFee)
 *
 *  The 0.3 % fee stays in the pool, so k grows monotonically after each swap,
 *  rewarding existing LPs.
 */
contract AMM {
    // ─── State ────────────────────────────────────────────────────────────────

    MockERC20 public immutable tokenA;
    MockERC20 public immutable tokenB;
    LPToken   public immutable lpToken;

    uint256 public reserveA;
    uint256 public reserveB;

    // ─── Events ───────────────────────────────────────────────────────────────

    event LiquidityAdded(
        address indexed provider,
        uint256 amountA,
        uint256 amountB,
        uint256 lpMinted
    );

    event LiquidityRemoved(
        address indexed provider,
        uint256 amountA,
        uint256 amountB,
        uint256 lpBurned
    );

    event Swap(
        address indexed trader,
        address tokenIn,
        uint256 amountIn,
        address tokenOut,
        uint256 amountOut
    );

    // ─── Errors ───────────────────────────────────────────────────────────────

    error ZeroAmount();
    error ZeroLiquidity();
    error InsufficientOutput();       // slippage guard
    error ImbalancedDeposit();
    error InvalidToken();
    error InsufficientLPBalance();

    // ─── Constructor ──────────────────────────────────────────────────────────

    constructor(address _tokenA, address _tokenB) {
        tokenA  = MockERC20(_tokenA);
        tokenB  = MockERC20(_tokenB);
        lpToken = new LPToken(address(this));
    }

    // ─── Liquidity ────────────────────────────────────────────────────────────

    /**
     * @notice Add liquidity to the pool.
     * @dev    First provider sets the ratio; subsequent providers must match.
     * @param  amountADesired Amount of tokenA to deposit.
     * @param  amountBDesired Amount of tokenB to deposit.
     * @param  minLP          Minimum LP tokens to receive (slippage guard).
     * @return lpMinted       LP tokens minted to msg.sender.
     */
    function addLiquidity(
        uint256 amountADesired,
        uint256 amountBDesired,
        uint256 minLP
    ) external returns (uint256 lpMinted) {
        if (amountADesired == 0 || amountBDesired == 0) revert ZeroAmount();

        uint256 totalLP = lpToken.totalSupply();

        uint256 amountA;
        uint256 amountB;

        if (totalLP == 0) {
            // First deposit – accept exact amounts
            amountA  = amountADesired;
            amountB  = amountBDesired;
            // Geometric mean initial LP supply (prevents donation attacks)
            lpMinted = _sqrt(amountA * amountB);
        } else {
            // Subsequent deposits – maintain current ratio, take the smaller side
            uint256 amountBOptimal = (amountADesired * reserveB) / reserveA;
            if (amountBOptimal <= amountBDesired) {
                amountA = amountADesired;
                amountB = amountBOptimal;
            } else {
                uint256 amountAOptimal = (amountBDesired * reserveA) / reserveB;
                amountA = amountAOptimal;
                amountB = amountBDesired;
            }
            // LP proportional to share of pool
            lpMinted = (amountA * totalLP) / reserveA;
        }

        if (lpMinted < minLP) revert InsufficientOutput();

        // Pull tokens from caller
        tokenA.transferFrom(msg.sender, address(this), amountA);
        tokenB.transferFrom(msg.sender, address(this), amountB);

        // Update reserves
        reserveA += amountA;
        reserveB += amountB;

        // Mint LP tokens
        lpToken.mint(msg.sender, lpMinted);

        emit LiquidityAdded(msg.sender, amountA, amountB, lpMinted);
    }

    /**
     * @notice Remove liquidity by burning LP tokens.
     * @param  lpAmount   LP tokens to burn.
     * @param  minA       Minimum tokenA to receive.
     * @param  minB       Minimum tokenB to receive.
     * @return amountA    tokenA returned.
     * @return amountB    tokenB returned.
     */
    function removeLiquidity(
        uint256 lpAmount,
        uint256 minA,
        uint256 minB
    ) external returns (uint256 amountA, uint256 amountB) {
        if (lpAmount == 0) revert ZeroAmount();

        uint256 totalLP = lpToken.totalSupply();
        if (totalLP == 0) revert ZeroLiquidity();
        if (lpToken.balanceOf(msg.sender) < lpAmount) revert InsufficientLPBalance();

        amountA = (lpAmount * reserveA) / totalLP;
        amountB = (lpAmount * reserveB) / totalLP;

        if (amountA < minA || amountB < minB) revert InsufficientOutput();

        // Burn LP tokens first (checks-effects-interactions)
        lpToken.burn(msg.sender, lpAmount);

        reserveA -= amountA;
        reserveB -= amountB;

        tokenA.transfer(msg.sender, amountA);
        tokenB.transfer(msg.sender, amountB);

        emit LiquidityRemoved(msg.sender, amountA, amountB, lpAmount);
    }

    // ─── Swap ─────────────────────────────────────────────────────────────────

    /**
     * @notice Swap an exact amount of one token for the other.
     * @param  tokenIn      Address of the input token (must be tokenA or tokenB).
     * @param  amountIn     Exact amount of tokenIn to send.
     * @param  minAmountOut Minimum output required (slippage protection).
     * @return amountOut    Amount of output token sent to caller.
     */
    function swap(
        address tokenIn,
        uint256 amountIn,
        uint256 minAmountOut
    ) external returns (uint256 amountOut) {
        if (amountIn == 0) revert ZeroAmount();
        if (tokenIn != address(tokenA) && tokenIn != address(tokenB)) revert InvalidToken();

        bool aToB = tokenIn == address(tokenA);

        (uint256 rIn, uint256 rOut) = aToB
            ? (reserveA, reserveB)
            : (reserveB, reserveA);

        amountOut = getAmountOut(amountIn, rIn, rOut);
        if (amountOut < minAmountOut) revert InsufficientOutput();

        // Pull input token
        MockERC20(tokenIn).transferFrom(msg.sender, address(this), amountIn);

        // Update reserves
        if (aToB) {
            reserveA += amountIn;
            reserveB -= amountOut;
        } else {
            reserveB += amountIn;
            reserveA -= amountOut;
        }

        // Send output token
        address tokenOutAddr = aToB ? address(tokenB) : address(tokenA);
        MockERC20(tokenOutAddr).transfer(msg.sender, amountOut);

        emit Swap(msg.sender, tokenIn, amountIn, tokenOutAddr, amountOut);
    }

    // ─── View / Pure ──────────────────────────────────────────────────────────

    /**
     * @notice Compute output amount given input amount and current reserves.
     *         Uses constant-product formula with 0.3 % fee:
     *           amountOut = (amountIn * 997 * rOut) / (rIn * 1000 + amountIn * 997)
     */
    function getAmountOut(
        uint256 amountIn,
        uint256 rIn,
        uint256 rOut
    ) public pure returns (uint256 amountOut) {
        if (amountIn == 0) revert ZeroAmount();
        if (rIn == 0 || rOut == 0) revert ZeroLiquidity();

        uint256 amountInWithFee = amountIn * 997;
        uint256 numerator       = amountInWithFee * rOut;
        uint256 denominator     = rIn * 1000 + amountInWithFee;
        amountOut               = numerator / denominator;
    }

    /// @notice Returns current reserves (rA, rB) and total LP supply.
    function getReserves() external view returns (uint256 rA, uint256 rB, uint256 totalLP) {
        rA      = reserveA;
        rB      = reserveB;
        totalLP = lpToken.totalSupply();
    }

    // ─── Internal ─────────────────────────────────────────────────────────────

    /// @dev Babylonian square root (integer).
    function _sqrt(uint256 y) internal pure returns (uint256 z) {
        if (y > 3) {
            z = y;
            uint256 x = y / 2 + 1;
            while (x < z) {
                z = x;
                x = (y / x + x) / 2;
            }
        } else if (y != 0) {
            z = 1;
        }
    }
}
