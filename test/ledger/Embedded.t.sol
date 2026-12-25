// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {WhatWorldDrop} from "../../src/WhatWorldDrop.sol";
import {AccountedDrop} from "../../src/edition/AccountedDrop.sol";
import {MockRenderer} from "../mocks/Mocks.sol";

/// @dev Test-only ETH sink. Also used as a broker to exercise callbacks and failed sends.
contract ReceivingBurner {
    bool public refuse;
    bool public probe;
    uint256 public probes;

    function configure(bool refuse_, bool probe_) external {
        refuse = refuse_;
        probe = probe_;
    }

    receive() external payable {
        require(!refuse);
        if (!probe) return;
        AccountedDrop target = AccountedDrop(msg.sender);
        _blocked(abi.encodeCall(target.withdraw, ()), WhatWorldDrop.Reentrancy.selector, 0);
        _blocked(abi.encodeCall(target.withdrawBroker, ()), WhatWorldDrop.Reentrancy.selector, 0);
        _blocked(abi.encodeCall(target.releaseBuyback, ()), WhatWorldDrop.Reentrancy.selector, 0);
        _blocked(abi.encodeCall(target.mint, (address(0))), WhatWorldDrop.Reentrancy.selector, 0);
        _blocked(abi.encodeCall(target.buy, (1, address(0))), WhatWorldDrop.Reentrancy.selector, 0);
        _blocked(abi.encodeCall(target.credit, (address(this))), WhatWorldDrop.NotAuthorized.selector, 1);
        ++probes;
    }

    function _blocked(bytes memory data, bytes4 expected, uint256 value) private {
        (bool ok, bytes memory reason) = msg.sender.call{value: value}(data);
        require(!ok && bytes4(reason) == expected);
    }
}

contract EmbeddedTest is Test {
    AccountedDrop internal drop;
    ReceivingBurner internal burner;
    MockRenderer internal renderer;
    address internal ops = makeAddr("ops");
    address internal artist = makeAddr("artist");
    address internal infra = makeAddr("infra");
    address internal treasury = makeAddr("treasury");
    address internal seller = makeAddr("seller");
    address internal buyer = makeAddr("buyer");
    address internal broker = makeAddr("broker");
    address internal bucket;
    uint256 internal constant PRICE = 0.12 ether;
    uint256 internal constant UNIT = PRICE / 10_000;

    function setUp() public {
        burner = new ReceivingBurner();
        renderer = new MockRenderer();
        drop = new AccountedDrop(address(renderer), ops, artist, infra, treasury, address(burner));
        bucket = drop.BUYBACK();
        vm.deal(seller, PRICE);
        vm.deal(buyer, 1 ether);
    }

    function _mint(address original) internal {
        vm.prank(seller);
        drop.mint{value: PRICE}(original);
    }

    function _sell(address active, uint256 price) internal {
        vm.prank(seller);
        drop.list(1, price);
        vm.deal(buyer, price);
        vm.prank(buyer);
        drop.buy{value: price}(1, active);
    }

    function _accounted(uint256 surplus) internal view {
        address[8] memory parties = [ops, artist, infra, treasury, seller, buyer, broker, address(burner)];
        uint256 claims = drop.balances(bucket);
        for (uint256 i; i < parties.length; ++i) {
            claims += drop.pending(parties[i]) + drop.balances(parties[i]);
        }
        assertEq(address(drop).balance, claims + surplus);
    }

    function test_constructor() public {
        assertEq(address(drop.ledger()), address(drop));
        assertEq(address(drop.renderer()), address(renderer));
        assertEq(drop.buybackBurner(), address(burner));
        address[6] memory args = [address(renderer), ops, artist, infra, treasury, address(burner)];
        for (uint256 i; i < args.length; ++i) {
            address saved = args[i];
            args[i] = address(0);
            vm.expectRevert(WhatWorldDrop.ZeroAddress.selector);
            new AccountedDrop(args[0], args[1], args[2], args[3], args[4], args[5]);
            args[i] = saved;
        }
        vm.expectRevert(abi.encodeWithSelector(AccountedDrop.InvalidBurner.selector, buyer));
        new AccountedDrop(address(renderer), ops, artist, infra, treasury, buyer);
    }

    function test_brokerMintAndResale() public {
        _mint(broker);
        assertEq(ops.balance, 500 * UNIT);
        assertEq(artist.balance, 200 * UNIT);
        assertEq(infra.balance, 5300 * UNIT);
        assertEq(broker.balance, 2000 * UNIT);
        assertEq(drop.balances(broker), 1500 * UNIT);
        assertEq(drop.balances(bucket), 500 * UNIT);
        assertEq(treasury.balance, 0);
        _accounted(0);

        _sell(buyer, 10_000);
        assertEq(seller.balance, 9000);
        assertEq(artist.balance, 200 * UNIT + 200);
        assertEq(broker.balance, 2000 * UNIT + 550);
        assertEq(drop.balances(buyer), 250);
        assertEq(drop.originalBroker(1), broker);
        assertEq(drop.ownerOf(1), buyer);
        _accounted(0);

        vm.prank(buyer);
        drop.transferFrom(buyer, seller, 1);
        assertEq(drop.originalBroker(1), broker);
        assertEq(drop.balances(buyer), 250);
        assertEq(seller.balance, 9000);
        _accounted(0);
    }

    function test_brokerlessAndFixedReleaseWithSurplus() public {
        _mint(address(0));
        assertEq(drop.balances(bucket), 2000 * UNIT);
        assertEq(treasury.balance, 2000 * UNIT);
        _accounted(0);
        _sell(address(0), 10_000);
        uint256 due = 2000 * UNIT + 250;
        assertEq(drop.balances(bucket), due);
        assertEq(treasury.balance, 2000 * UNIT + 550);
        assertEq(seller.balance, 9000);
        assertEq(artist.balance, 200 * UNIT + 200);
        _accounted(0);

        // Simulate ETH arriving without executing any drop code.
        vm.deal(address(drop), due + 77);
        _accounted(77);
        vm.expectRevert(WhatWorldDrop.NotAuthorized.selector);
        vm.prank(bucket);
        drop.withdrawBroker();
        (bool redirected,) = address(drop).call(abi.encodeWithSignature("releaseBuyback(address)", buyer));
        assertFalse(redirected);
        assertEq(drop.balances(bucket), due);
        vm.prank(buyer);
        drop.releaseBuyback();
        assertEq(buyer.balance, 0);
        assertEq(address(burner).balance, due);
        assertEq(drop.balances(bucket), 0);
        vm.expectRevert(WhatWorldDrop.NothingToWithdraw.selector);
        drop.releaseBuyback();
        _accounted(77);
    }

    function test_creditRequiresLockedSelfCall() public {
        _mint(broker);
        vm.expectRevert(WhatWorldDrop.NotAuthorized.selector);
        vm.prank(buyer);
        drop.credit{value: 1}(buyer);
        vm.expectRevert(WhatWorldDrop.NotAuthorized.selector);
        vm.prank(address(drop));
        drop.credit{value: 1}(buyer);
        assertEq(drop.balances(buyer), 0);
        _accounted(0);
    }

    function test_reservedBrokers() public {
        address[2] memory invalid = [bucket, address(drop)];
        for (uint256 i; i < invalid.length; ++i) {
            vm.expectRevert(abi.encodeWithSelector(WhatWorldDrop.InvalidBroker.selector, invalid[i]));
            _mint(invalid[i]);
        }
        _mint(broker);
        vm.prank(seller);
        drop.list(1, PRICE);
        for (uint256 i; i < invalid.length; ++i) {
            vm.expectRevert(abi.encodeWithSelector(WhatWorldDrop.InvalidBroker.selector, invalid[i]));
            vm.prank(buyer);
            drop.buy{value: PRICE}(1, invalid[i]);
        }
        assertEq(drop.ownerOf(1), address(drop));
        _accounted(0);
    }

    function test_refusalsPreserveIndependentClaimsAndRetriesShareLock() public {
        ReceivingBurner recipient = new ReceivingBurner();
        broker = address(recipient);
        recipient.configure(true, false);
        burner.configure(true, false);
        _mint(broker);
        _sell(broker, 10_000);
        uint256 direct = 2000 * UNIT + 550;
        uint256 credit = 1500 * UNIT + 250;
        _accounted(0);
        vm.startPrank(broker);
        vm.expectRevert(WhatWorldDrop.TransferFailed.selector);
        drop.withdraw();
        vm.expectRevert(WhatWorldDrop.TransferFailed.selector);
        drop.withdrawBroker();
        vm.stopPrank();
        vm.expectRevert(WhatWorldDrop.TransferFailed.selector);
        drop.releaseBuyback();
        assertEq(drop.pending(broker), direct);
        assertEq(drop.balances(broker), credit);
        assertEq(drop.balances(bucket), 500 * UNIT);
        _accounted(0);

        recipient.configure(false, true);
        burner.configure(false, true);
        vm.prank(broker);
        drop.withdrawBroker();
        assertEq(broker.balance, credit);
        assertEq(drop.pending(broker), direct);
        assertEq(drop.balances(broker), 0);
        _accounted(0);
        vm.prank(broker);
        vm.expectRevert(WhatWorldDrop.NothingToWithdraw.selector);
        drop.withdrawBroker();
        vm.prank(broker);
        drop.withdraw();
        assertEq(broker.balance, credit + direct);
        assertEq(drop.pending(broker), 0);
        vm.prank(broker);
        vm.expectRevert(WhatWorldDrop.NothingToWithdraw.selector);
        drop.withdraw();
        assertEq(recipient.probes(), 2);
        _accounted(0);
        drop.releaseBuyback();
        assertEq(burner.probes(), 1);
        assertEq(address(burner).balance, 500 * UNIT);
        _accounted(0);
    }

    function test_pushCallbackCannotCreditOrWithdraw() public {
        ReceivingBurner recipient = new ReceivingBurner();
        broker = address(recipient);
        recipient.configure(false, true);
        _mint(broker);
        assertEq(recipient.probes(), 1);
        assertEq(broker.balance, 2000 * UNIT);
        assertEq(drop.balances(broker), 1500 * UNIT);
        _accounted(0);
    }

    function testFuzz_selfOrAbsentBrokers(bool original, bool active, uint96 units) public {
        uint256 unit = uint256(units) + 1;
        address grandfather = original ? seller : address(0);
        _mint(grandfather);
        assertEq(drop.balances(seller), original ? 1500 * UNIT : 0);
        assertEq(seller.balance, original ? 2000 * UNIT : 0);
        _accounted(0);
        _sell(active ? buyer : address(0), 10_000 * unit);
        assertEq(drop.originalBroker(1), grandfather);
        assertEq(drop.balances(buyer), active ? 250 * unit : 0);
        assertEq(drop.balances(bucket), (original ? 500 : 2000) * UNIT + (active ? 0 : 250 * unit));
        uint256 direct = 2000 * UNIT + 550 * unit;
        assertEq(treasury.balance, original ? 0 : direct);
        assertEq(seller.balance, 9000 * unit + (original ? direct : 0));
        assertEq(artist.balance, 200 * (UNIT + unit));
        _accounted(0);
        assertEq(
            address(drop).balance + seller.balance + artist.balance + ops.balance + infra.balance + treasury.balance,
            PRICE + 10_000 * unit
        );
    }
}
