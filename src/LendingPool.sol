// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./MockERC20.sol";

/**
 * @title LendingPool
 * @notice Simplified over-collateralised lending pool.
 *
 *  Mechanics
 *  ──────────
 *  • Users deposit a single ERC-20 collateral token.
 *  • Max borrow = 75 % of deposited collateral (LTV = 0.75).
 *  • Interest accrues per-second using a simple linear model.
 *  • Health factor = (collateral * 1e18) / debt.  HF < 1e18 → liquidatable.
 *  • Liquidators repay 50 % of the debt and receive collateral + 10 % bonus.
 *
 *  Interest model (linear)
 *  ───────────────────────
 *  annualRate  = 5 % (5e16 in 1e18 scale)
 *  perSecond   = annualRate / SECONDS_PER_YEAR
 *  accruedDebt = principal * (1 + perSecond * elapsedSeconds)
 */
contract LendingPool {
    // ─── Constants ────────────────────────────────────────────────────────────

    uint256 public constant LTV_RATIO          = 75;     // 75 %
    uint256 public constant LIQUIDATION_BONUS  = 10;     // 10 % extra collateral to liquidator
    uint256 public constant LIQUIDATION_CLOSE  = 50;     // liquidator closes 50 % of debt
    uint256 public constant ANNUAL_RATE_BPS    = 500;    // 5.00 % APR in basis points
    uint256 public constant SECONDS_PER_YEAR   = 365 days;
    uint256 public constant PRECISION          = 1e18;

    // ─── State ────────────────────────────────────────────────────────────────

    MockERC20 public immutable asset; // collateral & borrow token (same for simplicity)

    struct Position {
        uint256 deposited;          // raw collateral amount
        uint256 borrowed;           // principal borrowed
        uint256 lastInterestUpdate; // timestamp of last accrual
        uint256 interestAccrued;    // accumulated interest (unpaid)
    }

    mapping(address => Position) public positions;

    // ─── Events ───────────────────────────────────────────────────────────────

    event Deposited(address indexed user, uint256 amount);
    event Withdrawn(address indexed user, uint256 amount);
    event Borrowed(address indexed user, uint256 amount);
    event Repaid(address indexed user, uint256 amount);
    event Liquidated(
        address indexed liquidator,
        address indexed borrower,
        uint256 debtRepaid,
        uint256 collateralSeized
    );

    // ─── Errors ───────────────────────────────────────────────────────────────

    error ZeroAmount();
    error InsufficientCollateral();
    error ExceedsLTV();
    error HealthFactorOk();
    error HealthFactorTooLow();
    error InsufficientDeposit();
    error NoDebt();

    // ─── Constructor ──────────────────────────────────────────────────────────

    constructor(address _asset) {
        asset = MockERC20(_asset);
    }

    // ─── User Actions ─────────────────────────────────────────────────────────

    /// @notice Deposit `amount` of the asset as collateral.
    function deposit(uint256 amount) external {
        if (amount == 0) revert ZeroAmount();
        _accrueInterest(msg.sender);
        asset.transferFrom(msg.sender, address(this), amount);
        positions[msg.sender].deposited += amount;
        emit Deposited(msg.sender, amount);
    }

    /// @notice Withdraw `amount` of collateral (only if health factor stays > 1 after).
    function withdraw(uint256 amount) external {
        if (amount == 0) revert ZeroAmount();
        _accrueInterest(msg.sender);

        Position storage pos = positions[msg.sender];
        if (pos.deposited < amount) revert InsufficientDeposit();

        pos.deposited -= amount;

        // Ensure health factor > 1 after withdrawal
        if (_totalDebt(pos) > 0) {
            if (!_isHealthy(pos)) revert HealthFactorTooLow();
        }

        asset.transfer(msg.sender, amount);
        emit Withdrawn(msg.sender, amount);
    }

    /// @notice Borrow `amount` against deposited collateral (max 75 % LTV).
    function borrow(uint256 amount) external {
        if (amount == 0) revert ZeroAmount();
        _accrueInterest(msg.sender);

        Position storage pos = positions[msg.sender];
        if (pos.deposited == 0) revert InsufficientCollateral();

        uint256 maxBorrow    = (pos.deposited * LTV_RATIO) / 100;
        uint256 currentDebt  = _totalDebt(pos);

        if (currentDebt + amount > maxBorrow) revert ExceedsLTV();

        pos.borrowed += amount;
        asset.transfer(msg.sender, amount);
        emit Borrowed(msg.sender, amount);
    }

    /// @notice Repay `amount` of debt (can be partial or full).
    function repay(uint256 amount) external {
        if (amount == 0) revert ZeroAmount();
        _accrueInterest(msg.sender);

        Position storage pos = positions[msg.sender];
        uint256 totalOwed    = _totalDebt(pos);
        if (totalOwed == 0) revert NoDebt();

        // Cap repayment at total owed
        if (amount > totalOwed) amount = totalOwed;

        asset.transferFrom(msg.sender, address(this), amount);

        // Apply repayment: clear interest first, then principal
        if (amount >= pos.interestAccrued) {
            amount              -= pos.interestAccrued;
            pos.interestAccrued  = 0;
            pos.borrowed        -= amount;
        } else {
            pos.interestAccrued -= amount;
        }

        emit Repaid(msg.sender, amount);
    }

    /**
     * @notice Liquidate an undercollateralised position.
     *         Liquidator repays 50 % of the borrower's debt and receives
     *         the equivalent collateral + 10 % bonus.
     * @param  borrower   The address to liquidate.
     */
    function liquidate(address borrower) external {
        _accrueInterest(borrower);

        Position storage pos = positions[borrower];
        if (_isHealthy(pos)) revert HealthFactorOk();

        uint256 totalDebt    = _totalDebt(pos);
        uint256 debtToRepay  = (totalDebt * LIQUIDATION_CLOSE) / 100;

        uint256 collateralSeized = (debtToRepay * (100 + LIQUIDATION_BONUS)) / 100;
        if (collateralSeized > pos.deposited) {
            collateralSeized = pos.deposited;
        }

        // Liquidator pulls the debt repayment from their own balance
        asset.transferFrom(msg.sender, address(this), debtToRepay);

        // Reduce borrower debt proportionally
        if (debtToRepay >= pos.interestAccrued) {
            uint256 rem      = debtToRepay - pos.interestAccrued;
            pos.interestAccrued = 0;
            pos.borrowed    -= rem;
        } else {
            pos.interestAccrued -= debtToRepay;
        }

        pos.deposited -= collateralSeized;

        // Send collateral + bonus to liquidator
        asset.transfer(msg.sender, collateralSeized);

        emit Liquidated(msg.sender, borrower, debtToRepay, collateralSeized);
    }

    // ─── View ─────────────────────────────────────────────────────────────────

    /**
     * @notice Returns health factor scaled by 1e18.
     *         healthFactor >= 1e18 → safe; < 1e18 → liquidatable.
     */
    function healthFactor(address user) external view returns (uint256) {
        Position storage pos = positions[user];
        uint256 debt         = _totalDebt(pos);
        if (debt == 0) return type(uint256).max;
        return (pos.deposited * PRECISION) / debt;
    }

    /// @notice Pending interest for `user` if accrued now.
    function pendingInterest(address user) external view returns (uint256) {
        Position storage pos = positions[user];
        return _calcInterest(pos);
    }

    // ─── Internal ─────────────────────────────────────────────────────────────

    function _accrueInterest(address user) internal {
        Position storage pos = positions[user];
        uint256 interest     = _calcInterest(pos);
        if (interest > 0) {
            pos.interestAccrued      += interest;
        }
        pos.lastInterestUpdate = block.timestamp;
    }

    function _calcInterest(Position storage pos) internal view returns (uint256) {
        if (pos.borrowed == 0 || pos.lastInterestUpdate == 0) return 0;
        uint256 elapsed  = block.timestamp - pos.lastInterestUpdate;
        // interest = principal * rate * time
        //          = principal * (ANNUAL_RATE_BPS / 10000) * (elapsed / SECONDS_PER_YEAR)
        return (pos.borrowed * ANNUAL_RATE_BPS * elapsed) / (10_000 * SECONDS_PER_YEAR);
    }

    function _totalDebt(Position storage pos) internal view returns (uint256) {
        return pos.borrowed + pos.interestAccrued + _calcInterest(pos);
    }

    function _isHealthy(Position storage pos) internal view returns (bool) {
        uint256 debt = _totalDebt(pos);
        if (debt == 0) return true;
        // HF = deposited / debt ≥ 100/75 (inverted LTV)
        return (pos.deposited * 100) >= (debt * 100 * 100) / LTV_RATIO;
    }
}
