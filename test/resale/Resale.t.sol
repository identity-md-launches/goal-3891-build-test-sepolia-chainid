// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {WhatWorldDrop} from "../../src/WhatWorldDrop.sol";
import {AccountedDrop} from "../../src/edition/AccountedDrop.sol";
import {IERC721Receiver} from "../../src/interfaces/IERC721Receiver.sol";
import {MockRenderer} from "../mocks/Mocks.sol";

/// @dev Local simulation only: no purchase of IMD or real burn is claimed.
contract ResaleBurner {
    receive() external payable {}
}

/// @dev Can refuse pushes and both kinds of claim, then accept an eventual retry.
contract ResalePayee is IERC721Receiver {
    bool public refusing;
    bytes public lastData;
    address public lastOperator;
    address public lastFrom;
    uint256 public lastId;

    function setRefusing(bool value) external {
        refusing = value;
    }

    receive() external payable {
        require(!refusing, "payee refuses ETH");
    }

    function onERC721Received(address operator, address from, uint256 id, bytes calldata data)
        external
        returns (bytes4)
    {
        lastData = data;
        lastOperator = operator;
        lastFrom = from;
        lastId = id;
        return IERC721Receiver.onERC721Received.selector;
    }
}

contract ResaleTest is Test {
    AccountedDrop internal drop;
    ResaleBurner internal burner;
    ResalePayee internal payee;
    address internal alice = makeAddr("resale alice");
    address internal bob = makeAddr("resale bob");
    address internal carol = makeAddr("resale carol");
    address internal grandfather = makeAddr("resale grandfather");
    address internal otherBroker = makeAddr("resale other broker");
    address internal operator = makeAddr("resale operator");
    address internal ops = makeAddr("resale ops");
    address internal artist = makeAddr("resale artist");
    address internal infrastructure = makeAddr("resale infrastructure");
    address internal treasury = makeAddr("resale treasury");
    address[] internal parties;
    bytes32 internal constant SHARE = keccak256("Share(uint256,uint8,address,uint256)");
    bytes32 internal constant CREDITED = keccak256("Credited(address,address,uint256)");
    uint256 internal constant MINT_PRICE = 0.12 ether;
    // Multiplication by 10,000 and all signed wallet differences fit comfortably in 256 bits.
    uint256 internal constant MAX_UNITS = type(uint96).max;

    struct Snapshot {
        uint256[] wallet;
        uint256[] pending;
        uint256[] ledger;
        uint256 custody;
    }

    function setUp() public {
        payee = new ResalePayee();
        burner = new ResaleBurner();
        _deploy();
    }

    function _deploy() internal {
        drop = new AccountedDrop(address(new MockRenderer()), ops, artist, infrastructure, treasury, address(burner));
        delete parties;
        _track(alice);
        _track(bob);
        _track(carol);
        _track(grandfather);
        _track(otherBroker);
        _track(operator);
        _track(ops);
        _track(artist);
        _track(infrastructure);
        _track(treasury);
        _track(address(payee));
        _track(address(burner));
        _track(drop.BUYBACK());
        for (uint256 i; i < parties.length; ++i) {
            vm.deal(parties[i], 1 << 180);
        }
    }

    function _track(address who) internal {
        for (uint256 i; i < parties.length; ++i) {
            if (parties[i] == who) return;
        }
        parties.push(who);
    }

    function _snapshot() internal view returns (Snapshot memory s) {
        s.wallet = new uint256[](parties.length);
        s.pending = new uint256[](parties.length);
        s.ledger = new uint256[](parties.length);
        s.custody = address(drop).balance;
        for (uint256 i; i < parties.length; ++i) {
            address who = parties[i];
            s.wallet[i] = who.balance;
            s.pending[i] = drop.pending(who);
            s.ledger[i] = drop.balances(who);
        }
    }

    function _solvent() internal view {
        uint256 claims;
        for (uint256 i; i < parties.length; ++i) {
            claims += drop.pending(parties[i]) + drop.balances(parties[i]);
        }
        assertEq(address(drop).balance, claims, "custody equals all pending and ledger balances");
    }

    function _mint(address original) internal {
        vm.prank(alice);
        assertEq(drop.mint{value: MINT_PRICE}(original), 1);
        assertEq(drop.originalBroker(1), original);
        assertEq(drop.ownerOf(1), alice);
        _solvent();
    }

    function _refuses(address who) internal view returns (bool) {
        return who == address(payee) && payee.refusing();
    }

    struct SaleModel {
        address seller;
        address buyer;
        address active;
        address original;
        uint256 price;
    }

    struct Flow {
        uint256 received;
        uint256 deferred;
        uint256 credited;
    }

    /// @dev Independent per-role oracle: never reads split constants or events to calculate
    ///      expected receipts. Aggregation by address handles overlapping roles.
    function _flow(address who, SaleModel memory sale) internal view returns (Flow memory flow) {
        address[4] memory recipients = [
            sale.seller,
            artist,
            sale.active == address(0) ? drop.BUYBACK() : sale.active,
            sale.original == address(0) ? treasury : sale.original
        ];
        uint256[4] memory bps = [uint256(9000), 200, 250, 550];
        for (uint256 r; r < 4; ++r) {
            if (who != recipients[r]) continue;
            uint256 amount = (sale.price / 10_000) * bps[r];
            // No remainder assignment can hide dust in the oracle.
            assertEq(amount * 10_000, sale.price * bps[r], "independent role ratio");
            if (r == 2) flow.credited += amount;
            else if (_refuses(who)) flow.deferred += amount;
            else flow.received += amount;
        }
    }

    function _settlement(Snapshot memory before_, address seller, address buyer, address active, uint256 price)
        internal
        view
    {
        SaleModel memory sale = SaleModel(seller, buyer, active, drop.originalBroker(1), price);
        Flow memory total;
        for (uint256 i; i < parties.length; ++i) {
            address who = parties[i];
            Flow memory flow = _flow(who, sale);
            int256 expectedWallet = int256(flow.received) - (who == buyer ? int256(price) : int256(0));
            assertEq(int256(who.balance) - int256(before_.wallet[i]), expectedWallet, "net wallet flow");
            assertEq(drop.pending(who) - before_.pending[i], flow.deferred, "pending delta");
            assertEq(drop.balances(who) - before_.ledger[i], flow.credited, "ledger delta");
            total.received += flow.received;
            total.deferred += flow.deferred;
            total.credited += flow.credited;
        }
        assertEq(total.received + total.deferred + total.credited, price, "gross conservation");
        assertEq(address(drop).balance - before_.custody, total.deferred + total.credited, "retained sale proceeds");
        _solvent();
    }

    function _saleLogs(Vm.Log[] memory logs, address seller, address buyer, address active, uint256 price)
        internal
        view
    {
        address original = drop.originalBroker(1);
        address[4] memory recipients = [
            seller, artist, active == address(0) ? drop.BUYBACK() : active, original == address(0) ? treasury : original
        ];
        uint256[4] memory roles = [uint256(8), 2, active == address(0) ? 10 : 9, original == address(0) ? 12 : 11];
        uint256[4] memory bps = [uint256(9000), 200, 250, 550];
        uint256 shares;
        uint256 gross;
        uint256 credits;
        uint256 sold;
        for (uint256 i; i < logs.length; ++i) {
            Vm.Log memory entry = logs[i];
            if (entry.emitter != address(drop)) continue;
            if (entry.topics[0] == SHARE) {
                assertLt(shares, 4, "no extra Share event");
                assertEq(entry.topics.length, 4);
                assertEq(uint256(entry.topics[1]), 1);
                assertEq(uint256(entry.topics[2]), roles[shares]);
                assertEq(address(uint160(uint256(entry.topics[3]))), recipients[shares]);
                uint256 amount = abi.decode(entry.data, (uint256));
                assertEq(amount * 10_000, price * bps[shares], "event role exact ratio");
                gross += amount;
                ++shares;
            } else if (entry.topics[0] == CREDITED) {
                assertEq(address(uint160(uint256(entry.topics[1]))), address(drop));
                assertEq(address(uint160(uint256(entry.topics[2]))), recipients[2]);
                assertEq(abi.decode(entry.data, (uint256)) * 10_000, price * 250);
                ++credits;
            } else if (entry.topics[0] == keccak256("Sold(uint256,address,address,uint256,address)")) {
                assertEq(uint256(entry.topics[1]), 1);
                assertEq(address(uint160(uint256(entry.topics[2]))), seller);
                assertEq(address(uint160(uint256(entry.topics[3]))), buyer);
                (uint256 paid, address namedBroker) = abi.decode(entry.data, (uint256, address));
                assertEq(paid, price);
                assertEq(namedBroker, active);
                ++sold;
            }
        }
        assertEq(shares, 4, "exactly four Share events");
        assertEq(credits, 1, "exactly one broker ledger credit");
        assertEq(sold, 1);
        assertEq(gross, price, "event receipts reconcile to gross");
    }

    function _deferredLogs(Vm.Log[] memory logs, address seller, uint256 price) internal view {
        address original = drop.originalBroker(1);
        address[3] memory recipients = [seller, artist, original == address(0) ? treasury : original];
        uint256[3] memory bps = [uint256(9000), 200, 550];
        uint256 next;
        uint256 count;
        uint256 expected;
        for (uint256 r; r < 3; ++r) {
            if (_refuses(recipients[r])) ++expected;
        }
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter != address(drop) || logs[i].topics[0] != keccak256("PaymentDeferred(address,uint256)")) continue;
            while (next < 3 && !_refuses(recipients[next])) ++next;
            assertLt(next, 3, "no unexpected deferral");
            assertEq(address(uint160(uint256(logs[i].topics[1]))), recipients[next]);
            assertEq(abi.decode(logs[i].data, (uint256)) * 10_000, price * bps[next]);
            ++count;
            ++next;
        }
        assertEq(count, expected, "each refused role emits its own deferred receipt");
    }

    function _list(address seller, uint256 price, bool viaOperator) internal {
        vm.prank(seller);
        if (viaOperator) drop.approve(operator, 1);
        else drop.approve(carol, 1);
        vm.recordLogs();
        vm.prank(viaOperator ? operator : seller);
        drop.list(1, price);
        _noShares(vm.getRecordedLogs());
        assertEq(drop.ownerOf(1), address(drop), "escrow custody");
        assertEq(drop.balanceOf(address(drop)), 1);
        assertEq(drop.balanceOf(seller), 0);
        assertEq(drop.getApproved(1), address(0), "listing clears token approval");
        (address listedSeller, uint256 listedPrice) = drop.listings(1);
        assertEq(listedSeller, seller, "operator cannot become seller");
        assertEq(listedPrice, price);
    }

    function _buy(address seller, address buyer, address active, uint256 price) internal {
        Snapshot memory before_ = _snapshot();
        address original = drop.originalBroker(1);
        vm.recordLogs();
        vm.prank(buyer);
        drop.buy{value: price}(1, active);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        _saleLogs(logs, seller, buyer, active, price);
        _deferredLogs(logs, seller, price);
        _settlement(before_, seller, buyer, active, price);
        assertEq(drop.ownerOf(1), buyer);
        assertEq(drop.balanceOf(address(drop)), 0);
        assertEq(drop.getApproved(1), address(0));
        (address listedSeller, uint256 listedPrice) = drop.listings(1);
        assertEq(listedSeller, address(0));
        assertEq(listedPrice, 0);
        assertEq(drop.originalBroker(1), original);
    }

    function _noShares(Vm.Log[] memory logs) internal view {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(drop)) assertTrue(logs[i].topics[0] != SHARE, "free action emitted Share");
        }
    }

    function _accountingHash() internal view returns (bytes32) {
        return keccak256(abi.encode(_snapshot()));
    }

    function _stateHash() internal view returns (bytes32) {
        (address seller, uint256 price) = drop.listings(1);
        return keccak256(
            abi.encode(
                _accountingHash(),
                drop.ownerOf(1),
                drop.originalBroker(1),
                drop.getApproved(1),
                seller,
                price,
                drop.totalSupply(),
                drop.balanceOf(alice),
                drop.balanceOf(bob),
                drop.balanceOf(carol),
                drop.balanceOf(address(drop))
            )
        );
    }

    function _reject(address caller, bytes memory data, uint256 value, bytes memory reason) internal {
        bytes32 before_ = _stateHash();
        vm.prank(caller);
        (bool success, bytes memory returned) = address(drop).call{value: value}(data);
        assertFalse(success, "expected rejection");
        assertEq(returned, reason, "exact rejection");
        assertEq(_stateHash(), before_, "rejection leaves accounting and token state unchanged");
        _solvent();
    }

    function _gift(address from, address to, uint256 kind) internal {
        bytes32 before_ = _accountingHash();
        address original = drop.originalBroker(1);
        vm.prank(from);
        drop.approve(operator, 1);
        vm.recordLogs();
        vm.prank(operator);
        if (kind % 3 == 0) drop.transferFrom(from, to, 1);
        else if (kind % 3 == 1) drop.safeTransferFrom(from, to, 1);
        else drop.safeTransferFrom(from, to, 1, hex"002057574432ff");
        _noShares(vm.getRecordedLogs());
        assertEq(_accountingHash(), before_, "gift charges nothing");
        assertEq(drop.ownerOf(1), to);
        assertEq(drop.originalBroker(1), original, "gift preserves grandfather");
        assertEq(drop.getApproved(1), address(0));
        _reject(
            operator,
            abi.encodeCall(drop.list, (1, 10_000)),
            0,
            abi.encodeWithSelector(WhatWorldDrop.NotAuthorized.selector)
        );
    }

    function _cancel(address seller) internal {
        bytes32 before_ = _accountingHash();
        address original = drop.originalBroker(1);
        vm.recordLogs();
        vm.prank(seller);
        drop.delist(1);
        _noShares(vm.getRecordedLogs());
        assertEq(_accountingHash(), before_, "cancel charges nothing");
        assertEq(drop.ownerOf(1), seller);
        assertEq(drop.originalBroker(1), original);
        assertEq(drop.getApproved(1), address(0));
        (address listedSeller, uint256 price) = drop.listings(1);
        assertEq(listedSeller, address(0));
        assertEq(price, 0);
    }

    /// @dev Every case executes all active categories: absent, buyer/self, grandfather, seller,
    ///      artist, independent broker, another broker, absent again. Original may be absent,
    ///      initial seller/self, artist, independent, or a rejecting payee (tested separately).
    function testFuzz_consecutiveSalesGiftsAndRelists(uint96 rawUnits, uint8 originalKind, bool operatorListing)
        public
    {
        address[4] memory originals = [address(0), alice, grandfather, artist];
        address original = originals[originalKind % 4];
        _mint(original);
        address owner = alice;
        address previousActive = address(drop); // sentinel only for the test's transition assertion
        for (uint256 cycle; cycle < 8; ++cycle) {
            uint256 units = cycle == 0 ? 1 : 1 + uint256(keccak256(abi.encode(rawUnits, cycle))) % MAX_UNITS;
            uint256 price = units * 10_000;
            address buyer = cycle == 6 ? owner : (owner == bob ? alice : bob);
            address active;
            if (cycle == 1) active = buyer;
            else if (cycle == 2) active = original;
            else if (cycle == 3) active = owner;
            else if (cycle == 4) active = artist;
            else if (cycle == 5) active = otherBroker;
            else if (cycle == 6) active = grandfather;
            // Cycle 2 may be absent on brokerless mints, but still differs from cycle 1's buyer.
            assertTrue(active != previousActive, "active broker changes every sale");
            previousActive = active;
            bytes32 beforeList = _accountingHash();
            _list(owner, price, operatorListing);
            assertEq(_accountingHash(), beforeList);
            _cancel(owner);
            _list(owner, price, !operatorListing);
            _buy(owner, buyer, active, price);
            assertEq(drop.originalBroker(1), original, "immutable through consecutive sales");
            // Two gifts between sales; use all three transfer selectors repeatedly.
            _gift(buyer, address(payee), cycle);
            if (cycle % 3 != 0) {
                assertEq(payee.lastId(), 1);
                assertEq(payee.lastOperator(), operator);
                assertEq(payee.lastFrom(), buyer);
                assertEq(payee.lastData(), cycle % 3 == 1 ? bytes("") : bytes(hex"002057574432ff"));
            }
            _gift(address(payee), carol, cycle + 1);
            owner = carol;
        }
    }

    function testFuzz_invalidActionsAreAtomic(uint96 rawUnits, uint16 offGrid, bool brokerless) public {
        _mint(brokerless ? address(0) : grandfather);
        uint256 price = (uint256(rawUnits) + 1) * 10_000;
        uint256 badPrice = price + 1 + uint256(offGrid) % 9999;
        _reject(
            alice, abi.encodeCall(drop.list, (1, 0)), 0, abi.encodeWithSelector(WhatWorldDrop.InvalidPrice.selector, 0)
        );
        _reject(
            alice,
            abi.encodeCall(drop.list, (1, badPrice)),
            0,
            abi.encodeWithSelector(WhatWorldDrop.InvalidPrice.selector, badPrice)
        );
        _reject(
            bob, abi.encodeCall(drop.list, (1, price)), 0, abi.encodeWithSelector(WhatWorldDrop.NotAuthorized.selector)
        );
        _reject(
            bob,
            abi.encodeCall(drop.approve, (operator, 1)),
            0,
            abi.encodeWithSelector(WhatWorldDrop.NotAuthorized.selector)
        );
        _reject(
            bob,
            abi.encodeCall(drop.transferFrom, (alice, bob, 1)),
            0,
            abi.encodeWithSelector(WhatWorldDrop.NotAuthorized.selector)
        );
        _reject(
            bob, abi.encodeCall(drop.buy, (1, bob)), price, abi.encodeWithSelector(WhatWorldDrop.NotListed.selector, 1)
        );
        _list(alice, price, true);
        _reject(
            operator,
            abi.encodeCall(drop.delist, (1)),
            0,
            abi.encodeWithSelector(WhatWorldDrop.NotSeller.selector, operator)
        );
        _reject(bob, abi.encodeCall(drop.delist, (1)), 0, abi.encodeWithSelector(WhatWorldDrop.NotSeller.selector, bob));
        _reject(
            operator,
            abi.encodeCall(drop.list, (1, price)),
            0,
            abi.encodeWithSelector(WhatWorldDrop.NotAuthorized.selector)
        );
        _reject(
            operator,
            abi.encodeCall(drop.transferFrom, (address(drop), operator, 1)),
            0,
            abi.encodeWithSelector(WhatWorldDrop.NotAuthorized.selector)
        );
        _reject(
            bob,
            abi.encodeCall(drop.buy, (1, bob)),
            price - 1,
            abi.encodeWithSelector(WhatWorldDrop.WrongPayment.selector, price - 1, price)
        );
        _reject(
            bob,
            abi.encodeCall(drop.buy, (1, bob)),
            price + 1,
            abi.encodeWithSelector(WhatWorldDrop.WrongPayment.selector, price + 1, price)
        );
        _reject(
            bob,
            abi.encodeCall(drop.buy, (1, bob)),
            0,
            abi.encodeWithSelector(WhatWorldDrop.WrongPayment.selector, 0, price)
        );
        _reject(
            bob,
            abi.encodeCall(drop.buy, (1, address(drop))),
            price,
            abi.encodeWithSelector(WhatWorldDrop.InvalidBroker.selector, address(drop))
        );
        _reject(
            bob,
            abi.encodeCall(drop.buy, (1, drop.BUYBACK())),
            price,
            abi.encodeWithSelector(WhatWorldDrop.InvalidBroker.selector, drop.BUYBACK())
        );
        _cancel(alice);
        _reject(
            operator,
            abi.encodeCall(drop.list, (1, price)),
            0,
            abi.encodeWithSelector(WhatWorldDrop.NotAuthorized.selector)
        );
        _reject(
            bob, abi.encodeCall(drop.buy, (1, bob)), price, abi.encodeWithSelector(WhatWorldDrop.NotListed.selector, 1)
        );
        _list(alice, price, false);
        _buy(alice, bob, bob, price);
        _reject(
            bob, abi.encodeCall(drop.buy, (1, bob)), price, abi.encodeWithSelector(WhatWorldDrop.NotListed.selector, 1)
        );
        _reject(
            operator,
            abi.encodeCall(drop.transferFrom, (bob, alice, 1)),
            0,
            abi.encodeWithSelector(WhatWorldDrop.NotAuthorized.selector)
        );
        _reject(alice, abi.encodeCall(drop.delist, (1)), 0, abi.encodeWithSelector(WhatWorldDrop.NotListed.selector, 1));
    }

    function _claim(address who, bool ledgerClaim) internal {
        uint256 due = ledgerClaim ? drop.balances(who) : drop.pending(who);
        uint256 wallet = who.balance;
        uint256 custody = address(drop).balance;
        uint256 other = ledgerClaim ? drop.pending(who) : drop.balances(who);
        vm.prank(who);
        if (ledgerClaim) drop.withdrawBroker();
        else drop.withdraw();
        assertEq(who.balance - wallet, due);
        assertEq(custody - address(drop).balance, due);
        assertEq(ledgerClaim ? drop.balances(who) : drop.pending(who), 0);
        assertEq(ledgerClaim ? drop.pending(who) : drop.balances(who), other, "claims stay separate");
        _solvent();
    }

    function testFuzz_rejectingSharedRolesAndEventualClaims(uint96 rawUnits, bool brokerless, bool shared) public {
        // A single refusing address can be seller + artist + grandfather + active broker.
        artist = address(payee);
        if (brokerless) treasury = address(payee);
        _deploy();
        payee.setRefusing(true);
        address original = brokerless ? address(0) : address(payee);
        _mint(original);
        _gift(alice, address(payee), 2);
        uint256 price = (uint256(rawUnits) + 1) * 10_000;
        address active = shared ? address(payee) : address(0);
        _list(address(payee), price, true);
        _buy(address(payee), bob, active, price);
        // Accumulation across sales, with independent ledger/pending balances retained from mint.
        _gift(bob, address(payee), 1);
        _list(address(payee), 10_000, false);
        _buy(address(payee), address(payee), shared ? address(0) : address(payee), 10_000);
        _reject(
            address(payee),
            abi.encodeCall(drop.withdraw, ()),
            0,
            abi.encodeWithSelector(WhatWorldDrop.TransferFailed.selector)
        );
        assertGt(drop.balances(address(payee)), 0);
        _reject(
            address(payee),
            abi.encodeCall(drop.withdrawBroker, ()),
            0,
            abi.encodeWithSelector(WhatWorldDrop.TransferFailed.selector)
        );
        payee.setRefusing(false);
        _claim(address(payee), true);
        _claim(address(payee), false);
        _reject(
            address(payee),
            abi.encodeCall(drop.withdraw, ()),
            0,
            abi.encodeWithSelector(WhatWorldDrop.NothingToWithdraw.selector)
        );
        _reject(
            address(payee),
            abi.encodeCall(drop.withdrawBroker, ()),
            0,
            abi.encodeWithSelector(WhatWorldDrop.NothingToWithdraw.selector)
        );
        uint256 due = drop.balances(drop.BUYBACK());
        uint256 before_ = address(burner).balance;
        drop.releaseBuyback();
        assertEq(address(burner).balance - before_, due);
        assertEq(drop.balances(drop.BUYBACK()), 0);
        assertEq(address(drop).balance, 0, "all sale and mint liabilities claimed");
        _solvent();
    }

    function test_exactPriceBoundariesAndAllOriginalModes() public {
        address[4] memory originals = [address(0), alice, grandfather, artist];
        for (uint256 i; i < originals.length; ++i) {
            if (i != 0) _deploy();
            _mint(originals[i]);
            _list(alice, MAX_UNITS * 10_000, true);
            _buy(alice, bob, originals[i], MAX_UNITS * 10_000);
            _gift(bob, artist, i);
            _list(artist, 10_000, false);
            // Buyer, seller, artist and active broker all coincide; some modes also share
            // the grandfather address, while brokerless mints keep their zero record.
            _buy(artist, artist, artist, 10_000);
            assertEq(drop.originalBroker(1), originals[i]);
        }
    }

    function test_operatorForAllRevocationAndStaleTokenApprovals() public {
        _mint(grandfather);
        vm.prank(alice);
        drop.setApprovalForAll(operator, true);
        vm.prank(operator);
        drop.list(1, 10_000);
        (address seller,) = drop.listings(1);
        assertEq(seller, alice);
        _cancel(alice);
        vm.prank(alice);
        drop.setApprovalForAll(operator, false);
        _reject(
            operator,
            abi.encodeCall(drop.list, (1, 10_000)),
            0,
            abi.encodeWithSelector(WhatWorldDrop.NotAuthorized.selector)
        );
        vm.prank(alice);
        drop.setApprovalForAll(operator, true);
        _list(alice, 10_000, true);
        _buy(alice, bob, artist, 10_000);
        assertTrue(drop.isApprovedForAll(alice, operator));
        _reject(
            alice,
            abi.encodeCall(drop.list, (1, 10_000)),
            0,
            abi.encodeWithSelector(WhatWorldDrop.NotAuthorized.selector)
        );
        _reject(
            operator,
            abi.encodeCall(drop.list, (1, 10_000)),
            0,
            abi.encodeWithSelector(WhatWorldDrop.NotAuthorized.selector)
        );
        _gift(bob, carol, 0);
    }
}
