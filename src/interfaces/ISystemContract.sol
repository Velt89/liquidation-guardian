// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @notice Minimal interface for the Reactive Network system contract,
/// hand-written from the public docs at dev.reactive.network
/// ("Reactive Contracts" / "Requesting Callbacks").
/// @dev Deliberately NOT imported from reactive-lib: this project defines
/// the few functions it needs so the interface is auditable in one place.
/// SYSTEM address on Lasna (and mainnet): 0x8888888888888888888888888888888888888888
interface ISystemContract {
    enum CallbackVersion {
        V_1_0
    }

    struct CallbackConfiguration_V_1_0 {
        uint256 chainId; // destination network
        address recipient; // target contract on the destination chain
        uint64 gasLimit; // execution gas limit
        bytes payload; // ABI-encoded function call
    }

    function subscribe(
        uint256 chainId_,
        address contract_,
        uint256 topic0_,
        uint256 topic1_,
        uint256 topic2_,
        uint256 topic3_
    ) external;

    function unsubscribe(
        uint256 chainId_,
        address contract_,
        uint256 topic0_,
        uint256 topic1_,
        uint256 topic2_,
        uint256 topic3_
    ) external;

    function requestCallback(CallbackVersion version_, bytes memory config_) external;

    function requestCallbackV_1_0(CallbackConfiguration_V_1_0 memory config_) external;

    /// @notice Fee accounting (dev.reactive.network/economy). Charges
    /// consume reserves before debt accrues; deposits settle debt first,
    /// then add to reserves. A contract never holds both at once.
    /// A direct transfer to a reactive contract raises only its balance —
    /// it settles nothing on its own.
    function debt(address contract_) external view returns (uint256);

    function reserves(address contract_) external view returns (uint256);

    /// @notice Credit reserves (settles outstanding debt first). Payable in
    /// the chain's native token (lREACT on Lasna). Primary funding route.
    function depositTo(address contract_) external payable;
}
