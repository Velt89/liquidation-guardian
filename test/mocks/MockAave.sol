// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @notice Minimal mock USDC (6 decimals) for local tests.
contract MockUSDC {
    string public name = "Mock USDC";
    string public symbol = "USDC";
    uint8 public decimals = 6;
    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    event Transfer(address indexed from, address indexed to, uint256 amount);
    event Approval(address indexed owner, address indexed spender, uint256 amount);

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
        totalSupply += amount;
        emit Transfer(address(0), to, amount);
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        emit Approval(msg.sender, spender, amount);
        return true;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        require(balanceOf[msg.sender] >= amount, "Insufficient");
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
        emit Transfer(msg.sender, to, amount);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        require(balanceOf[from] >= amount, "Insufficient");
        require(allowance[from][msg.sender] >= amount, "Allowance");
        allowance[from][msg.sender] -= amount;
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        emit Transfer(from, to, amount);
        return true;
    }
}

/// @notice Minimal mock Aave V3 Pool for local tests.
/// Stores positions directly in 8-decimal USD base units and derives the
/// health factor with the same formula Aave uses:
/// HF = totalCollateralBase * liquidationThreshold / totalDebtBase.
contract MockPool {
    MockUSDC public immutable USDC;
    uint256 public wethPriceUsd8 = 165924362662; // $1,659.24 (live oracle, 2026-11-28)
    uint256 public constant LT_BPS = 8500; // WETH liquidation threshold
    uint256 public constant LTV_BPS = 8350; // WETH loan-to-value

    struct Position {
        uint256 collateralBase; // 8dp USD
        uint256 debtBase; // 8dp USD
    }

    mapping(address => Position) public positions;

    constructor(MockUSDC usdc_) {
        USDC = usdc_;
    }

    function setWethPriceUsd8(uint256 price_) external {
        wethPriceUsd8 = price_;
    }

    /// @notice Directly set a position (test setup: mirrors a real Aave state).
    function setPosition(address user, uint256 collateralBase, uint256 debtBase) external {
        positions[user] = Position(collateralBase, debtBase);
    }

    function getUserAccountData(address user)
        external
        view
        returns (
            uint256 totalCollateralBase,
            uint256 totalDebtBase,
            uint256 availableBorrowsBase,
            uint256 currentLiquidationThreshold,
            uint256 ltv,
            uint256 healthFactor
        )
    {
        Position memory p = positions[user];
        totalCollateralBase = p.collateralBase;
        totalDebtBase = p.debtBase;
        currentLiquidationThreshold = LT_BPS;
        ltv = LTV_BPS;
        uint256 maxBorrow = (p.collateralBase * LT_BPS) / 10_000;
        availableBorrowsBase = maxBorrow > p.debtBase ? maxBorrow - p.debtBase : 0;
        if (p.debtBase == 0) {
            healthFactor = type(uint256).max;
        } else {
            healthFactor = (p.collateralBase * LT_BPS * 1e18) / (10_000 * p.debtBase);
        }
    }

    function supply(address, uint256 amount, address onBehalfOf, uint16) external {
        // Test mock: treat every supplied asset as WETH at the stored price.
        uint256 added = (amount * wethPriceUsd8) / 1e18;
        positions[onBehalfOf].collateralBase += added;
    }

    function borrow(address, uint256 amount, uint256, uint16, address onBehalfOf) external {
        // amount is USDC 6dp -> base 8dp: * 100.
        positions[onBehalfOf].debtBase += amount * 100;
    }

    function repay(address, uint256 amount, uint256, address onBehalfOf) external returns (uint256) {
        // Pull USDC from the caller (the Rescuer), reduce debt.
        require(USDC.transferFrom(msg.sender, address(this), amount), "PullFailed");
        uint256 debtToken = positions[onBehalfOf].debtBase / 100;
        uint256 applied = amount > debtToken ? debtToken : amount;
        positions[onBehalfOf].debtBase -= applied * 100;
        return applied;
    }
}
