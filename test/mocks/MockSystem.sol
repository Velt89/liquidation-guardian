// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { ISystemContract } from "../../src/interfaces/ISystemContract.sol";

/// @notice Payment interface a reactive / callback contract exposes so the
/// service provider can collect fees from its balance (AbstractPayer
/// semantics, dev.reactive.network/economy).
interface IPayer {
    function pay(uint256 amount) external;
    function coverDebt() external;
}

/// @notice Minimal mock of the Reactive system contract, for local tests only.
/// Records subscriptions and callback requests so tests can assert on them
/// and deliver the callback manually. This is OUR mock — not the legacy
/// reactive-test-lib (which targets the old 0xfffFfF system contract and
/// the retired ReactVM model, not current Omni).
/// @dev Unlike Phase 1, this mock also simulates the fee accounting from
/// dev.reactive.network/economy: charges consume reserves before debt
/// accrues, depositTo() settles debt first then adds reserves, and when
/// reserves are empty a charge calls pay() on the contract to collect from
/// its balance. If pay() reverts (insufficient balance) the debt stands —
/// that is exactly the stranding bug the Phase 1 code had.
contract MockSystem is ISystemContract {
    struct Subscription {
        uint256 chainId;
        address contract_;
        uint256 topic0;
        uint256 topic1;
        uint256 topic2;
        uint256 topic3;
    }

    Subscription[] public subscriptions;
    CallbackConfiguration_V_1_0 public lastCallback;
    uint256 public callbackCount;

    mapping(address => uint256) public debt;
    mapping(address => uint256) public reserves;

    event Subscribed(uint256 chainId, address contract_, uint256 topic0);
    event CallbackRequested(uint256 chainId, address recipient, uint64 gasLimit);
    event Deposited(address indexed contract_, uint256 amount);
    event Charged(address indexed contract_, uint256 amount, uint256 debtAfter);

    /// @notice Incoming plain transfers (e.g. from a contract's pay() /
    /// coverDebt()) settle the sender's debt first, remainder becomes
    /// reserves — the same rule as depositTo(). This is how the real
    /// system contract credits a payment: the payment itself clears the
    /// debt, the payer does not clear it.
    receive() external payable {
        _settle(msg.sender, msg.value);
    }

    function _settle(address contract_, uint256 amount) internal {
        uint256 d = debt[contract_];
        if (d > 0) {
            if (amount >= d) {
                amount -= d;
                debt[contract_] = 0;
            } else {
                debt[contract_] = d - amount;
                amount = 0;
            }
        }
        reserves[contract_] += amount;
    }

    function subscribe(uint256 chainId_, address contract_, uint256 topic0_, uint256 topic1_, uint256 topic2_, uint256 topic3_)
        external
    {
        subscriptions.push(Subscription(chainId_, contract_, topic0_, topic1_, topic2_, topic3_));
        emit Subscribed(chainId_, contract_, topic0_);
    }

    function unsubscribe(uint256 chainId_, address contract_, uint256 topic0_, uint256 topic1_, uint256 topic2_, uint256 topic3_)
        external
    {
        for (uint256 i = 0; i < subscriptions.length; i++) {
            if (
                subscriptions[i].chainId == chainId_ && subscriptions[i].contract_ == contract_
                    && subscriptions[i].topic0 == topic0_
            ) {
                subscriptions[i] = subscriptions[subscriptions.length - 1];
                subscriptions.pop();
                break;
            }
        }
    }

    function requestCallback(CallbackVersion, bytes memory) external {}

    function requestCallbackV_1_0(CallbackConfiguration_V_1_0 memory config_) external {
        lastCallback = config_;
        callbackCount += 1;
        emit CallbackRequested(config_.chainId, config_.recipient, config_.gasLimit);
    }

    /// @notice Primary funding route: settles outstanding debt first, then
    /// adds the remainder to reserves.
    function depositTo(address contract_) external payable {
        _settle(contract_, msg.value);
        emit Deposited(contract_, msg.value);
    }

    /// @notice Test helper: simulate a fee charge against a contract.
    /// Reserves pay first; the shortfall becomes debt, then the system
    /// calls pay() on the contract to collect it from its balance. The
    /// payment itself settles the debt (see receive()); if pay() reverts,
    /// the debt stands.
    function charge(address payer, uint256 amount) external {
        uint256 fromReserves = reserves[payer] >= amount ? amount : reserves[payer];
        reserves[payer] -= fromReserves;
        uint256 remainder = amount - fromReserves;
        if (remainder > 0) {
            debt[payer] += remainder;
            try IPayer(payer).pay(remainder) {
                // receive() settled the debt on payment; nothing to do.
            } catch {
                // pay() reverted (e.g. insufficient balance): debt stands.
            }
        }
        emit Charged(payer, amount, debt[payer]);
    }

    function subscriptionCount() external view returns (uint256) {
        return subscriptions.length;
    }
}

/// @notice Minimal mock callback proxy: delivers a payload to a target.
/// msg.sender inside the target is this contract, exactly like the real
/// proxy. The test passes the reactive contract's address as the first
/// payload argument, which is what the real network injects.
/// @dev Also simulates the proxy-side fee accounting (same rules as the
/// system contract, dev.reactive.network/economy): reserves, debt,
/// depositTo(), and charge() that collects via pay().
contract MockCallbackProxy {
    mapping(address => uint256) public debt;
    mapping(address => uint256) public reserves;

    event Deposited(address indexed contract_, uint256 amount);
    event Charged(address indexed contract_, uint256 amount, uint256 debtAfter);

    /// @notice Same rule as the system mock: incoming plain transfers
    /// settle the sender's debt first, remainder becomes reserves.
    receive() external payable {
        _settle(msg.sender, msg.value);
    }

    function _settle(address contract_, uint256 amount) internal {
        uint256 d = debt[contract_];
        if (d > 0) {
            if (amount >= d) {
                amount -= d;
                debt[contract_] = 0;
            } else {
                debt[contract_] = d - amount;
                amount = 0;
            }
        }
        reserves[contract_] += amount;
    }

    function deliver(address target, bytes memory payload) external returns (bool ok, bytes memory ret) {
        (ok, ret) = target.call(payload);
    }

    function depositTo(address contract_) external payable {
        _settle(contract_, msg.value);
        emit Deposited(contract_, msg.value);
    }

    function charge(address payer, uint256 amount) external {
        uint256 fromReserves = reserves[payer] >= amount ? amount : reserves[payer];
        reserves[payer] -= fromReserves;
        uint256 remainder = amount - fromReserves;
        if (remainder > 0) {
            debt[payer] += remainder;
            try IPayer(payer).pay(remainder) {
                // receive() settled the debt on payment; nothing to do.
            } catch {
                // pay() reverted (e.g. insufficient balance): debt stands.
            }
        }
        emit Charged(payer, amount, debt[payer]);
    }
}
