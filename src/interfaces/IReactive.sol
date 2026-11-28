// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @notice Minimal reactive-contract interface, hand-written from the public
/// docs at dev.reactive.network ("Reactive Contracts" / "Reacting To Events").
/// @dev Deliberately NOT imported from reactive-lib.
interface IReactive {
    /// @notice Normalised form of an EVM log, as delivered to react().
    /// data holds the ABI-encoded non-indexed parameters only.
    /// opCode is how many topics the original log had.
    struct LogRecord {
        uint256 chainId;
        address contractAddress;
        uint256 topic0;
        uint256 topic1;
        uint256 topic2;
        uint256 topic3;
        bytes data;
        uint256 blockNumber;
        uint256 opCode;
        uint256 blockHash;
        uint256 txHash;
        uint256 logIndex;
    }

    function react(LogRecord memory log_) external;
}
