// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @notice Minimal interface for a Reactive callback proxy on a destination
/// chain, hand-written from the public docs at dev.reactive.network
/// ("Economy & System Interactions" / "Debugging").
/// @dev The proxy shares the system contract's accounting logic, so the
/// method names are the same on either side: charges consume reserves
/// before debt accrues, and depositTo() settles debt first, then adds to
/// reserves. A direct transfer to a callback contract raises only its
/// balance — it settles nothing on its own; the contract must expose
/// pay() / coverDebt() (see AbstractPayer semantics in the docs).
/// Current Omni proxy on Base Sepolia: 0x476F44b11F5C942c58f4c8E3d0300E5710743585
/// (218 bytes; _gasPriceCoeffPer1000=1100, _extraGas=80000, _maxChargeGas=50000).
/// The legacy proxy 0xa6eA49Ed671B8a4dfCDd34E36b7a75Ac79B8A5a6 (6,312 bytes)
/// has fee getters that revert — do NOT use it.
interface ICallbackProxy {
    function debt(address contract_) external view returns (uint256);

    function reserves(address contract_) external view returns (uint256);

    /// @notice Credit reserves (settles outstanding debt first). Payable in
    /// the destination chain's native token (ETH on Base Sepolia).
    function depositTo(address contract_) external payable;
}
