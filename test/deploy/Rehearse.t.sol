// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Rehearse} from "../../script/Rehearse.s.sol";
import {WhatWorldEdition} from "../../src/WhatWorldEdition.sol";

/// @dev Simulates receipt of ETH only.
contract RehearsalSink {
    receive() external payable {}
}

contract RehearseTest is Test {
    Rehearse private rehearsal;
    address private ops;
    address private artist;
    address private infrastructure;
    address private burner;

    function _actor(string memory role) private returns (address actor) {
        actor = makeAddr(string.concat("WWD2 rehearsal fixture: ", role));
        assertEq(actor.code.length, 0);
        vm.deal(actor, 0);
    }

    function setUp() public {
        try vm.activeFork() returns (uint256) {
            assertEq(block.chainid, 11155111);
            assertEq(block.number, 12410164);
        } catch {
            vm.chainId(11155111);
        }
        ops = _actor("ops");
        artist = _actor("artist");
        infrastructure = _actor("infrastructure");
        burner = address(new RehearsalSink());
        rehearsal = new Rehearse();
    }

    function test_WrongChain() public {
        vm.chainId(1);
        vm.expectRevert(abi.encodeWithSelector(Rehearse.WrongChain.selector, 1));
        rehearsal.run(ops, artist, infrastructure, burner);
    }

    function test_AllInputsRequired() public {
        vm.expectRevert(Rehearse.MissingInput.selector);
        rehearsal.run(address(0), artist, infrastructure, burner);
        vm.expectRevert(Rehearse.MissingInput.selector);
        rehearsal.run(ops, address(0), infrastructure, burner);
        vm.expectRevert(Rehearse.MissingInput.selector);
        rehearsal.run(ops, artist, address(0), burner);
        vm.expectRevert(Rehearse.MissingInput.selector);
        rehearsal.run(ops, artist, infrastructure, address(0));
    }

    function test_MissingBurnerCode() public {
        vm.expectRevert(abi.encodeWithSelector(Rehearse.MissingBurnerCode.selector, ops));
        rehearsal.run(ops, artist, infrastructure, ops);
    }

    function test_TwoCreations() public {
        uint64 nonce = vm.getNonce(address(rehearsal));
        uint256 beforeGas = gasleft();
        (WhatWorldEdition edition, address pointer) = rehearsal.run(ops, artist, infrastructure, burner);
        emit log_named_uint("run including verification", beforeGas - gasleft());
        address nft = address(edition);
        assertEq(nft, vm.computeCreateAddress(address(rehearsal), nonce));
        assertEq(vm.getNonce(address(rehearsal)), nonce + 1);
        assertEq(pointer, vm.computeCreateAddress(nft, 1));
        assertEq(vm.getNonce(nft), 2);
        assertEq(vm.getNonce(pointer), 1);
        assertGt(nft.code.length, 0);
        assertEq(pointer.code[0], bytes1(0));
        assertEq(edition.artPointer(), pointer);
        assertEq(edition.treasury(), 0x4e0fA57Bde726079356537E2F34d671E9F41ADbc);
        assertEq(edition.buybackBurner(), burner);
    }

    function test_Smoke() public {
        (WhatWorldEdition edition, address pointer) = rehearsal.run(ops, artist, infrastructure, burner);
        uint256 openingBalance = address(edition).balance;
        address seller = _actor("seller");
        address buyer = _actor("buyer");
        address original = _actor("original");
        address active = _actor("active");
        bytes memory preview = bytes(edition.svg(1));
        assertGt(preview.length, 46000);
        assertEq(bytes4(preview), bytes4("<svg"));

        vm.deal(seller, 0.12 ether);
        vm.prank(seller);
        uint256 id = edition.mint{value: 0.12 ether}(original);
        assertEq(id, 1);
        assertEq(edition.ownerOf(id), seller);
        assertEq(edition.originalBroker(id), original);
        assertEq(ops.balance, 0.006 ether);
        assertEq(artist.balance, 0.0024 ether);
        assertEq(infrastructure.balance, 0.0636 ether);
        assertEq(original.balance, 0.024 ether);
        assertEq(edition.balances(original), 0.018 ether);
        assertEq(edition.balances(edition.BUYBACK()), 0.006 ether);

        vm.prank(seller);
        edition.list(id, 1 ether);
        assertEq(edition.ownerOf(id), address(edition));
        vm.deal(buyer, 1 ether);
        vm.prank(buyer);
        edition.buy{value: 1 ether}(id, active);
        assertEq(edition.ownerOf(id), buyer);
        assertEq(edition.originalBroker(id), original);
        assertEq(seller.balance, 0.9 ether);
        assertEq(edition.balances(active), 0.025 ether);
        assertEq(artist.balance, 0.0224 ether);
        assertEq(original.balance, 0.079 ether);
        assertEq(edition.artPointer(), pointer);
        assertEq(keccak256(bytes(edition.svg(id))), keccak256(preview));
        assertEq(edition.totalSupply(), 1);
        uint256 sinkBefore = burner.balance;
        edition.releaseBuyback();
        assertEq(burner.balance - sinkBefore, 0.006 ether);
        assertEq(edition.balances(edition.BUYBACK()), 0);
        assertEq(address(edition).balance - openingBalance, 0.043 ether);
    }
}
