// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {WhatWorldEdition} from "../../src/WhatWorldEdition.sol";

// The vendored Vm predates Forge 1.9’s replacement for lastCallGas.
interface GasInspector {
    function lastFrameGas() external view returns (Vm.Gas memory);
}

contract GasSink {
    receive() external payable {}
}

contract GasRecipient {
    bool public open;

    function enable() external {
        open = true;
    }

    receive() external payable {
        require(open);
    }
}

abstract contract GasFixture is Test {
    WhatWorldEdition internal edition;
    GasRecipient internal recipient;
    address internal constant SELLER = address(0x10001);
    address internal constant BUYER = address(0x10002);
    address internal constant ORIGINAL = address(0x10003);
    address internal constant ACTIVE = address(0x10004);

    function setUp() public virtual {
        vm.chainId(11155111);
        recipient = new GasRecipient();
        edition = new WhatWorldEdition(makeAddr("ops"), makeAddr("artist"), makeAddr("infra"), address(new GasSink()));
        assertEq(edition.artPointer().code.length, 20404);
        vm.deal(SELLER, 1 ether);
        vm.deal(BUYER, 1 ether);
        // Existing recipients, so transfers do not create new accounts.
        vm.deal(edition.ops(), 1);
        vm.deal(edition.artist(), 1);
        vm.deal(edition.infrastructure(), 1);
        vm.deal(edition.SEPOLIA_TREASURY(), 1);
        vm.deal(ORIGINAL, 1);
    }

    function sample() internal {
        Vm.Gas memory g = GasInspector(address(vm)).lastFrameGas();
        emit log_named_uint("call", g.gasTotalUsed);
        emit log_named_int("refund", g.gasRefunded);
    }

    function mint(address broker) internal {
        vm.prank(SELLER);
        edition.mint{value: 0.12 ether}(broker);
    }

    function list() internal {
        vm.prank(SELLER);
        edition.list(1, 1 ether);
    }

    function buy(address broker) internal {
        vm.prank(BUYER);
        edition.buy{value: 1 ether}(1, broker);
        sample();
        assertEq(edition.ownerOf(1), BUYER);
    }
}

contract PrimaryGasTest is GasFixture {
    function test_MintThirdParty() public {
        mint(ORIGINAL);
        sample();
        assertEq(edition.originalBroker(1), ORIGINAL);
    }

    function test_MintSelf() public {
        mint(SELLER);
        sample();
        assertEq(edition.originalBroker(1), SELLER);
    }

    function test_MintAbsent() public {
        mint(address(0));
        sample();
        assertEq(edition.ownerOf(1), SELLER);
    }

    function test_MintRejectedPush() public {
        mint(address(recipient));
        sample();
        assertEq(edition.pending(address(recipient)), 0.024 ether);
    }
}

contract MintedGasTest is GasFixture {
    function setUp() public override {
        super.setUp();
        mint(ORIGINAL);
    }

    function test_List() public {
        list();
        sample();
        (, uint256 price) = edition.listings(1);
        assertEq(price, 1 ether);
    }

    function test_Gift() public {
        vm.prank(SELLER);
        edition.transferFrom(SELLER, BUYER, 1);
        sample();
        assertEq(edition.ownerOf(1), BUYER);
    }

    function test_LedgerWithdrawal() public {
        vm.prank(ORIGINAL);
        edition.withdrawBroker();
        sample();
        assertEq(ORIGINAL.balance, 1 + 0.042 ether);
    }

    function test_BuybackRelease() public {
        edition.releaseBuyback();
        sample();
        assertEq(edition.buybackBurner().balance, 0.006 ether);
    }

    function test_Svg() public {
        string memory s = edition.svg(1);
        sample();
        emit log_named_uint("bytes", bytes(s).length);
        assertGt(bytes(s).length, 46000);
    }

    function test_TokenURI() public {
        string memory s = edition.tokenURI(1);
        sample();
        emit log_named_uint("bytes", bytes(s).length);
        assertGt(bytes(s).length, 80000);
    }
}

contract ListedGasTest is GasFixture {
    function setUp() public override {
        super.setUp();
        mint(ORIGINAL);
        list();
    }

    function test_Delist() public {
        vm.prank(SELLER);
        edition.delist(1);
        sample();
        (, uint256 price) = edition.listings(1);
        assertEq(price, 0);
    }

    function test_BuyBoth() public {
        buy(ACTIVE);
    }

    function test_BuyOriginalOnly() public {
        buy(address(0));
    }
}

contract UnbrokeredGasTest is GasFixture {
    function setUp() public override {
        super.setUp();
        mint(address(0));
        list();
    }

    function test_BuyNeither() public {
        buy(address(0));
    }

    function test_BuyActiveOnly() public {
        buy(ACTIVE);
    }
}

contract PendingGasTest is GasFixture {
    function setUp() public override {
        super.setUp();
        mint(address(recipient));
        recipient.enable();
    }

    function test_PendingWithdrawal() public {
        vm.prank(address(recipient));
        edition.withdraw();
        sample();
        assertEq(address(recipient).balance, 0.024 ether);
    }
}
