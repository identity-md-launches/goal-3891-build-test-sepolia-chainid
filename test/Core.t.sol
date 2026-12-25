// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {BrokerLedger} from "../src/BrokerLedger.sol";
import {WhatWorldDrop} from "../src/WhatWorldDrop.sol";
import {Base64} from "../src/libraries/Base64.sol";
import {LibString} from "../src/libraries/LibString.sol";
import {MockRenderer, RejectingReceiver, GasGuzzler, ReentrantReceiver, NftHolder, NoHook} from "./mocks/Mocks.sol";

contract CoreTest is Test {
    BrokerLedger internal ledger;
    WhatWorldDrop internal drop;
    MockRenderer internal renderer;

    address internal burner = makeAddr("buybackBurner");
    address internal ops = makeAddr("ops");
    address internal artist = makeAddr("artist");
    address internal infra = makeAddr("infrastructure");
    address internal treasury = makeAddr("treasury");
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal carol = makeAddr("carol");
    address internal broker = makeAddr("broker");
    address internal broker2 = makeAddr("broker2");

    address internal BUYBACK;
    uint256 internal constant PRICE = 0.12 ether;

    function setUp() public {
        renderer = new MockRenderer();
        ledger = new BrokerLedger(burner);
        drop = new WhatWorldDrop(address(ledger), address(renderer), ops, artist, infra, treasury);
        BUYBACK = ledger.BUYBACK();
        vm.deal(alice, 1_000 ether);
        vm.deal(bob, 1_000_000_000 ether);
        vm.deal(carol, 1_000 ether);
    }

    // ------------------------------------------------------------------ helpers

    function _mint(address who, address b) internal returns (uint256 id) {
        vm.prank(who);
        id = drop.mint{value: PRICE}(b);
    }

    function _list(address who, uint256 id, uint256 price) internal {
        vm.prank(who);
        drop.list(id, price);
    }

    // ------------------------------------------------------------------ constants & config

    function test_constants() public view {
        assertEq(drop.MAX_SUPPLY(), 360);
        assertEq(drop.PRICE(), 0.12 ether);
        assertEq(drop.symbol(), "WWD2");
        assertEq(drop.name(), unicode"What World — The Perfect Sphere of the Trinity");
        assertEq(
            drop.MINT_OPS_BPS() + drop.MINT_BUYBACK_BPS() + drop.MINT_ARTIST_BPS() + drop.MINT_BROKER_LEDGER_BPS()
                + drop.MINT_BROKER_DIRECT_BPS() + drop.MINT_INFRASTRUCTURE_BPS(),
            10_000
        );
        assertEq(
            drop.RESALE_SELLER_BPS() + drop.RESALE_BROKER_BPS() + drop.RESALE_ARTIST_BPS()
                + drop.RESALE_GRANDFATHER_BPS(),
            10_000
        );
        assertEq(drop.BUYBACK(), ledger.BUYBACK());
        assertEq(address(drop.ledger()), address(ledger));
        assertEq(address(drop.renderer()), address(renderer));
        assertEq(drop.ops(), ops);
        assertEq(drop.artist(), artist);
        assertEq(drop.infrastructure(), infra);
        assertEq(drop.treasury(), treasury);
        assertEq(ledger.buybackBurner(), burner);
        assertEq(PRICE % drop.PRICE_UNIT(), 0);
    }

    function test_constructorsRejectZero() public {
        vm.expectRevert(BrokerLedger.ZeroAddress.selector);
        new BrokerLedger(address(0));
        address r = address(renderer);
        address l = address(ledger);
        vm.expectRevert(WhatWorldDrop.ZeroAddress.selector);
        new WhatWorldDrop(address(0), r, ops, artist, infra, treasury);
        vm.expectRevert(WhatWorldDrop.ZeroAddress.selector);
        new WhatWorldDrop(l, address(0), ops, artist, infra, treasury);
        vm.expectRevert(WhatWorldDrop.ZeroAddress.selector);
        new WhatWorldDrop(l, r, address(0), artist, infra, treasury);
        vm.expectRevert(WhatWorldDrop.ZeroAddress.selector);
        new WhatWorldDrop(l, r, ops, address(0), infra, treasury);
        vm.expectRevert(WhatWorldDrop.ZeroAddress.selector);
        new WhatWorldDrop(l, r, ops, artist, address(0), treasury);
        vm.expectRevert(WhatWorldDrop.ZeroAddress.selector);
        new WhatWorldDrop(l, r, ops, artist, infra, address(0));
    }

    function test_supportsInterface() public view {
        assertTrue(drop.supportsInterface(0x01ffc9a7));
        assertTrue(drop.supportsInterface(0x80ac58cd));
        assertTrue(drop.supportsInterface(0x5b5e139f));
        assertFalse(drop.supportsInterface(0xffffffff));
    }

    // ------------------------------------------------------------------ mint paths

    function test_mintWithBroker() public {
        uint256 id = _mint(alice, broker);
        assertEq(id, 1);
        assertEq(drop.ownerOf(1), alice);
        assertEq(drop.balanceOf(alice), 1);
        assertEq(drop.totalSupply(), 1);
        assertEq(drop.originalBroker(1), broker);

        assertEq(ops.balance, PRICE * 500 / 10_000);
        assertEq(artist.balance, PRICE * 200 / 10_000);
        assertEq(infra.balance, PRICE * 5_300 / 10_000);
        assertEq(broker.balance, PRICE * 2_000 / 10_000);
        assertEq(ledger.balances(broker), PRICE * 1_500 / 10_000);
        assertEq(ledger.balances(BUYBACK), PRICE * 500 / 10_000);
        assertEq(treasury.balance, 0);
        assertEq(address(drop).balance, 0);
        assertEq(address(ledger).balance, PRICE * 2_000 / 10_000);
        assertEq(
            ops.balance + artist.balance + infra.balance + broker.balance + address(ledger).balance, PRICE, "conserved"
        );
    }

    function test_mintNoBroker() public {
        _mint(alice, address(0));
        assertEq(drop.originalBroker(1), address(0));
        assertEq(ops.balance, PRICE * 500 / 10_000);
        assertEq(artist.balance, PRICE * 200 / 10_000);
        assertEq(infra.balance, PRICE * 5_300 / 10_000);
        assertEq(treasury.balance, PRICE * 2_000 / 10_000);
        assertEq(ledger.balances(BUYBACK), PRICE * 2_000 / 10_000);
        assertEq(address(drop).balance, 0);
        assertEq(
            ops.balance + artist.balance + infra.balance + treasury.balance + address(ledger).balance,
            PRICE,
            "conserved"
        );
    }

    function test_mintSelfBroker() public {
        uint256 before = alice.balance;
        _mint(alice, alice);
        assertEq(drop.originalBroker(1), alice);
        assertEq(alice.balance, before - PRICE + PRICE * 2_000 / 10_000);
        assertEq(ledger.balances(alice), PRICE * 1_500 / 10_000);
        vm.prank(alice);
        ledger.withdraw();
        assertEq(alice.balance, before - PRICE + PRICE * 3_500 / 10_000);
        assertEq(ledger.balances(alice), 0);
    }

    function test_mintEmitsShares() public {
        vm.expectEmit(true, true, true, true, address(drop));
        emit WhatWorldDrop.Share(1, WhatWorldDrop.Role.Ops, ops, PRICE * 500 / 10_000);
        vm.expectEmit(true, true, true, true, address(drop));
        emit WhatWorldDrop.Share(1, WhatWorldDrop.Role.Buyback, BUYBACK, PRICE * 500 / 10_000);
        vm.expectEmit(true, true, true, true, address(drop));
        emit WhatWorldDrop.Share(1, WhatWorldDrop.Role.BrokerLedger, broker, PRICE * 1_500 / 10_000);
        vm.expectEmit(true, true, true, true, address(drop));
        emit WhatWorldDrop.Share(1, WhatWorldDrop.Role.BrokerDirect, broker, PRICE * 2_000 / 10_000);
        vm.expectEmit(true, true, true, true, address(drop));
        emit WhatWorldDrop.Share(1, WhatWorldDrop.Role.Artist, artist, PRICE * 200 / 10_000);
        vm.expectEmit(true, true, true, true, address(drop));
        emit WhatWorldDrop.Share(1, WhatWorldDrop.Role.Infrastructure, infra, PRICE * 5_300 / 10_000);
        _mint(alice, broker);
    }

    function test_mintWrongPaymentReverts() public {
        vm.startPrank(alice);
        vm.expectRevert(abi.encodeWithSelector(WhatWorldDrop.WrongPayment.selector, PRICE - 1, PRICE));
        drop.mint{value: PRICE - 1}(broker);
        vm.expectRevert(abi.encodeWithSelector(WhatWorldDrop.WrongPayment.selector, PRICE + 1, PRICE));
        drop.mint{value: PRICE + 1}(broker);
        vm.expectRevert(abi.encodeWithSelector(WhatWorldDrop.WrongPayment.selector, 0, PRICE));
        drop.mint(broker);
        vm.stopPrank();
    }

    function test_mintInvalidBrokerReverts() public {
        vm.startPrank(alice);
        vm.expectRevert(abi.encodeWithSelector(WhatWorldDrop.InvalidBroker.selector, address(drop)));
        drop.mint{value: PRICE}(address(drop));
        vm.expectRevert(abi.encodeWithSelector(WhatWorldDrop.InvalidBroker.selector, address(ledger)));
        drop.mint{value: PRICE}(address(ledger));
        vm.expectRevert(abi.encodeWithSelector(WhatWorldDrop.InvalidBroker.selector, BUYBACK));
        drop.mint{value: PRICE}(BUYBACK);
        vm.stopPrank();
    }

    function test_mintAll360ThenSoldOut() public {
        vm.deal(alice, 360 * PRICE + 1 ether);
        for (uint256 i = 1; i <= 360; i++) {
            assertEq(_mint(alice, i % 2 == 0 ? broker : address(0)), i);
        }
        assertEq(drop.totalSupply(), 360);
        assertEq(drop.balanceOf(alice), 360);
        vm.prank(alice);
        vm.expectRevert(WhatWorldDrop.SoldOut.selector);
        drop.mint{value: PRICE}(broker);
        // 180 brokered, 180 broker-less mints
        assertEq(ledger.balances(broker), 180 * PRICE * 1_500 / 10_000);
        assertEq(ledger.balances(BUYBACK), 180 * PRICE * 500 / 10_000 + 180 * PRICE * 2_000 / 10_000);
        assertEq(address(drop).balance, 0);
    }

    // ------------------------------------------------------------------ pull fallback

    function test_rejectingBrokerGetsPending() public {
        RejectingReceiver r = new RejectingReceiver();
        _mint(alice, address(r));
        uint256 share = PRICE * 2_000 / 10_000;
        assertEq(drop.pending(address(r)), share);
        assertEq(address(drop).balance, share, "balance == sum(pending)");
        assertEq(infra.balance, PRICE * 5_300 / 10_000, "others still paid");
        // A rejecting recipient cannot withdraw either, but the funds stay claimable.
        vm.expectRevert(WhatWorldDrop.TransferFailed.selector);
        r.withdrawFrom(address(drop));
        assertEq(drop.pending(address(r)), share);
    }

    function test_gasGuzzlerGetsPendingThenWithdraws() public {
        GasGuzzler g = new GasGuzzler();
        _mint(alice, address(g));
        uint256 share = PRICE * 2_000 / 10_000;
        assertEq(drop.pending(address(g)), share);
        assertEq(address(drop).balance, share);
        g.setOpen(true);
        g.withdrawFrom(address(drop));
        assertEq(address(g).balance, share);
        assertEq(drop.pending(address(g)), 0);
        assertEq(address(drop).balance, 0);
    }

    function test_withdrawNothingReverts() public {
        vm.prank(alice);
        vm.expectRevert(WhatWorldDrop.NothingToWithdraw.selector);
        drop.withdraw();
    }

    function test_reentrantRecipientCannotReenter() public {
        ReentrantReceiver r = new ReentrantReceiver();
        r.setTarget(address(drop));
        _mint(alice, address(r));
        assertFalse(r.reentered());
        assertEq(r.attempts() + drop.pending(address(r)) > 0, true);
        assertEq(address(r).balance + drop.pending(address(r)), PRICE * 2_000 / 10_000);
    }

    // ------------------------------------------------------------------ grandfather record

    function test_originalBrokerIsPermanent() public {
        _mint(alice, broker);
        vm.prank(alice);
        drop.transferFrom(alice, bob, 1);
        _list(bob, 1, 1 ether);
        vm.prank(carol);
        drop.buy{value: 1 ether}(1, broker2);
        assertEq(drop.originalBroker(1), broker);
        assertEq(drop.ownerOf(1), carol);
        _mint(bob, address(0));
        assertEq(drop.originalBroker(2), address(0));
        assertEq(drop.originalBroker(1), broker);
    }

    // ------------------------------------------------------------------ resale escrow

    function test_listDelist() public {
        _mint(alice, broker);
        _list(alice, 1, 0.5 ether);
        assertEq(drop.ownerOf(1), address(drop));
        (address s, uint256 p) = drop.listings(1);
        assertEq(s, alice);
        assertEq(p, 0.5 ether);

        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(WhatWorldDrop.NotSeller.selector, bob));
        drop.delist(1);

        vm.prank(alice);
        drop.delist(1);
        assertEq(drop.ownerOf(1), alice);
        (s, p) = drop.listings(1);
        assertEq(s, address(0));
        assertEq(p, 0);

        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(WhatWorldDrop.NotListed.selector, 1));
        drop.delist(1);
    }

    function test_listByApprovedOperatorRecordsOwnerAsSeller() public {
        _mint(alice, broker);
        vm.prank(alice);
        drop.setApprovalForAll(bob, true);
        _list(bob, 1, 1 ether);
        (address s,) = drop.listings(1);
        assertEq(s, alice);
    }

    function test_listRejects() public {
        _mint(alice, broker);
        vm.startPrank(alice);
        vm.expectRevert(abi.encodeWithSelector(WhatWorldDrop.InvalidPrice.selector, 0));
        drop.list(1, 0);
        vm.expectRevert(abi.encodeWithSelector(WhatWorldDrop.InvalidPrice.selector, 10_001));
        drop.list(1, 10_001);
        vm.expectRevert(abi.encodeWithSelector(WhatWorldDrop.NonexistentToken.selector, 2));
        drop.list(2, 10_000);
        vm.stopPrank();
        vm.prank(bob);
        vm.expectRevert(WhatWorldDrop.NotAuthorized.selector);
        drop.list(1, 10_000);
        // already listed: owner is the contract, nobody can re-list
        _list(alice, 1, 10_000);
        vm.prank(alice);
        vm.expectRevert(WhatWorldDrop.NotAuthorized.selector);
        drop.list(1, 20_000);
    }

    function test_buyWithBrokerAndGrandfather() public {
        _mint(alice, broker);
        uint256 price = 2 ether;
        _list(alice, 1, price);
        uint256 a0 = alice.balance;
        uint256 art0 = artist.balance;
        uint256 g0 = broker.balance;

        vm.prank(bob);
        drop.buy{value: price}(1, broker2);

        assertEq(drop.ownerOf(1), bob);
        assertEq(alice.balance - a0, price * 9_000 / 10_000);
        assertEq(artist.balance - art0, price * 200 / 10_000);
        assertEq(ledger.balances(broker2), price * 250 / 10_000);
        assertEq(broker.balance - g0, price * 550 / 10_000);
        assertEq(address(drop).balance, 0);
        (address s,) = drop.listings(1);
        assertEq(s, address(0));
    }

    function test_buyNoBrokerNoGrandfather() public {
        _mint(alice, address(0));
        uint256 price = 1 ether;
        _list(alice, 1, price);
        uint256 t0 = treasury.balance;
        uint256 b0 = ledger.balances(BUYBACK);
        vm.prank(bob);
        drop.buy{value: price}(1, address(0));
        assertEq(ledger.balances(BUYBACK) - b0, price * 250 / 10_000);
        assertEq(treasury.balance - t0, price * 550 / 10_000);
        assertEq(address(drop).balance, 0);
    }

    function test_buyRejects() public {
        _mint(alice, broker);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(WhatWorldDrop.NotListed.selector, 1));
        drop.buy{value: 1 ether}(1, address(0));
        _list(alice, 1, 1 ether);
        vm.startPrank(bob);
        vm.expectRevert(abi.encodeWithSelector(WhatWorldDrop.WrongPayment.selector, 1 ether - 1, 1 ether));
        drop.buy{value: 1 ether - 1}(1, address(0));
        vm.expectRevert(abi.encodeWithSelector(WhatWorldDrop.InvalidBroker.selector, address(ledger)));
        drop.buy{value: 1 ether}(1, address(ledger));
        drop.buy{value: 1 ether}(1, address(0));
        vm.expectRevert(abi.encodeWithSelector(WhatWorldDrop.NotListed.selector, 1));
        drop.buy{value: 1 ether}(1, address(0));
        vm.stopPrank();
    }

    function test_resaleRejectingSellerAndGrandfatherGoPending() public {
        RejectingReceiver gf = new RejectingReceiver();
        NftHolder sellerC = new NftHolder();
        vm.deal(address(sellerC), 1 ether);
        vm.prank(address(sellerC));
        drop.mint{value: PRICE}(address(gf));
        uint256 gfPending = drop.pending(address(gf));
        vm.prank(address(sellerC));
        drop.list(1, 1 ether);
        vm.prank(bob);
        drop.buy{value: 1 ether}(1, broker);
        assertEq(drop.pending(address(gf)) - gfPending, 1 ether * 550 / 10_000);
        assertEq(address(drop).balance, drop.pending(address(gf)), "balance == sum(pending)");
    }

    // ------------------------------------------------------------------ plain transfers

    function test_plainTransferMovesNoEth() public {
        _mint(alice, broker);
        uint256[6] memory before =
            [ops.balance, artist.balance, infra.balance, broker.balance, address(ledger).balance, treasury.balance];
        vm.prank(alice);
        drop.transferFrom(alice, bob, 1);
        vm.prank(bob);
        drop.safeTransferFrom(bob, carol, 1);
        NftHolder h = new NftHolder();
        vm.prank(carol);
        drop.safeTransferFrom(carol, address(h), 1, "");
        assertEq(drop.ownerOf(1), address(h));
        uint256[6] memory afterB =
            [ops.balance, artist.balance, infra.balance, broker.balance, address(ledger).balance, treasury.balance];
        for (uint256 i; i < 6; i++) {
            assertEq(afterB[i], before[i]);
        }
        assertEq(address(drop).balance, 0);
    }

    function test_transferRules() public {
        _mint(alice, broker);
        vm.prank(bob);
        vm.expectRevert(WhatWorldDrop.NotAuthorized.selector);
        drop.transferFrom(alice, bob, 1);
        vm.startPrank(alice);
        vm.expectRevert(abi.encodeWithSelector(WhatWorldDrop.InvalidRecipient.selector, address(drop)));
        drop.transferFrom(alice, address(drop), 1);
        vm.expectRevert(abi.encodeWithSelector(WhatWorldDrop.InvalidRecipient.selector, address(0)));
        drop.transferFrom(alice, address(0), 1);
        NoHook nh = new NoHook();
        vm.expectRevert();
        drop.safeTransferFrom(alice, address(nh), 1);
        drop.approve(bob, 1);
        vm.stopPrank();
        assertEq(drop.getApproved(1), bob);
        vm.prank(bob);
        drop.transferFrom(alice, carol, 1);
        assertEq(drop.getApproved(1), address(0));
        assertEq(drop.ownerOf(1), carol);
        vm.expectRevert(abi.encodeWithSelector(WhatWorldDrop.NonexistentToken.selector, 9));
        drop.ownerOf(9);
        vm.expectRevert(WhatWorldDrop.ZeroAddress.selector);
        drop.balanceOf(address(0));
    }

    // ------------------------------------------------------------------ metadata

    function test_tokenURI() public {
        _mint(alice, broker);
        string memory svg = renderer.svg(1);
        string memory json = string.concat(
            '{"name":"',
            unicode"What World — The Perfect Sphere of the Trinity",
            ' #1","description":"Proof House Drop 002 Custom Submission #0. Meridian plate 1 of 360, rendered fully on-chain."',
            ',"attributes":[{"trait_type":"Meridian","value":1},{"trait_type":"Original Broker","value":"',
            LibString.toHexString(broker),
            '"}],"image":"data:image/svg+xml;base64,',
            Base64.encode(bytes(svg)),
            '"}'
        );
        assertEq(drop.tokenURI(1), string.concat("data:application/json;base64,", Base64.encode(bytes(json))));
        vm.expectRevert(abi.encodeWithSelector(WhatWorldDrop.NonexistentToken.selector, 2));
        drop.tokenURI(2);
    }

    function test_base64Vectors() public pure {
        assertEq(Base64.encode(""), "");
        assertEq(Base64.encode("f"), "Zg==");
        assertEq(Base64.encode("fo"), "Zm8=");
        assertEq(Base64.encode("foo"), "Zm9v");
        assertEq(Base64.encode("foob"), "Zm9vYg==");
        assertEq(Base64.encode("fooba"), "Zm9vYmE=");
        assertEq(Base64.encode("foobar"), "Zm9vYmFy");
        assertEq(LibString.toString(0), "0");
        assertEq(LibString.toString(360), "360");
        assertEq(LibString.toHexString(address(0xABCDEF)), "0x0000000000000000000000000000000000abcdef");
    }

    // ------------------------------------------------------------------ ledger

    function test_ledgerCreditWithdrawRelease() public {
        vm.prank(alice);
        ledger.credit{value: 1 ether}(bob);
        assertEq(ledger.balances(bob), 1 ether);
        uint256 b0 = bob.balance;
        vm.prank(bob);
        ledger.withdraw();
        assertEq(bob.balance - b0, 1 ether);
        vm.prank(bob);
        vm.expectRevert(BrokerLedger.NothingToWithdraw.selector);
        ledger.withdraw();

        vm.expectRevert(BrokerLedger.ZeroAddress.selector);
        ledger.credit{value: 1}(address(0));
        vm.expectRevert(BrokerLedger.ZeroAmount.selector);
        ledger.credit(bob);

        vm.expectRevert(BrokerLedger.NothingToWithdraw.selector);
        ledger.releaseBuyback();
        _mint(alice, address(0));
        uint256 bucket = ledger.balances(BUYBACK);
        assertEq(bucket, PRICE * 2_000 / 10_000);
        vm.prank(carol); // anyone
        ledger.releaseBuyback();
        assertEq(burner.balance, bucket);
        assertEq(ledger.balances(BUYBACK), 0);
        assertEq(address(ledger).balance, 0);
    }

    function test_ledgerRejectsPlainEth() public {
        vm.prank(alice);
        (bool ok,) = address(ledger).call{value: 1}("");
        assertFalse(ok);
        vm.prank(alice);
        (ok,) = address(drop).call{value: 1}("");
        assertFalse(ok);
    }

    // ------------------------------------------------------------------ fuzz

    function _freshEoa(uint256 seed) internal returns (address a) {
        a = address(uint160(uint256(keccak256(abi.encode("wwd2.fuzz", seed)))));
        vm.assume(a.code.length == 0 && uint160(a) > 0xffff && a != BUYBACK);
        vm.assume(a != ops && a != artist && a != infra && a != treasury && a != alice && a != bob && a != burner);
    }

    /// @notice Resale split: 9,000 / 250 / 200 / 550 bps, exact, conserved, dust-free, for any
    ///         valid price and any broker / grandfather presence.
    function testFuzz_resaleSplit(uint256 units, uint256 gfSeed, uint256 brokerSeed, bool hasGf, bool hasBroker)
        public
    {
        units = bound(units, 1, 1e14); // price up to 1,000,000 ether
        uint256 price = units * 10_000;
        address gf = hasGf ? _freshEoa(gfSeed) : address(0);
        address rb = hasBroker ? _freshEoa(brokerSeed) : address(0);
        vm.assume(rb == address(0) || rb != gf);

        _mint(alice, gf);
        _list(alice, 1, price);

        uint256 seller0 = alice.balance;
        uint256 artist0 = artist.balance;
        uint256 gfTarget0 = (gf == address(0) ? treasury : gf).balance;
        uint256 rbKey0 = ledger.balances(rb == address(0) ? BUYBACK : rb);
        uint256 ledger0 = address(ledger).balance;

        vm.prank(bob);
        drop.buy{value: price}(1, rb);

        uint256 sellerD = alice.balance - seller0;
        uint256 artistD = artist.balance - artist0;
        uint256 gfD = (gf == address(0) ? treasury : gf).balance - gfTarget0;
        uint256 rbD = ledger.balances(rb == address(0) ? BUYBACK : rb) - rbKey0;

        assertEq(sellerD * 10_000, price * 9_000, "seller exact");
        assertEq(artistD * 10_000, price * 200, "artist exact");
        assertEq(rbD * 10_000, price * 250, "broker exact");
        assertEq(gfD * 10_000, price * 550, "grandfather exact");
        assertEq(sellerD + artistD + rbD + gfD, price, "10,000 bps conserved");
        assertEq(address(ledger).balance - ledger0, rbD, "ledger holds only the credit");
        assertEq(address(drop).balance, 0, "no dust in drop");
        assertEq(drop.ownerOf(1), bob);
        assertEq(drop.originalBroker(1), gf);
    }

    /// @notice Mint split for any broker (none, self, or other): conserved and dust-free.
    function testFuzz_mintSplit(uint256 brokerSeed, uint8 mode) public {
        address b = mode % 3 == 0 ? address(0) : mode % 3 == 1 ? alice : _freshEoa(brokerSeed);
        bool other = b != address(0) && b != alice;
        uint256 sum0 = ops.balance + artist.balance + infra.balance + treasury.balance + address(ledger).balance
            + (other ? b.balance : 0);
        uint256 alice0 = alice.balance;
        _mint(alice, b);
        uint256 sum1 = ops.balance + artist.balance + infra.balance + treasury.balance + address(ledger).balance
            + (other ? b.balance : 0);
        if (b == alice) {
            // self-broker: the 2,000 bps boost comes straight back to the minter
            uint256 refund = PRICE - (alice0 - alice.balance);
            assertEq(refund, PRICE * 2_000 / 10_000);
            assertEq(sum1 - sum0 + refund, PRICE, "conserved");
        } else {
            assertEq(sum1 - sum0, PRICE, "conserved");
            assertEq(alice0 - alice.balance, PRICE);
        }
        assertEq(address(drop).balance, 0, "no dust");
        assertEq(drop.originalBroker(1), b);
        if (b == address(0)) {
            assertEq(ledger.balances(BUYBACK), PRICE * 2_000 / 10_000);
            assertEq(treasury.balance, PRICE * 2_000 / 10_000);
        } else {
            assertEq(ledger.balances(BUYBACK), PRICE * 500 / 10_000);
            assertEq(ledger.balances(b), PRICE * 1_500 / 10_000);
        }
    }
}
