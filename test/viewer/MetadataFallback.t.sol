// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {WhatWorldEdition} from "../../src/WhatWorldEdition.sol";

contract MetadataFallbackBurner {
    receive() external payable {}
}

/// @notice Real-edition eth_call budgets and the SVG fallback used by the static viewer.
/// @dev Low-level staticcalls model a provider's forwarded gas limit. Each is made while the
///      caller has ample gas, so EIP-150's 63/64 rule cannot silently lower that limit.
contract MetadataFallbackTest is Test {
    uint256 private constant CAPPED_GAS = 16_777_216;
    uint256 private constant FULL_GAS = 30_000_000;
    uint256 private constant CALLER_RESERVE = 40_000_000;
    string private constant JSON_PREFIX = "data:application/json;base64,";
    string private constant SVG_PREFIX = "data:image/svg+xml;base64,";

    WhatWorldEdition private edition;

    receive() external payable {}

    function setUp() public {
        vm.chainId(11155111);
        MetadataFallbackBurner burner = new MetadataFallbackBurner();
        edition = new WhatWorldEdition(makeAddr("ops"), makeAddr("artist"), makeAddr("infra"), address(burner));
    }

    function test_CappedSvgAndFullMetadataForFourMintedMeridians() public {
        uint256 price = edition.PRICE();
        vm.deal(address(this), price * 360);
        for (uint256 id = 1; id <= 360; ++id) {
            assertEq(edition.mint{value: price}(address(0)), id);
        }
        assertEq(edition.totalSupply(), 360);

        uint256[4] memory ids = [uint256(1), 61, 181, 360];
        for (uint256 i; i < ids.length; ++i) {
            uint256 id = ids[i];
            (bool svgOk, bytes memory svgReturn, uint256 svgGas) =
                _callWithBudget(abi.encodeWithSelector(edition.svg.selector, id), CAPPED_GAS);
            assertTrue(svgOk, "svg must fit capped provider");
            bytes memory svgBytes = bytes(abi.decode(svgReturn, (string)));
            assertGt(svgBytes.length, 40_000);

            (bool cappedUriOk, bytes memory cappedUriReturn, uint256 cappedUriGas) =
                _callWithBudget(abi.encodeWithSelector(edition.tokenURI.selector, id), CAPPED_GAS);
            assertFalse(cappedUriOk, "tokenURI unexpectedly fits capped provider");
            assertEq(cappedUriReturn.length, 0, "capped call must fail by gas exhaustion");

            (bool fullUriOk, bytes memory uriReturn, uint256 fullUriGas) =
                _callWithBudget(abi.encodeWithSelector(edition.tokenURI.selector, id), FULL_GAS);
            assertTrue(fullUriOk, "tokenURI must fit 30M provider");
            string memory uri = abi.decode(uriReturn, (string));
            string memory json = string(_decodeDataUri(uri, JSON_PREFIX));
            bytes memory image = _decodeDataUri(vm.parseJsonString(json, ".image"), SVG_PREFIX);
            assertEq(image, svgBytes, "decoded tokenURI image differs from capped svg");

            emit log_named_uint("piece", id);
            emit log_named_uint("svg capped call gas including return copy", svgGas);
            emit log_named_uint("tokenURI capped failed call gas", cappedUriGas);
            emit log_named_uint("tokenURI 30M call gas including return copy", fullUriGas);
            emit log_named_uint("svg bytes", svgBytes.length);
        }
    }

    function test_UnmintedTwoHasSvgButNoMetadataAtSupplyOne() public {
        vm.deal(address(this), edition.PRICE());
        assertEq(edition.mint{value: edition.PRICE()}(address(0)), 1);
        assertEq(edition.totalSupply(), 1);

        (bool svgOk, bytes memory svgReturn,) =
            _callWithBudget(abi.encodeWithSelector(edition.svg.selector, 2), CAPPED_GAS);
        assertTrue(svgOk, "unminted plate preview");
        assertGt(bytes(abi.decode(svgReturn, (string))).length, 40_000);

        (bool uriOk, bytes memory reason,) =
            _callWithBudget(abi.encodeWithSelector(edition.tokenURI.selector, 2), FULL_GAS);
        assertFalse(uriOk);
        assertEq(reason, abi.encodeWithSelector(bytes4(keccak256("NonexistentToken(uint256)")), 2));
    }

    function _callWithBudget(bytes memory callData, uint256 budget)
        private
        view
        returns (bool ok, bytes memory result, uint256 used)
    {
        assertGt(gasleft(), budget * 64 / 63 + CALLER_RESERVE, "caller gas cannot isolate budget");
        uint256 beforeCall = gasleft();
        (ok, result) = address(edition).staticcall{gas: budget}(callData);
        used = beforeCall - gasleft();
    }

    function _decodeDataUri(string memory uri, string memory prefix) private pure returns (bytes memory out) {
        bytes memory source = bytes(uri);
        bytes memory header = bytes(prefix);
        require(source.length > header.length, "empty data URI");
        for (uint256 i; i < header.length; ++i) {
            require(source[i] == header[i], "wrong data URI prefix");
        }

        uint256 encodedLength = source.length - header.length;
        require(encodedLength % 4 == 0, "base64 length");
        uint256 padding = source[source.length - 1] == "=" ? (source[source.length - 2] == "=" ? 2 : 1) : 0;
        out = new bytes(encodedLength / 4 * 3 - padding);
        uint256 bits;
        uint256 count;
        uint256 written;
        for (uint256 i = header.length; i < source.length - padding; ++i) {
            uint8 c = uint8(source[i]);
            uint256 v;
            if (c >= 65 && c <= 90) v = c - 65;
            else if (c >= 97 && c <= 122) v = c - 71;
            else if (c >= 48 && c <= 57) v = c + 4;
            else if (c == 43) v = 62;
            else if (c == 47) v = 63;
            else revert("base64 character");
            bits = ((bits << 6) | v) & 0xffffff;
            count += 6;
            if (count >= 8) {
                count -= 8;
                out[written++] = bytes1(uint8(bits >> count));
            }
        }
        require(written == out.length, "base64 decode");
    }
}
