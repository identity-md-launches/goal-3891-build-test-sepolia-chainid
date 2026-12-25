// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {WhatWorldEdition} from "../../src/WhatWorldEdition.sol";

/// @dev Local fixture that accepts ETH. It buys and burns nothing.
contract ReleaseEthSink {
    receive() external payable {}
}

/// @notice Runs the release creation code in the local EVM. test/release/export.test.mjs passes the committed
///         bytes in WWD2_RELEASE_CREATION. Without it, the bytes of the current build are used.
contract ReleaseTest is Test {
    // keccak256(STOP || PlateTemplate.text() || PenroseField.packed())
    bytes32 private constant ART_HASH = 0x20710bf3e97ee86a3f944239e413dff3610915868544750db9906d70be8d6e0e;

    address private ops = makeAddr("WWD2 release fixture: ops");
    address private artist = makeAddr("WWD2 release fixture: artist");
    address private infrastructure = makeAddr("WWD2 release fixture: infrastructure");
    address private burner;
    WhatWorldEdition private edition;

    function setUp() public {
        vm.chainId(11155111);
        burner = address(new ReleaseEthSink());
        bytes memory built = type(WhatWorldEdition).creationCode;
        bytes memory creation = vm.envOr("WWD2_RELEASE_CREATION", built);
        assertEq(keccak256(creation), keccak256(built), "release bytes differ from this build");
        bytes memory initcode = bytes.concat(creation, abi.encode(ops, artist, infrastructure, burner));
        address made;
        assembly ("memory-safe") {
            made := create(0, add(initcode, 0x20), mload(initcode))
        }
        assertTrue(made != address(0), "creation failed");
        edition = WhatWorldEdition(made);
    }

    function test_OneEditionAndOneChild() public {
        address nft = address(edition);
        address child = edition.artPointer();
        assertEq(child, vm.computeCreateAddress(nft, 1));
        assertEq(vm.getNonce(nft), 2);
        assertEq(vm.getNonce(child), 1);
        assertEq(child.code.length, 20_404);
        assertEq(child.codehash, ART_HASH);
        assertEq(edition.ops(), ops);
        assertEq(edition.artist(), artist);
        assertEq(edition.infrastructure(), infrastructure);
        assertEq(edition.buybackBurner(), burner);
        assertEq(edition.treasury(), edition.SEPOLIA_TREASURY());
        // Read by export.test.mjs, which rebuilds this runtime from the template.
        emit log_named_address("release.ops", ops);
        emit log_named_address("release.artist", artist);
        emit log_named_address("release.infrastructure", infrastructure);
        emit log_named_address("release.burner", burner);
        emit log_named_address("release.edition", nft);
        emit log_named_address("release.child", child);
        emit log_named_bytes32("release.childHash", child.codehash);
        emit log_named_bytes("release.runtime", nft.code);
    }

    /// @dev Upstream ImdBuybackBurner.burnEth starts with house.owner(), so this edition cannot be its house.
    function test_EditionHasNoOwnerForABurnerHouse() public view {
        (bool ok, bytes memory data) = address(edition).staticcall(abi.encodeWithSignature("owner()"));
        assertFalse(ok);
        assertEq(data.length, 0);
    }
}
