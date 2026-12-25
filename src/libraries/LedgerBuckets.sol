// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @title LedgerBuckets
/// @notice Shared bucket keys of BrokerLedger.
library LedgerBuckets {
    /// @notice Key of the IMD Buyback & Burn bucket in `BrokerLedger.balances`.
    ///         It is a hash-derived address with no known private key, so only
    ///         `BrokerLedger.releaseBuyback()` can move it (to the immutable buybackBurner).
    address internal constant BUYBACK = address(uint160(uint256(keccak256("whatworld.drop002.ledger.BUYBACK"))));
}
