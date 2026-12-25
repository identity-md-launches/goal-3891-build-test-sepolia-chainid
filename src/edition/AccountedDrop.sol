// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {WhatWorldDrop} from "../WhatWorldDrop.sol";
import {IBrokerLedger} from "../interfaces/IBrokerLedger.sol";

/// @notice What World with an embedded broker ledger. Pending push payments remain separate.
/// @dev Self-calls to credit record ETH already held here. Only mint and buy issue those calls.
contract AccountedDrop is WhatWorldDrop, IBrokerLedger {
    address public immutable buybackBurner;
    mapping(address party => uint256 amount) public balances;

    event Credited(address indexed from, address indexed party, uint256 amount);
    event BrokerWithdrawn(address indexed party, uint256 amount);
    event BuybackReleased(address indexed caller, address indexed buybackBurner, uint256 amount);

    error InvalidBurner(address burner);
    error ZeroAmount();

    constructor(
        address renderer_,
        address ops_,
        address artist_,
        address infrastructure_,
        address treasury_,
        address burner_
    ) WhatWorldDrop(address(this), renderer_, ops_, artist_, infrastructure_, treasury_) {
        if (burner_ == address(0)) revert ZeroAddress();
        if (burner_.code.length == 0) revert InvalidBurner(burner_);
        buybackBurner = burner_;
    }

    /// @dev Settlement holds the shared lock already. No external interaction here.
    function credit(address party) external payable override {
        if (msg.sender != address(this) || !_isLocked()) revert NotAuthorized();
        if (party == address(0)) revert ZeroAddress();
        if (msg.value == 0) revert ZeroAmount();
        balances[party] += msg.value;
        emit Credited(msg.sender, party, msg.value);
    }

    /// @notice Claim broker credits only. Use withdraw() for refused push payments.
    function withdrawBroker() external nonReentrant {
        if (msg.sender == BUYBACK) revert NotAuthorized();
        uint256 amount = _takeBalance(msg.sender);
        emit BrokerWithdrawn(msg.sender, amount);
        _send(msg.sender, amount);
    }

    /// @notice Anyone can forward the BUYBACK bucket. IMD purchase and burn are the burner's responsibility.
    function releaseBuyback() external nonReentrant {
        uint256 amount = _takeBalance(BUYBACK);
        emit BuybackReleased(msg.sender, buybackBurner, amount);
        _send(buybackBurner, amount);
    }

    function _takeBalance(address party) private returns (uint256 amount) {
        amount = balances[party];
        if (amount == 0) revert NothingToWithdraw();
        balances[party] = 0;
    }

    function _send(address recipient, uint256 amount) private {
        (bool ok,) = payable(recipient).call{value: amount}("");
        if (!ok) revert TransferFailed();
    }
}
