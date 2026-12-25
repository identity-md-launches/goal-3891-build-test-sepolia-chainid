// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Script} from "forge-std/Script.sol";
import {WhatWorldEdition} from "../src/WhatWorldEdition.sol";

/// @notice Local Sepolia simulation. No key, broadcast or post-construction setup.
contract Rehearse is Script {
    address private constant TREASURY = 0x4e0fA57Bde726079356537E2F34d671E9F41ADbc;
    // keccak256(STOP || PlateTemplate.text() || PenroseField.packed())
    bytes32 private constant ART_HASH = 0x20710bf3e97ee86a3f944239e413dff3610915868544750db9906d70be8d6e0e;

    error WrongChain(uint256 chainId);
    error MissingInput();
    error MissingBurnerCode(address burner);

    function run(address ops, address artist, address infrastructure, address burner)
        external
        returns (WhatWorldEdition edition, address pointer)
    {
        if (block.chainid != 11155111) revert WrongChain(block.chainid);
        if (ops == address(0) || artist == address(0) || infrastructure == address(0) || burner == address(0)) {
            revert MissingInput();
        }
        if (burner.code.length == 0) revert MissingBurnerCode(burner);

        edition = new WhatWorldEdition(ops, artist, infrastructure, burner);
        address nft = address(edition);
        require(nft.code.length > 0, "missing NFT");
        pointer = edition.artPointer();
        require(pointer == vm.computeCreateAddress(nft, 1) && vm.getNonce(nft) == 2, "unexpected child");
        require(pointer.code.length == 20404 && pointer.codehash == ART_HASH, "wrong artwork");
        require(address(edition.ledger()) == nft && address(edition.renderer()) == nft, "external component");
        require(edition.treasury() == TREASURY && edition.SEPOLIA_TREASURY() == TREASURY, "wrong treasury");
        require(edition.ops() == ops && edition.artist() == artist, "wrong ops or artist");
        require(edition.infrastructure() == infrastructure && edition.buybackBurner() == burner, "wrong routing");
        require(edition.PRICE() == 0.12 ether && edition.PRICE_UNIT() == 10000, "wrong pricing");
        require(edition.MAX_SUPPLY() == 360 && edition.totalSupply() == 0, "wrong supply");
        require(keccak256(bytes(edition.symbol())) == keccak256("WWD2"), "wrong symbol");
    }
}
