// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {WhatWorldEdition} from "../../src/WhatWorldEdition.sol";

contract FullGridTest is Test {
    uint256 private constant GRID = 10_000;
    uint256 private constant MAX_UNITS = type(uint256).max / GRID;
    uint256 private constant LAST_SAFE = type(uint256).max / 550 / GRID;

    WhatWorldEdition private edition;
    address private seller = makeAddr("seller");
    address private buyer = makeAddr("buyer");
    address private artist = makeAddr("artist");
    address private grandfather = makeAddr("grandfather");
    address private active = makeAddr("active");

    // Local sink for mint buyback releases.
    receive() external payable {}

    function setUp() public {
        vm.chainId(11155111);
        edition = new WhatWorldEdition(makeAddr("ops"), artist, makeAddr("infrastructure"), address(this));
    }

    function test_minimum() public {
        _allRoutes(1);
    }

    function test_oldLastSafe() public {
        _allRoutes(LAST_SAFE);
    }

    function test_firstOverflow() public {
        _allRoutes(LAST_SAFE + 1);
    }

    function test_maximum() public {
        _allRoutes(MAX_UNITS);
    }

    function testFuzz_fullGrid(uint256 rawUnits) public {
        _allRoutes(bound(rawUnits, 1, MAX_UNITS));
    }

    function _allRoutes(uint256 units) private {
        for (uint256 i; i < 4; ++i) {
            uint256 beforeMint = vm.snapshotState();
            _settle(units, i < 2 ? address(0) : grandfather, i % 2 == 0 ? address(0) : active);
            assertTrue(vm.revertToStateAndDelete(beforeMint));
        }
    }

    function _prepare(address original) private returns (uint256 id) {
        vm.deal(seller, 0.12 ether);
        vm.prank(seller);
        id = edition.mint{value: 0.12 ether}(original);
        assertEq(edition.originalBroker(id), original);

        // A maximum-grid payment leaves less than one grid unit of headroom in custody.
        edition.releaseBuyback();
        if (original != address(0)) {
            vm.prank(original);
            edition.withdrawBroker();
        }
        assertEq(address(edition).balance, 0);
        vm.deal(seller, 0);
        vm.deal(artist, 0);
        vm.deal(grandfather, 0);
        vm.deal(edition.treasury(), 0);
        vm.deal(active, 0);
        vm.deal(edition.BUYBACK(), 0);
    }

    struct Receipts {
        uint256 proceeds;
        uint256 tithe;
        uint256 legacy;
        uint256 credit;
    }

    function _settle(uint256 units, address original, address broker) private {
        uint256 id = _prepare(original);
        uint256 price = units * GRID;
        address direct = original == address(0) ? edition.treasury() : original;
        address key = broker == address(0) ? edition.BUYBACK() : broker;
        vm.prank(seller);
        edition.list(id, price);
        assertEq(edition.ownerOf(id), address(edition));

        vm.deal(buyer, price);
        Receipts memory prior = Receipts(seller.balance, artist.balance, direct.balance, edition.balances(key));
        vm.prank(buyer);
        edition.buy{value: price}(id, broker);

        uint256 proceeds = seller.balance - prior.proceeds;
        uint256 tithe = artist.balance - prior.tithe;
        uint256 legacy = direct.balance - prior.legacy;
        uint256 credit = edition.balances(key) - prior.credit;
        // Independent rates, including a direct seller oracle instead of the contract's remainder.
        assertEq(proceeds, units * 9_000);
        assertEq(tithe, units * 200);
        assertEq(legacy, units * 550);
        assertEq(credit, units * 250);
        assertEq(proceeds + tithe + legacy + credit, price);
        assertEq(address(edition).balance, credit);
        assertEq(buyer.balance, 0);
        assertEq(edition.ownerOf(id), buyer);
        assertEq(edition.originalBroker(id), original);
        (address listedSeller, uint256 listedPrice) = edition.listings(id);
        assertEq(listedSeller, address(0));
        assertEq(listedPrice, 0);
    }
}
