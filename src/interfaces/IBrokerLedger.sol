// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @title IBrokerLedger
/// @notice The part of BrokerLedger that WhatWorldDrop calls.
interface IBrokerLedger {
    /// @notice Adds `msg.value` to `balances[party]`.
    function credit(address party) external payable;
}
