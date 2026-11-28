// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { IReactive } from "./interfaces/IReactive.sol";
import { ISystemContract } from "./interfaces/ISystemContract.sol";

/// @title ReactiveGuardian — Reactive (Lasna) side of the Liquidation Guardian
/// @notice Subscribes to Monitor.HealthDropped on Base Sepolia (84532).
/// On a qualifying event it asks the system contract for a callback to the
/// Rescuer on Base Sepolia, which repays part of the debt.
/// @dev Mirrors the public Reactive Omni pattern (dev.reactive.network):
/// SYSTEM at 0x8888..., subscribe() in the constructor, react() guarded by
/// onlySystem, callbacks via requestCallbackV_1_0(). The interfaces are
/// hand-written in src/interfaces/ (NOT imported from reactive-lib).
/// react() NEVER reverts on a non-matching log: the docs warn a revert
/// still bills gas and emits ReactiveContractReverted. It just returns.
/// @dev Payments (dev.reactive.network/economy, AbstractPayer semantics):
/// the system contract charges this contract for react() execution. Charges
/// consume reserves (funded via SYSTEM.depositTo — the PRIMARY route)
/// before debt accrues. When reserves are empty the system calls pay() on
/// this contract, which hands over balance. A balance sitting here settles
/// nothing on its own, so pay() + coverDebt() exist: pay() is what the
/// system calls, coverDebt() is the manual wrapper the owner calls after
/// funding the contract directly. Both are deliberately minimal so the
/// charge fits the 50,000-gas payment budget.
contract ReactiveGuardian is IReactive {
    ISystemContract public constant SYSTEM =
        ISystemContract(payable(0x8888888888888888888888888888888888888888));

    /// @notice Wildcard topic value from the Reactive docs.
    uint256 public constant REACTIVE_IGNORE =
        0xa65f96fc951c35ead38878e0f0b7a3c744a6f5ccc1476b313353ce31712313ad;

    uint256 public constant ORIGIN_CHAIN_ID = 84532; // Base Sepolia
    uint256 public constant DEST_CHAIN_ID = 84532; // Base Sepolia

    /// @notice keccak256("HealthDropped(address,uint256,uint256,uint256,uint256)")
    uint256 public constant HEALTH_DROPPED_TOPIC =
        0xa261d77241d2b9846d8e4446ac0696f93bad1c0baaf217d03a2bd3845ffbd075;

    /// @notice keccak256("Rescued(address,uint256,uint256,uint256,bool)")
    /// One indexed param (user), so a rescue log is a LOG2 (opCode 2).
    /// Subscribing to it lets the Guardian clear its dedup state when a
    /// rescue lands, so a demo re-run works without a manual reset.
    uint256 public constant RESCUED_TOPIC =
        0xc9155810c8768647ec5a7798d34aa556776b5e71d66008911f4dc887afe38c8f;

    /// @notice Gas limit requested for the rescue callback. Docs example uses
    /// 1,000,000; minimum deliverable is 100,000. The proxy withholds
    /// overhead, so this headroom matters.
    uint64 public constant CALLBACK_GAS_LIMIT = 1_000_000;

    /// @notice Health factor below this triggers a rescue. 1.20e18 == HF 1.20.
    uint256 public constant THRESHOLD = 1.20 ether;

    address public immutable MONITOR;
    address public owner;
    address public rescuer;

    /// @notice Last health factor a callback was requested for, per user.
    /// Dedup: an identical re-emitted alert (same HF, e.g. repeated pokes
    /// of Monitor.checkHealth) does not request a second callback. A
    /// worsening HF always triggers. A Rescued event from the Rescuer
    /// clears it automatically (see react() route 1), so a demo re-run
    /// works; resetAlert() remains as the manual fallback.
    mapping(address => uint256) public lastAlertHf;

    event CallbackRequested(address indexed user, uint256 indexed healthFactor, address indexed rescuer);
    event RescuerSet(address indexed rescuer);
    event AlertReset(address indexed user);
    event AlertCleared(address indexed user);
    event DebtCovered(uint256 amount);

    modifier onlySystem() {
        require(msg.sender == address(SYSTEM), "NotAuthorized");
        _;
    }

    modifier onlyOwner() {
        require(msg.sender == owner, "NotOwner");
        _;
    }

    /// @notice Payable so the contract can be funded with lREACT at deploy.
    /// @dev Subscribes in the constructor. The Monitor must already be
    /// deployed; the Rescuer is set afterwards via setRescuer() (it needs
    /// this contract's address, so the cycle breaks here, per the docs).
    constructor(address monitor_, address owner_) payable {
        require(monitor_ != address(0), "ZeroMonitor");
        require(owner_ != address(0), "ZeroOwner");
        MONITOR = monitor_;
        owner = owner_;
        SYSTEM.subscribe(
            ORIGIN_CHAIN_ID,
            monitor_,
            HEALTH_DROPPED_TOPIC,
            REACTIVE_IGNORE,
            REACTIVE_IGNORE,
            REACTIVE_IGNORE
        );
    }

    receive() external payable {}

    /// @notice Set the Rescuer and subscribe to its Rescued events, so a
    /// completed rescue clears the dedup state for that user (see react()).
    /// Re-setting unsubscribes the previous Rescuer first.
    function setRescuer(address rescuer_) external onlyOwner {
        require(rescuer_ != address(0), "ZeroRescuer");
        if (rescuer != address(0)) {
            SYSTEM.unsubscribe(
                ORIGIN_CHAIN_ID, rescuer, RESCUED_TOPIC, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE
            );
        }
        rescuer = rescuer_;
        SYSTEM.subscribe(
            ORIGIN_CHAIN_ID, rescuer_, RESCUED_TOPIC, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE
        );
        emit RescuerSet(rescuer_);
    }

    function resetAlert(address user) external onlyOwner {
        lastAlertHf[user] = 0;
        emit AlertReset(user);
    }

    /// @notice Pay the system contract from this contract's balance.
    /// Called BY the system contract when a fee is charged and reserves
    /// are empty. Minimal on purpose: a plain transfer, inside the 50,000
    /// gas payment budget. Anyone else calling it reverts.
    function pay(uint256 amount_) external {
        require(msg.sender == address(SYSTEM), "NotSystem");
        _pay(payable(msg.sender), amount_);
    }

    /// @notice Settle outstanding debt with the system contract from this
    /// contract's balance. Manual wrapper for the direct-funding fallback:
    /// transfer lREACT to this contract, then call coverDebt(). The
    /// PRIMARY funding route is SYSTEM.depositTo(address(this)), which
    /// settles debt without this contract's cooperation.
    function coverDebt() external onlyOwner {
        uint256 amount = SYSTEM.debt(address(this));
        _pay(payable(address(SYSTEM)), amount);
        emit DebtCovered(amount);
    }

    function _pay(address payable recipient_, uint256 amount_) internal {
        require(address(this).balance >= amount_, "Insufficient funds");
        if (amount_ > 0) {
            (bool success,) = recipient_.call{ value: amount_ }("");
            require(success, "Transfer failed");
        }
    }

    /// @inheritdoc IReactive
    function react(LogRecord memory log_) external onlySystem {
        // Route 1: a Rescued event from our Rescuer clears the dedup
        // state for that user, so a later drop to the same HF triggers
        // again (demo re-run without a manual resetAlert).
        if (
            log_.chainId == ORIGIN_CHAIN_ID && log_.contractAddress == rescuer && rescuer != address(0)
                && log_.topic0 == RESCUED_TOPIC && log_.opCode == 2 // LOG2: sig + user indexed
        ) {
            address rescuedUser = address(uint160(log_.topic1));
            lastAlertHf[rescuedUser] = 0;
            emit AlertCleared(rescuedUser);
            return;
        }
        // Route 2: only HealthDropped from our Monitor on Base Sepolia.
        if (
            log_.chainId != ORIGIN_CHAIN_ID ||
            log_.contractAddress != MONITOR ||
            log_.topic0 != HEALTH_DROPPED_TOPIC ||
            log_.opCode != 3 // LOG3: sig + user + hf indexed, rest in data
        ) {
            return;
        }
        address user = address(uint160(log_.topic1));
        uint256 hf = log_.topic2;
        if (hf >= THRESHOLD) return;
        if (rescuer == address(0)) return;
        if (hf == lastAlertHf[user]) return; // exact-duplicate alert
        lastAlertHf[user] = hf;

        // First payload arg is a placeholder address: the network overwrites
        // its first 160 bits with this contract's address, so the Rescuer
        // can authenticate the sender.
        bytes memory payload = abi.encodeWithSignature("rescue(address,address)", address(0), user);
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: DEST_CHAIN_ID,
                recipient: rescuer,
                gasLimit: CALLBACK_GAS_LIMIT,
                payload: payload
            })
        );
        emit CallbackRequested(user, hf, rescuer);
    }
}
