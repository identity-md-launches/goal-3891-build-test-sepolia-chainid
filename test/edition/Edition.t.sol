// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {WhatWorldEdition} from "../../src/WhatWorldEdition.sol";
import {PlateRenderer} from "../../src/render/PlateRenderer.sol";
import {PlateTemplate} from "../../src/render/PlateTemplate.sol";
import {PenroseField} from "../../src/art/PenroseField.sol";
import {LibString} from "../../src/libraries/LibString.sol";

contract EditionBurner {
    uint256 public received;

    receive() external payable {
        received += msg.value;
    }
}

contract EditionRejector {
    bool public accept;

    receive() external payable {
        require(accept, "closed");
    }

    function setAccept(bool value) external {
        accept = value;
    }

    function withdraw(address edition) external {
        WhatWorldEdition(payable(edition)).withdraw();
    }
}

contract EditionFactory {
    function deploy(address ops_, address artist_, address infra_, address burner_) external returns (address) {
        return address(new WhatWorldEdition(ops_, artist_, infra_, burner_));
    }
}

contract EditionTest is Test {
    using LibString for uint256;

    receive() external payable {}

    address internal constant TREASURY = 0x4e0fA57Bde726079356537E2F34d671E9F41ADbc;
    address internal ops;
    address internal artist;
    address internal infra;
    address internal broker;
    address internal buyerBroker;
    EditionBurner internal burner;
    WhatWorldEdition internal edition;

    function setUp() public {
        vm.chainId(11155111);
        ops = makeAddr("ops");
        artist = makeAddr("artist");
        infra = makeAddr("infra");
        broker = makeAddr("original broker");
        buyerBroker = makeAddr("buyer broker");
        burner = new EditionBurner();
        edition = new WhatWorldEdition(ops, artist, infra, address(burner));
    }

    function test_ChainAndImmutableConfiguration() public view {
        assertEq(block.chainid, 11155111);
        assertEq(edition.ops(), ops);
        assertEq(edition.artist(), artist);
        assertEq(edition.infrastructure(), infra);
        assertEq(edition.treasury(), TREASURY);
        assertEq(edition.buybackBurner(), address(burner));
        assertEq(address(edition.ledger()), address(edition));
        assertEq(address(edition.renderer()), address(edition));
        assertEq(edition.symbol(), "WWD2");
        assertEq(edition.PRICE(), 0.12 ether);
        assertEq(edition.MAX_SUPPLY(), 360);
        assertTrue(edition.BUYBACK() != address(0));
    }

    function test_DeploymentHasOneDataPointerAndNoAdmin() public {
        address pointer = edition.artPointer();
        assertEq(pointer, vm.computeCreateAddress(address(edition), 1));
        assertEq(vm.getNonce(address(edition)), 2, "edition plus exactly one CREATE");
        bytes memory code = pointer.code;
        bytes memory expected = bytes.concat(hex"00", PlateTemplate.text(), PenroseField.packed());
        assertEq(keccak256(code), keccak256(expected));
        assertEq(uint8(code[0]), 0);
        assertGt(address(edition).code.length, 0);
        assertEq(edition.pending(address(this)), 0);
        (bool hasOwner,) = address(edition).staticcall(abi.encodeWithSignature("owner()"));
        assertFalse(hasOwner, "no admin getter");
    }

    function test_InvalidConstructorInputsAndUnclaimableBroker() public {
        vm.expectRevert(bytes4(keccak256("ZeroAddress()")));
        new WhatWorldEdition(address(0), artist, infra, address(burner));
        vm.expectRevert(bytes4(keccak256("InvalidBurner(address)")));
        new WhatWorldEdition(ops, artist, infra, ops);

        EditionFactory factory = new EditionFactory();
        address futureEdition = vm.computeCreateAddress(address(factory), 1);
        address futurePointer = vm.computeCreateAddress(futureEdition, 1);
        vm.expectRevert(abi.encodeWithSelector(WhatWorldEdition.UnclaimablePayee.selector, futurePointer));
        factory.deploy(futurePointer, artist, infra, address(burner));
    }

    function test_InvalidBrokerDestinations() public {
        vm.deal(address(this), 1 ether);
        uint256 price = edition.PRICE();
        address buyback = edition.BUYBACK();
        address pointer = edition.artPointer();
        vm.expectRevert(abi.encodeWithSelector(bytes4(keccak256("InvalidBroker(address)")), address(edition)));
        edition.mint{value: price}(address(edition));
        vm.expectRevert(abi.encodeWithSelector(bytes4(keccak256("InvalidBroker(address)")), buyback));
        edition.mint{value: price}(buyback);
        vm.expectRevert(abi.encodeWithSelector(bytes4(keccak256("InvalidBroker(address)")), pointer));
        edition.mint{value: price}(pointer);
        assertEq(edition.totalSupply(), 0);
    }

    function test_PreviewAndUnmintedTokenURI() public {
        vm.expectRevert(abi.encodeWithSelector(bytes4(keccak256("NonexistentToken(uint256)")), 1));
        edition.tokenURI(1);
        string memory svg = edition.svg(1);
        assertGt(bytes(svg).length, 10_000);
        assertTrue(_contains(bytes(svg), "Piece 001 of 360"));
    }

    function test_ActualSvgAndTokenURITrackOwnershipAndEscrow() public {
        vm.deal(address(this), 1 ether);
        uint256 id = edition.mint{value: edition.PRICE()}(broker);
        vm.pauseGasMetering();
        string memory svgBefore = edition.svg(id);
        string memory uriBefore = edition.tokenURI(id);
        vm.resumeGasMetering();
        assertTrue(_contains(bytes(uriBefore), "data:application/json;base64,"));
        address recipient = makeAddr("recipient");
        edition.transferFrom(address(this), recipient, id);
        assertEq(edition.ownerOf(id), recipient);
        vm.pauseGasMetering();
        assertEq(edition.tokenURI(id), uriBefore);
        vm.resumeGasMetering();
        vm.prank(recipient);
        edition.list(id, 1 ether);
        assertEq(edition.ownerOf(id), address(edition));
        vm.pauseGasMetering();
        assertEq(edition.svg(id), svgBefore);
        assertEq(edition.tokenURI(id), uriBefore);
        vm.resumeGasMetering();
        vm.deal(buyerBroker, 2 ether);
        vm.prank(buyerBroker);
        edition.buy{value: 1 ether}(id, address(0));
        assertEq(edition.ownerOf(id), buyerBroker);
        vm.pauseGasMetering();
        assertEq(edition.svg(id), svgBefore);
        assertEq(edition.tokenURI(id), uriBefore);
        vm.resumeGasMetering();
    }

    function test_MintResalePullFallbackAndBuybackClaim() public {
        EditionRejector rejector = new EditionRejector();
        WhatWorldEdition local = new WhatWorldEdition(address(rejector), artist, infra, address(burner));
        vm.deal(address(this), 2 ether);
        uint256 rejectorBefore = address(rejector).balance;
        uint256 id = local.mint{value: local.PRICE()}(broker);
        assertEq(local.originalBroker(id), broker);
        assertEq(local.pending(address(rejector)), 0.006 ether);
        assertEq(address(rejector).balance, rejectorBefore);
        assertEq(local.balances(broker), 0.018 ether);
        assertEq(local.balances(local.BUYBACK()), 0.006 ether);

        address seller = makeAddr("seller");
        local.transferFrom(address(this), seller, id);
        vm.prank(seller);
        local.list(id, 10_000);
        vm.deal(buyerBroker, 10_000);
        vm.prank(buyerBroker);
        local.buy{value: 10_000}(id, buyerBroker);
        assertEq(local.originalBroker(id), broker, "grandfather is immutable");
        assertEq(local.balances(buyerBroker), 250);
        assertEq(broker.balance, 0.024 ether + 550);
        assertEq(seller.balance, 9_000);
        assertEq(artist.balance, 0.0024 ether + 200);

        vm.prank(buyerBroker);
        local.transferFrom(buyerBroker, seller, id);
        vm.prank(seller);
        local.list(id, 20_000);
        address noBrokerBuyer = makeAddr("no broker buyer");
        vm.deal(noBrokerBuyer, 20_000);
        vm.prank(noBrokerBuyer);
        local.buy{value: 20_000}(id, address(0));
        assertEq(local.balances(local.BUYBACK()), 0.006 ether + 500, "missing active broker routes to buyback");
        assertEq(broker.balance, 0.024 ether + 1_650, "grandfather share on each sale");

        vm.expectRevert(bytes4(keccak256("TransferFailed()")));
        vm.prank(address(rejector));
        local.withdraw();
        rejector.setAccept(true);
        vm.prank(address(rejector));
        local.withdraw();
        assertEq(local.pending(address(rejector)), 0);
        vm.prank(buyerBroker);
        local.withdrawBroker();
        assertEq(local.balances(buyerBroker), 0);
        uint256 burnBefore = burner.received();
        local.releaseBuyback();
        assertEq(burner.received() - burnBefore, 0.006 ether + 500);
    }

    function test_NoBrokerRoutesAndFreeTransfer() public {
        vm.deal(address(this), 1 ether);
        uint256 treasuryBefore = TREASURY.balance;
        uint256 id = edition.mint{value: edition.PRICE()}(address(0));
        assertEq(edition.balances(edition.BUYBACK()), 0.024 ether);
        assertEq(TREASURY.balance - treasuryBefore, 0.024 ether);
        address other = makeAddr("free transfer target");
        edition.transferFrom(address(this), other, id);
        assertEq(edition.originalBroker(id), address(0));
        assertEq(TREASURY.balance - treasuryBefore, 0.024 ether, "gift has no tax");
    }

    function test_BytecodeSizesAndDeploymentGas() public {
        uint256 initLength = type(WhatWorldEdition).creationCode.length + 4 * 32;
        uint256 runtimeLength = address(edition).code.length;
        uint256 beforeGas = gasleft();
        WhatWorldEdition measured = new WhatWorldEdition(ops, artist, infra, address(burner));
        uint256 deploymentGas = beforeGas - gasleft();
        emit log_named_uint("creation bytes including constructor args", initLength);
        emit log_named_uint("runtime bytes", runtimeLength);
        emit log_named_uint("data pointer bytes", measured.artPointer().code.length);
        emit log_named_uint("deployment gas including data", deploymentGas);
        emit log_named_string("constructor ABI", "(address ops,address artist,address infrastructure,address burner)");
        assertLe(runtimeLength, 24_576);
        assertLe(initLength, 49_152);
    }

    function test_ReadGasReport() public {
        vm.deal(address(this), 1 ether);
        edition.mint{value: edition.PRICE()}(address(0));
        uint256 beforeCall = gasleft();
        edition.svg(1);
        emit log_named_uint("svg call gas", beforeCall - gasleft());
        beforeCall = gasleft();
        edition.tokenURI(1);
        emit log_named_uint("tokenURI call gas", beforeCall - gasleft());
    }

    function testFuzz_MintSplitConservesExactBps(uint256 seed) public {
        address who;
        if (seed % 3 == 1) who = address(this); // self broker
        else if (seed % 3 == 2) who = makeAddr("fuzz broker"); // independent broker
        vm.deal(address(this), 1 ether);
        uint256 beforeBroker = edition.balances(who);
        uint256 beforeDirect = who.balance;
        uint256 id = edition.mint{value: edition.PRICE()}(who);
        assertEq(uint256(500 + 500 + 200 + 1_500 + 2_000 + 5_300), uint256(10_000));
        if (who == address(0)) {
            assertEq(edition.balances(edition.BUYBACK()), 24_000_000_000_000_000);
        } else {
            assertEq(edition.balances(who) - beforeBroker, 18_000_000_000_000_000);
            if (who == address(this)) {
                assertEq(beforeDirect - who.balance, 96_000_000_000_000_000);
            } else {
                assertEq(who.balance - beforeDirect, 24_000_000_000_000_000);
            }
            assertEq(edition.balances(edition.BUYBACK()), 6_000_000_000_000_000);
        }
        assertEq(edition.originalBroker(id), who);
    }

    function _contains(bytes memory haystack, string memory needle) private pure returns (bool) {
        bytes memory n = bytes(needle);
        if (n.length > haystack.length) return false;
        for (uint256 i; i <= haystack.length - n.length; ++i) {
            bool match_ = true;
            for (uint256 j; j < n.length; ++j) {
                if (haystack[i + j] != n[j]) {
                    match_ = false;
                    break;
                }
            }
            if (match_) return true;
        }
        return false;
    }
}
