// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, Vm} from "forge-std/Test.sol";
import {WhatWorldDrop as Drop} from "../../src/WhatWorldDrop.sol";
import {AccountedDrop} from "../../src/edition/AccountedDrop.sol";
import {MockRenderer, GasGuzzler} from "../mocks/Mocks.sol";

contract MintBurner {
    receive() external payable {}
}

contract RetryReceiver {
    bool public open;

    function resume() external {
        open = true;
    }

    receive() external payable {
        require(open);
    }
}

contract MintProbe {
    uint256 public blocked;

    receive() external payable {
        // Funded in setUp so the nested mint can actually pay full price.
        (bool ok, bytes memory reason) = msg.sender.call{value: 0.12 ether}(abi.encodeCall(Drop.mint, (address(this))));
        require(!ok && bytes4(reason) == Drop.Reentrancy.selector);
        ++blocked;
    }
}

contract MintTest is Test {
    uint256 private constant PRICE = 0.12 ether;
    bytes32 private constant SHARE = keccak256("Share(uint256,uint8,address,uint256)");
    address private constant BUCKET = address(uint160(uint256(keccak256("whatworld.drop002.ledger.BUYBACK"))));

    AccountedDrop private drop;
    RetryReceiver private retry;
    GasGuzzler private guzzler;
    MintProbe private probe;
    address private burner;
    address private minter;
    address private broker;
    address[11] private parties;
    address[4] private destinations; // ops, artist, infrastructure, treasury

    struct Allocation {
        Drop.Role role;
        address payee;
        uint256 bps;
        bool credit;
    }

    struct PayeeState {
        uint256 cash;
        uint256 pending;
        uint256 ledger;
        uint256 tokens;
    }

    struct Snapshot {
        PayeeState[11] accounts;
        uint256 custody;
        uint256 supply;
        uint256 callbacks;
    }

    function setUp() public {
        retry = new RetryReceiver();
        guzzler = new GasGuzzler();
        probe = new MintProbe();
        burner = address(new MintBurner());
        minter = makeAddr("minter");
        broker = makeAddr("broker");
        parties = [
            minter,
            broker,
            makeAddr("ops"),
            makeAddr("artist"),
            makeAddr("infra"),
            makeAddr("treasury"),
            address(retry),
            address(guzzler),
            address(probe),
            BUCKET,
            burner
        ];
        for (uint256 i; i < 9; ++i) {
            vm.deal(parties[i], 50 ether);
        }
    }

    function _deploy(address ops, address artist, address infra, address treasury) private {
        destinations = [ops, artist, infra, treasury];
        drop = new AccountedDrop(address(new MockRenderer()), ops, artist, infra, treasury, burner);
        assertEq(drop.BUYBACK(), BUCKET);
        assertEq(address(drop.ledger()), address(drop));
    }

    function _standard() private {
        _deploy(parties[2], parties[3], parties[4], parties[5]);
    }

    function _model(address original) private view returns (Allocation[6] memory a) {
        a[0] = Allocation(Drop.Role.Ops, destinations[0], 500, false);
        a[1] = Allocation(Drop.Role.Buyback, BUCKET, 500, true);
        a[2] = Allocation(Drop.Role.Artist, destinations[1], 200, false);
        if (original == address(0)) {
            a[3] = Allocation(Drop.Role.BrokerlessBuyback, BUCKET, 1500, true);
            a[4] = Allocation(Drop.Role.BrokerlessTreasury, destinations[3], 2000, false);
        } else {
            a[3] = Allocation(Drop.Role.BrokerLedger, original, 1500, true);
            a[4] = Allocation(Drop.Role.BrokerDirect, original, 2000, false);
        }
        a[5] = Allocation(Drop.Role.Infrastructure, destinations[2], 5300, false);
    }

    function _account(address who) private view returns (PayeeState memory) {
        return PayeeState(who.balance, drop.pending(who), drop.balances(who), drop.balanceOf(who));
    }

    function _snapshot() private view returns (Snapshot memory s) {
        for (uint256 i; i < parties.length; ++i) {
            s.accounts[i] = _account(parties[i]);
        }
        s.custody = address(drop).balance;
        s.supply = drop.totalSupply();
        s.callbacks = probe.blocked();
    }

    function _shares(Vm.Log[] memory logs, uint256 id, Allocation[6] memory a) private view {
        bool[6] memory seen;
        uint256 totalBps;
        for (uint256 i; i < logs.length; ++i) {
            Vm.Log memory entry = logs[i];
            if (entry.emitter != address(drop) || entry.topics.length == 0 || entry.topics[0] != SHARE) continue;
            assertEq(entry.topics.length, 4);
            assertEq(uint256(entry.topics[1]), id);
            uint256 j;
            while (j < 6 && uint256(entry.topics[2]) != uint256(a[j].role)) ++j;
            require(j < 6 && !seen[j], "unexpected or repeated Share");
            seen[j] = true;
            assertEq(entry.topics[3], bytes32(uint256(uint160(a[j].payee))));
            assertEq(entry.data.length, 32);
            assertEq(abi.decode(entry.data, (uint256)) * 10_000, PRICE * a[j].bps, "inexact Share");
            totalBps += a[j].bps;
        }
        assertEq(totalBps, 10_000, "missing Share");
    }

    function _expected(address who, Allocation[6] memory a) private view returns (PayeeState memory delta) {
        for (uint256 j; j < a.length; ++j) {
            if (a[j].payee != who) continue;
            uint256 amount = PRICE * a[j].bps / 10_000;
            assertEq(amount * 10_000, PRICE * a[j].bps);
            if (a[j].credit) {
                delta.ledger += amount;
            } else if ((who == address(retry) && !retry.open()) || (who == address(guzzler) && !guzzler.open())) {
                delta.pending += amount;
            } else {
                delta.cash += amount;
            }
        }
    }

    // An empty allocation array models a rejected mint. Iterate unique accounts,
    // including inactive recipients, so aliases never double count receipts.
    function _settlement(Snapshot memory beforeMint, address payer, Allocation[6] memory a) private view {
        uint256 received;
        uint256 retained;
        uint256 callbacks = beforeMint.callbacks;
        for (uint256 j; j < a.length; ++j) {
            if (a[j].payee == address(probe) && !a[j].credit) ++callbacks;
        }
        assertEq(probe.blocked(), callbacks, "nested mint guard");
        for (uint256 i; i < parties.length; ++i) {
            address who = parties[i];
            PayeeState memory old = beforeMint.accounts[i];
            PayeeState memory current = _account(who);
            PayeeState memory expected = _expected(who, a);
            uint256 cash = current.cash + (who == payer ? PRICE : 0) - old.cash;
            uint256 pending = current.pending - old.pending;
            uint256 ledger = current.ledger - old.ledger;
            assertEq(cash, expected.cash, "push receipts");
            assertEq(pending, expected.pending, "deferred pushes");
            assertEq(ledger, expected.ledger, "ledger credits");
            assertEq(current.tokens, old.tokens + (who == payer ? 1 : 0));
            received += cash;
            retained += pending + ledger;
        }
        assertEq(received + retained, payer == address(0) ? 0 : PRICE, "wei conservation");
        assertEq(address(drop).balance, beforeMint.custody + retained, "custody");
        assertEq(drop.pending(address(drop)), 0);
        assertEq(drop.balances(address(drop)), 0);
        assertEq(drop.balanceOf(address(drop)), 0);
    }

    function _mint(address payer, address original) private {
        Snapshot memory s = _snapshot();
        Allocation[6] memory a = _model(original);
        uint256 id = s.supply + 1;
        assertEq(drop.originalBroker(id), address(0));
        vm.recordLogs();
        vm.prank(payer);
        uint256 minted = drop.mint{value: PRICE}(original);
        _shares(vm.getRecordedLogs(), id, a);
        assertEq(minted, id);
        assertEq(drop.totalSupply(), id);
        assertEq(drop.ownerOf(id), payer);
        assertEq(drop.originalBroker(id), original);
        _settlement(s, payer, a);
    }

    function _reject(address original, uint256 value, bytes memory reason) private {
        Snapshot memory s = _snapshot();
        vm.expectRevert(reason);
        vm.prank(minter);
        drop.mint{value: value}(original);
        Allocation[6] memory empty;
        _settlement(s, address(0), empty);
        assertEq(drop.totalSupply(), s.supply);
        assertEq(drop.originalBroker(s.supply + 1), address(0));
        vm.expectRevert(abi.encodeWithSelector(Drop.NonexistentToken.selector, s.supply + 1));
        drop.ownerOf(s.supply + 1);
    }

    function test_distinctPayeesAllBranches() public {
        _standard();
        _mint(minter, broker);
        _mint(minter, minter);
        _mint(minter, address(0));
        assertEq(drop.balances(BUCKET), 0.036 ether);
        assertEq(drop.balances(broker), 0.018 ether);
        assertEq(drop.balances(minter), 0.018 ether);
        assertEq(address(drop).balance, 0.072 ether);
    }

    function test_allPushesToPayer() public {
        _deploy(minter, minter, minter, minter);
        _mint(minter, minter);
        _mint(minter, address(0));
        assertEq(minter.balance, 50 ether - 0.048 ether);
    }

    function _fuzzSetup(uint8[4] memory roles) private {
        _deploy(parties[roles[0] % 9], parties[roles[1] % 9], parties[roles[2] % 9], parties[roles[3] % 9]);
    }

    function testFuzz_named(uint8[4] memory roles, uint8 payer, uint8 offset) public {
        _fuzzSetup(roles);
        uint256 index = payer % 9;
        _mint(parties[index], parties[(index + 1 + offset % 8) % 9]);
    }

    function testFuzz_self(uint8[4] memory roles, uint8 payer) public {
        _fuzzSetup(roles);
        _mint(parties[payer % 9], parties[payer % 9]);
    }

    function testFuzz_brokerless(uint8[4] memory roles, uint8 payer) public {
        _fuzzSetup(roles);
        _mint(parties[payer % 9], address(0));
    }

    function test_deferralsAndIndependentClaims() public {
        address receiver = address(retry);
        _deploy(receiver, address(guzzler), address(probe), receiver);
        _mint(minter, receiver);
        _mint(minter, address(0));
        uint256 refused = 0.06 ether; // two ops, direct boost and treasury
        uint256 credit = 0.018 ether;
        uint256 artist = 0.0048 ether;
        assertEq(drop.pending(receiver), refused);
        assertEq(drop.balances(receiver), credit);
        assertEq(drop.pending(address(guzzler)), artist);
        assertEq(probe.blocked(), 2);

        Snapshot memory s = _snapshot();
        vm.expectRevert(Drop.TransferFailed.selector);
        vm.prank(receiver);
        drop.withdraw();
        vm.expectRevert(Drop.TransferFailed.selector);
        vm.prank(receiver);
        drop.withdrawBroker();
        Allocation[6] memory empty;
        _settlement(s, address(0), empty);

        uint256 cash = receiver.balance;
        retry.resume();
        vm.prank(receiver);
        drop.withdraw();
        assertEq(receiver.balance, cash + refused);
        assertEq(drop.pending(receiver), 0);
        assertEq(drop.balances(receiver), credit);
        vm.prank(receiver);
        drop.withdrawBroker();
        assertEq(receiver.balance, cash + refused + credit);
        assertEq(drop.balances(receiver), 0);
        vm.expectRevert(Drop.NothingToWithdraw.selector);
        vm.prank(receiver);
        drop.withdraw();
        vm.expectRevert(Drop.NothingToWithdraw.selector);
        vm.prank(receiver);
        drop.withdrawBroker();

        cash = address(guzzler).balance;
        guzzler.setOpen(true);
        guzzler.withdrawFrom(address(drop));
        assertEq(address(guzzler).balance, cash + artist);
        assertEq(drop.pending(address(guzzler)), 0);
        assertEq(drop.balances(BUCKET), 0.03 ether);
        drop.releaseBuyback();
        assertEq(burner.balance, 0.03 ether);
        assertEq(drop.balances(BUCKET), 0);
        assertEq(address(drop).balance, 0);
        _mint(minter, receiver);
    }

    function test_rejectionsPreserveExistingClaims() public {
        _deploy(address(retry), parties[3], parties[4], parties[5]);
        _mint(minter, broker);
        _wrongPayment(0);
        _wrongPayment(PRICE - 1);
        _wrongPayment(PRICE + 1);
        _reject(BUCKET, PRICE, abi.encodeWithSelector(Drop.InvalidBroker.selector, BUCKET));
        _reject(address(drop), PRICE, abi.encodeWithSelector(Drop.InvalidBroker.selector, address(drop)));
        assertEq(drop.ownerOf(1), minter);
        assertEq(drop.originalBroker(1), broker);
        _mint(minter, address(0));
    }

    function _wrongPayment(uint256 value) private {
        _reject(broker, value, abi.encodeWithSelector(Drop.WrongPayment.selector, value, PRICE));
    }

    function testFuzz_wrongPayment(uint64 value) public {
        _standard();
        _mint(minter, broker);
        _wrongPayment(value == PRICE ? PRICE + 1 : value);
    }

    function _participants(uint256 id) private view returns (address payer, address original) {
        payer = id % 2 == 0 ? minter : parties[2];
        original = id % 3 == 0 ? address(0) : id % 3 == 1 ? broker : payer;
    }

    // Use a fresh memory frame for each snapshot and log buffer in the supply loop.
    function checkNextMint(uint256 id) external {
        (address payer, address original) = _participants(id);
        _mint(payer, original);
        assertEq(drop.totalSupply(), id);
    }

    function test_fullSupplyAndSoldOut() public {
        _standard();
        assertEq(drop.totalSupply(), 0);
        for (uint256 id = 1; id <= 360; ++id) {
            this.checkNextMint(id);
        }
        _reject(broker, PRICE, abi.encodeWithSelector(Drop.SoldOut.selector));
        assertEq(drop.balanceOf(minter), 180);
        assertEq(drop.balanceOf(parties[2]), 180);
        for (uint256 id = 1; id <= 360; ++id) {
            (address payer, address original) = _participants(id);
            assertEq(drop.ownerOf(id), payer);
            assertEq(drop.originalBroker(id), original);
        }
    }
}
