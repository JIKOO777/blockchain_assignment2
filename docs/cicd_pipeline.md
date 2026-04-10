# CI/CD Pipeline Documentation

## Blockchain Technologies 2 — Assignment 2, Task 6

---

## Pipeline Overview

The GitHub Actions workflow (`.github/workflows/test.yml`) consists of three parallel jobs that together enforce compilation correctness, test coverage, static security analysis, and gas efficiency tracking on every push.

---

## Job 1: Foundry Tests (`test`)

**Trigger:** Every push to `main`/`develop` and every pull request targeting `main`.

**Steps:**

| Step | Purpose |
|------|---------|
| `actions/checkout` | Clone repository with all submodules (Foundry libs) |
| `foundry-rs/foundry-toolchain` | Install `forge`, `cast`, `anvil` from nightly |
| `actions/cache` | Cache `out/` and `cache/` directories to skip recompilation |
| `forge install` | Fetch Solidity library dependencies declared in `foundry.toml` |
| `forge build --sizes` | Compile all contracts; print bytecode sizes; fail on any error |
| `forge test --gas-report -vvv` | Run all unit, fuzz, and invariant tests; print per-function gas usage |
| Fork tests (conditional) | Run `ForkTest` contract only when `MAINNET_RPC_URL` secret is set |
| `forge coverage` | Generate a test coverage summary |
| Upload artifacts | Persist coverage report for download from the Actions UI |

---

## Job 2: Slither Static Analysis (`slither`)

**Trigger:** Runs after `test` succeeds (dependency declared with `needs: test`).

**Steps:**

| Step | Purpose |
|------|---------|
| Python setup + `pip install slither-analyzer` | Install the Slither static analysis tool |
| `slither src/` | Analyse all contracts in `src/`; exclude `test/`, `script/`, `lib/` |
| Upload `slither-report.md` | Persist the checklist-format report for review |

Slither detects common vulnerability classes: reentrancy, unchecked return values, integer overflow (in older Solidity), dangerous `delegatecall`, and more. The step uses `continue-on-error: true` so that warnings do not block merges — the report must be reviewed manually.

---

## Job 3: Gas Snapshot (`gas-snapshot`)

**Trigger:** Runs after `test` succeeds.

**Steps:**

| Step | Purpose |
|------|---------|
| `forge snapshot` | Record gas cost of every test function into `.gas-snapshot` |
| `forge snapshot --check` | In subsequent runs, fail if any function's gas cost has *increased* vs the stored snapshot |
| Upload `.gas-snapshot` | Persist snapshot for comparison across PRs |

This catches accidental gas regressions — e.g. adding an extra SSTORE in a hot path. The first run creates the snapshot; subsequent runs compare against it.

---

## Security Notes

- `MAINNET_RPC_URL` is stored as a GitHub repository secret and injected via `${{ secrets.MAINNET_RPC_URL }}`. It is never echoed to logs.
- `PRIVATE_KEY` for deployment scripts is similarly handled via secrets and is never used in the test pipeline.
