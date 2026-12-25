// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {AccountedDrop} from "./edition/AccountedDrop.sol";
import {PlateRenderer} from "./render/PlateRenderer.sol";

/// @title What World — The Perfect Sphere of the Trinity
/// @notice Sepolia edition WWD2: an accounted drop and its immutable on-chain SVG renderer.
contract WhatWorldEdition is AccountedDrop, PlateRenderer {
    address public constant SEPOLIA_TREASURY = 0x4e0fA57Bde726079356537E2F34d671E9F41ADbc;

    error UnclaimablePayee(address payee);

    /// @param ops_ Proof House operations recipient.
    /// @param artist_ Artist tithe recipient.
    /// @param infrastructure_ Open infrastructure revenue recipient.
    /// @param burner_ IMD buyback and burn contract (must have code).
    constructor(address ops_, address artist_, address infrastructure_, address burner_)
        AccountedDrop(address(this), ops_, artist_, infrastructure_, SEPOLIA_TREASURY, burner_)
    {
        _checkPayee(ops_);
        _checkPayee(artist_);
        _checkPayee(infrastructure_);
        _checkPayee(burner_);
    }

    function _checkBroker(address broker) internal view override {
        super._checkBroker(broker);
        if (broker == artPointer) revert InvalidBroker(broker);
    }

    function _checkPayee(address payee) private view {
        if (payee == address(this) || payee == BUYBACK || payee == artPointer) {
            revert UnclaimablePayee(payee);
        }
    }
}
