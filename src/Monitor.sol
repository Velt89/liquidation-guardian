// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { IPoolMinimal } from "./interfaces/IPoolMinimal.sol";

/// @title Monitor — Aave health-factor watchdog on Base Sepolia
/// @notice Reads a user's Aave V3 health factor and emits HealthDropped
/// whenever it is below threshold. Anyone may call checkHealth(); the call
/// costs gas, so in the demo the operator calls it after pushing the
/// position down (borrow more USDC). Aave emits no "health factor dropped"
/// event of its own, and a Reactive contract cannot cheaply read Aave state
/// on the destination chain — this contract is the explicit on-chain
/// trigger the Reactive contract subscribes to.
/// @dev Health factor is 1e18-scaled (1.20e18 == 1.20). With no debt Aave
/// returns type(uint256).max, which is never below threshold.
contract Monitor {
    IPoolMinimal public immutable POOL;

    /// @notice Health factor below this triggers an alert. 1.20e18 == HF 1.20.
    uint256 public constant THRESHOLD = 1.20 ether;

    event HealthDropped(
        address indexed user,
        uint256 indexed healthFactor,
        uint256 totalCollateralBase,
        uint256 totalDebtBase,
        uint256 timestamp
    );

    constructor(address pool_) {
        require(pool_ != address(0), "ZeroPool");
        POOL = IPoolMinimal(pool_);
    }

    /// @notice Read the user's health factor from Aave.
    function healthFactorOf(address user) public view returns (uint256) {
        (, , , , , uint256 hf) = POOL.getUserAccountData(user);
        return hf;
    }

    /// @notice Emit HealthDropped if the user's HF is below threshold.
    /// Emits on EVERY qualifying call (no dedup here — dedup lives in the
    /// Reactive contract, where state is cheap and the decision is made).
    function checkHealth(address user) external {
        (
            uint256 collateralBase,
            uint256 debtBase,
            ,
            ,
            ,
            uint256 hf
        ) = POOL.getUserAccountData(user);
        if (hf < THRESHOLD) {
            emit HealthDropped(user, hf, collateralBase, debtBase, block.timestamp);
        }
    }
}
