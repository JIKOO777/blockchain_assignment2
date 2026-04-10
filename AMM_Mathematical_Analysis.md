# AMM Mathematical Analysis
## Blockchain Technologies 2 — Assignment 2, Task 4

---

## 1. The Constant-Product Formula — Derivation and Intuition

An AMM maintains two token reserves, **x** (tokenA) and **y** (tokenB), governed by the invariant:

```
x · y = k
```

### Why this formula works

When a trader swaps Δx of tokenA into the pool, the reserves become (x + Δx) and (y − Δy). The invariant demands:

```
(x + Δx)(y − Δy) = k = x · y
```

Solving for Δy (the output amount):

```
y − Δy = k / (x + Δx)
Δy     = y − k / (x + Δx)
       = y − (x·y) / (x + Δx)
       = y · Δx / (x + Δx)
```

This formula has two elegant properties:

1. **Always solvable** — No matter how large Δx is, the denominator stays positive, meaning the pool can always quote a price. The price is never literally zero or infinity (though it approaches these extremes as reserves become very lopsided).

2. **Self-regulating price** — As x grows (buy pressure on tokenB), y shrinks and the marginal price dy/dx = y/x automatically rises, discouraging further buying and attracting arbitrageurs.

The **instantaneous price** of tokenA in terms of tokenB is:

```
P = dy/dx = y/x
```

This is simply the ratio of reserves — no oracle needed.

---

## 2. How the 0.3% Fee Affects the Invariant k Over Time

The fee modifies the effective input. Only 99.7% of the incoming amount participates in the swap:

```
amountInWithFee = Δx · 997 / 1000
Δy = (amountInWithFee · y) / (x · 1000 + amountInWithFee)
   = (Δx · 997 · y) / (x · 1000 + Δx · 997)
```

After the swap the actual reserves are:

```
x' = x + Δx          (full Δx enters the pool)
y' = y − Δy          (Δy calculated using only 99.7% of Δx)
```

Therefore the new product is:

```
x' · y' = (x + Δx)(y − Δy) > x · y = k
```

The 0.3% fee means the pool retains slightly more than it gives away. **k increases monotonically with every swap.** This growth in k translates directly into LP token redemption value: when an LP burns their shares and withdraws, they receive more tokens (per LP token) than they deposited, representing accumulated fees proportional to their pool share.

**Impact on fee APR (rough estimate):**

For a pool trading V USD in daily volume and holding L USD in total liquidity:

```
Daily fee revenue = V · 0.003
Daily APR         = (V · 0.003) / L
Annual APR        ≈ (V / L) · 1.095  (× 365)
```

A pool with daily volume equal to 10% of its TVL earns ~109.5% APR — illustrating why high-volume pools attract liquidity.

---

## 3. Impermanent Loss — Derivation and Calculation

### Definition

Impermanent Loss (IL) is the difference in value between **holding tokens** in a wallet versus **providing liquidity** to the AMM. It arises because the AMM rebalances reserves as prices change, meaning LPs always end up holding more of the depreciating token.

### Derivation

Let the initial state be:

- Reserves: x₀, y₀ with k = x₀ · y₀
- Initial price: P₀ = y₀ / x₀
- LP holds a fraction α of the pool

When the external price of tokenA rises to P₁ = r · P₀ (r is the price ratio):

New reserves at equilibrium (arbitrage drives reserves to match external price):

```
x₁ = √(k / P₁) = x₀ / √r
y₁ = √(k · P₁) = y₀ · √r
```

**Value held by LP if they had NOT provided liquidity** (HODL value):

```
V_hodl = α · (x₀ · P₁ + y₀)
       = α · (x₀ · r · P₀ + y₀)
       = α · y₀ · (r + 1)          [since x₀ · P₀ = y₀]
```

**Value of LP position after price change:**

```
V_lp = α · (x₁ · P₁ + y₁)
     = α · (x₀/√r · r·P₀ + y₀·√r)
     = α · y₀ · (√r + √r)
     = 2α · y₀ · √r
```

**Impermanent Loss ratio:**

```
IL = V_lp / V_hodl − 1
   = (2√r) / (r + 1) − 1
```

### Numerical Example: 2x Price Change (r = 2)

```
IL = 2·√2 / (2 + 1) − 1
   = 2 · 1.4142 / 3 − 1
   = 2.8284 / 3 − 1
   = 0.9428 − 1
   = −0.0572
```

**IL ≈ −5.72%** for a 2x price increase.

The LP loses 5.72% of the value they would have had by simply holding the tokens. This loss is "impermanent" because if the price returns to P₀ (r = 1), IL = 0.

| Price Change (r) | IL        |
|-----------------|-----------|
| 1.25x           | −0.6%     |
| 1.5x            | −2.0%     |
| 2x              | −5.7%     |
| 4x              | −20.0%    |
| 10x             | −42.5%    |

IL grows superlinearly with price divergence — large price swings are devastating for LPs.

---

## 4. Price Impact as a Function of Trade Size

Price impact measures how much a trade moves the price from its pre-trade value.

### Formula

Before the trade, the spot price of tokenA (in units of tokenB) is:

```
P_before = y / x
```

After swapping Δx (ignoring fee for clarity):

```
P_after = (y − Δy) / (x + Δx)
        = (y · x / (x + Δx)) / (x + Δx)
        = y · x / (x + Δx)²
```

**Price impact** (as a fraction):

```
PI = (P_before − P_after) / P_before
   = 1 − x² / (x + Δx)²
   = 1 − (1 / (1 + Δx/x))²
```

For small trades (Δx << x), using the approximation:

```
PI ≈ 2 · Δx/x
```

Price impact is **approximately proportional to the trade size as a fraction of the reserve.** Doubling the reserve halves the impact for the same trade size — this is why large pools (deep liquidity) offer better execution.

### Practical Examples (pool: x = 100,000, y = 200,000)

| Trade Size (Δx) | Δx/x    | Approx. PI | Exact PI |
|----------------|---------|------------|----------|
| 100            | 0.001   | ~0.2%      | 0.20%    |
| 1,000          | 0.01    | ~2.0%      | 1.96%    |
| 10,000         | 0.1     | ~20%       | 17.4%    |
| 50,000         | 0.5     | ~100%      | 55.6%    |

Trades exceeding ~1% of pool reserves should carry user-visible warnings about slippage.

---

## 5. Comparison to Uniswap V2

Our AMM faithfully replicates the Uniswap V2 core mechanics. The table below highlights what is present and what is absent:

| Feature                         | Our AMM         | Uniswap V2              |
|---------------------------------|-----------------|-------------------------|
| Constant product formula        | ✅              | ✅                       |
| 0.3% swap fee                   | ✅              | ✅                       |
| LP token (ERC-20)               | ✅              | ✅                       |
| Slippage protection             | ✅ (minOut)     | ✅ (amountOutMin)        |
| Events (Swap/Mint/Burn)         | ✅              | ✅                       |
| Protocol fee (0.05%)            | ❌              | ✅ (switchable, to team) |
| Flash swaps                     | ❌              | ✅                       |
| `sync()` / `skim()` functions   | ❌              | ✅ (handle ERC-20 quirks)|
| Minimum liquidity lock (1000)   | ❌              | ✅ (prevents dust attacks)|
| Oracle (TWAP via `price0CumulativeLast`) | ❌  | ✅                       |
| Permit (EIP-2612) support       | ❌              | ❌ (added in V3)         |
| Multiple fee tiers (0.05/0.3/1%) | ❌             | ❌ (added in V3)         |
| Concentrated liquidity          | ❌              | ❌ (added in V3)         |

The most security-critical missing features are:

1. **Minimum liquidity lock** — Uniswap permanently burns 1000 LP tokens on first deposit to prevent the pool price from being manipulated when TVL is tiny.
2. **Flash swaps** — Allow any user to withdraw tokens, use them atomically in the same transaction, and return them plus a fee. Required for flash loan arbitrage.
3. **TWAP oracle** — Accumulated price feeds enable other protocols to use the AMM as a manipulation-resistant on-chain price oracle.
