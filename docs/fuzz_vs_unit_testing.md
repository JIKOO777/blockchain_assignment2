# Testing Methodology: Fuzz Testing vs Unit Testing

## Blockchain Technologies 2 — Assignment 2, Task 1

---

## Unit Testing

Unit tests verify **specific, predetermined scenarios** by providing fixed inputs and asserting exact outputs. The developer authors every scenario manually.

**Strengths:**
- Precise: you know exactly which edge cases are covered.
- Readable and self-documenting — each test name describes a business rule.
- Fast to run; deterministic; easy to debug when they fail.
- Ideal for testing invariants that arise from known business logic (e.g. "minting 0 reverts").

**Weaknesses:**
- You can only test what you already *think* might go wrong. Unknown unknowns remain unknown.
- Combinatorial explosion: a function with three uint256 parameters has 2^768 possible inputs; unit tests cover a tiny subset.

**When to use:** 
Use unit tests for every *named* business rule, every known edge case, every error path. They are the contract's living specification. In this project every TC-AM-* test is a unit test.

---

## Fuzz Testing

Fuzz tests provide a **property** (invariant) rather than a fixed input. Foundry's fuzzer (`forge test`) generates thousands of pseudorandom inputs automatically, trying to falsify the property.

```solidity
function testFuzz_swap_kInvariant(uint256 amountIn) public {
    amountIn = bound(amountIn, 1, INITIAL_A / 10);
    uint256 kBefore = _k();
    amm.swap(address(tokenA), amountIn, 0);
    assertGe(_k(), kBefore); // k must never decrease
}
```

**Strengths:**
- Explores input space orders of magnitude larger than hand-written tests.
- Discovers edge cases at boundary values (e.g. `type(uint256).max − 1`) that humans routinely miss.
- Reveals integer overflow/underflow, rounding errors, and unexpected reverts automatically.

**Weaknesses:**
- You must identify the *invariant* (the property that should always hold). If you write the wrong invariant, the test is meaningless.
- Finding a failing input does not guarantee a *minimal* reproducing case (though Foundry shrinks inputs).
- Run time is longer: 1000 fuzz runs vs. 1 unit test.

**When to use:**
Fuzz tests are most valuable for mathematical/financial functions (swap formulas, price calculations), any function with arithmetic, and security-critical paths (slippage, access control). In this project we fuzz `transfer`, `swap`, and LP deposit amounts.

---

## Invariant Testing

Invariant tests are a superset of fuzz: Foundry calls arbitrary sequences of contract functions (via a *handler*) and checks that a global property holds after *every* interaction — not just individual calls.

**Example invariant:** `totalSupply == sum(all balances)` — should hold even after 100 random mint/transfer/burn calls.

Use invariant tests for global protocol-level properties (e.g. "solvency": pool can always pay back all LPs).

---

## Summary

| Dimension          | Unit Test         | Fuzz Test                | Invariant Test          |
|--------------------|-------------------|--------------------------|-------------------------|
| Input space        | 1 scenario        | ~1000s of random inputs  | Sequences of calls      |
| Discovers          | Known bugs        | Boundary/arithmetic bugs | Protocol-level bugs     |
| Authoring effort   | High              | Medium (write property)  | High (write handler)    |
| Run time           | Fast              | Moderate                 | Slow                    |
| Best for           | Business rules    | Math functions, arith.   | Solvency, token supply  |

**Best practice:** Use all three layers. Unit tests serve as specification; fuzz tests find the unexpected; invariant tests guarantee holistic protocol safety.
