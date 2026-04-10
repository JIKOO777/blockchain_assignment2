// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title LPToken
 * @notice ERC-20 Liquidity Provider token minted/burned exclusively by the AMM pool.
 *         Inherits standard transfer / approve / transferFrom logic.
 */
contract LPToken {
    // ─── Metadata ─────────────────────────────────────────────────────────────

    string public constant name     = "AMM LP Token";
    string public constant symbol   = "ALP";
    uint8  public constant decimals = 18;

    // ─── State ────────────────────────────────────────────────────────────────

    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    address public immutable pool; // only the AMM pool can mint/burn

    // ─── Events ───────────────────────────────────────────────────────────────

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);

    // ─── Errors ───────────────────────────────────────────────────────────────

    error OnlyPool();
    error InsufficientBalance();
    error InsufficientAllowance();
    error ZeroAddress();

    // ─── Constructor ──────────────────────────────────────────────────────────

    constructor(address _pool) {
        pool = _pool;
    }

    // ─── Pool-only ────────────────────────────────────────────────────────────

    function mint(address to, uint256 amount) external {
        if (msg.sender != pool) revert OnlyPool();
        totalSupply   += amount;
        balanceOf[to] += amount;
        emit Transfer(address(0), to, amount);
    }

    function burn(address from, uint256 amount) external {
        if (msg.sender != pool) revert OnlyPool();
        if (balanceOf[from] < amount) revert InsufficientBalance();
        balanceOf[from] -= amount;
        totalSupply      -= amount;
        emit Transfer(from, address(0), amount);
    }

    // ─── ERC-20 ───────────────────────────────────────────────────────────────

    function transfer(address to, uint256 amount) external returns (bool) {
        _transfer(msg.sender, to, amount);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        uint256 allowed = allowance[from][msg.sender];
        if (allowed != type(uint256).max) {
            if (allowed < amount) revert InsufficientAllowance();
            allowance[from][msg.sender] = allowed - amount;
        }
        _transfer(from, to, amount);
        return true;
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        if (spender == address(0)) revert ZeroAddress();
        allowance[msg.sender][spender] = amount;
        emit Approval(msg.sender, spender, amount);
        return true;
    }

    // ─── Internal ─────────────────────────────────────────────────────────────

    function _transfer(address from, address to, uint256 amount) internal {
        if (to == address(0)) revert ZeroAddress();
        if (balanceOf[from] < amount) revert InsufficientBalance();
        balanceOf[from] -= amount;
        balanceOf[to]   += amount;
        emit Transfer(from, to, amount);
    }
}
