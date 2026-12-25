// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IBrokerLedger} from "./interfaces/IBrokerLedger.sol";
import {LedgerBuckets} from "./libraries/LedgerBuckets.sol";

/// @title BrokerLedger
/// @notice Pull-payment ledger of What World Drop 002 (WWD2). Holds broker credits and the
///         IMD Buyback & Burn bucket. No owner, no setter, no pause, no upgrade.
/// @dev Invariant: address(this).balance == sum of balances[*] (plus any ETH force-sent).
contract BrokerLedger is IBrokerLedger {
    /// @notice Bucket key of the IMD Buyback & Burn balance.
    address public constant BUYBACK = LedgerBuckets.BUYBACK;

    /// @notice Receives the whole BUYBACK bucket on releaseBuyback(). Fixed at deploy.
    address public immutable buybackBurner;

    /// @notice Withdrawable wei per party (BUYBACK included).
    mapping(address party => uint256 amount) public balances;

    uint256 private _locked = 1;

    event Credited(address indexed from, address indexed party, uint256 amount);
    event Withdrawn(address indexed party, uint256 amount);
    event BuybackReleased(address indexed caller, address indexed buybackBurner, uint256 amount);

    error ZeroAddress();
    error ZeroAmount();
    error NothingToWithdraw();
    error TransferFailed();
    error Reentrancy();

    modifier nonReentrant() {
        if (_locked != 1) revert Reentrancy();
        _locked = 2;
        _;
        _locked = 1;
    }

    constructor(address buybackBurner_) {
        if (buybackBurner_ == address(0)) revert ZeroAddress();
        buybackBurner = buybackBurner_;
    }

    /// @notice Adds msg.value to balances[party]. Anyone may credit anyone.
    function credit(address party) external payable {
        if (party == address(0)) revert ZeroAddress();
        if (msg.value == 0) revert ZeroAmount();
        balances[party] += msg.value;
        emit Credited(msg.sender, party, msg.value);
    }

    /// @notice Pays the caller its whole balance (all remaining gas forwarded).
    function withdraw() external nonReentrant {
        uint256 amount = balances[msg.sender];
        if (amount == 0) revert NothingToWithdraw();
        balances[msg.sender] = 0;
        emit Withdrawn(msg.sender, amount);
        (bool ok,) = payable(msg.sender).call{value: amount}("");
        if (!ok) revert TransferFailed();
    }

    /// @notice Open to anyone: pays the whole BUYBACK bucket to buybackBurner.
    function releaseBuyback() external nonReentrant {
        uint256 amount = balances[BUYBACK];
        if (amount == 0) revert NothingToWithdraw();
        balances[BUYBACK] = 0;
        emit BuybackReleased(msg.sender, buybackBurner, amount);
        (bool ok,) = payable(buybackBurner).call{value: amount}("");
        if (!ok) revert TransferFailed();
    }
}
