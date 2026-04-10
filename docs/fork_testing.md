# Fork Testing: Benefits and Limitations

## Blockchain Technologies 2 — Assignment 2, Task 2

---

## What Fork Testing Is

Foundry's fork testing clones the **full state of a live blockchain** (including all deployed contracts, storage, and balances) into a local EVM. Tests run against this snapshot without spending real gas or broadcasting real transactions.

```bash
forge test --match-contract ForkTest --fork-url $MAINNET_RPC_URL -vvv
```

### Key cheatcodes

| Cheatcode | Effect |
|-----------|--------|
| `vm.createSelectFork(url)` | Forks from the latest block and makes it the active fork |
| `vm.createSelectFork(url, blockNumber)` | Forks from a specific historical block |
| `vm.selectFork(forkId)` | Switch between multiple forks in one test file |
| `vm.rollFork(block)` | Move the active fork to a different block (same fork object) |
| `vm.deal(addr, value)` | Override ETH balance of any address (useful on forks) |
| `vm.prank(addr)` | Impersonate any address — including whale wallets |

---

## Benefits

1. **Real contract interactions** — Test against deployed Uniswap, Aave, USDC etc. without mocking. Mocks can silently diverge from the real implementations; forks cannot.

2. **Realistic state** — Pool reserves, token balances, interest rates, and governance parameters all reflect actual on-chain values, making test conditions far more realistic.

3. **Integration testing** — Reveal failures that only occur when your new contract interacts with existing deployed infrastructure (e.g. reentrancy via callbacks in real protocols).

4. **Historical regression** — `vm.createSelectFork(url, block)` lets you replay past incidents (e.g. a flash loan attack) to verify your fix would have worked.

5. **No local mock maintenance** — Avoids the burden of keeping mock contracts up to date with upstream protocol upgrades.

---

## Limitations

1. **Requires an RPC endpoint** — Tests depend on an external node (Alchemy, Infura, etc.), introducing network latency and potential rate-limiting. Offline CI without a key cannot run fork tests.

2. **Slower execution** — Each storage read that hasn't been cached requires an `eth_getStorageAt` RPC call. A test suite that runs in 2 s locally may take 30 s in fork mode.

3. **Non-determinism over time** — If you fork "latest," the block number (and therefore state) advances with each CI run. Always pin to a specific block number for reproducible test results.

4. **Block-specific correctness** — Results at block N may differ from block N+1 if the underlying protocol changed state (liquidity add, governance proposal execution, etc.).

5. **Secrets management** — RPC URLs often embed API keys; they must be stored securely (GitHub Secrets) rather than committed to the repository.
