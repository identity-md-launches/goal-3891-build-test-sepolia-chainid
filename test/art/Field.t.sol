// SPDX-License-Identifier: CC0-1.0
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {PenroseField} from "../../src/art/PenroseField.sol";

contract FieldHarness {
    function payload() external pure returns (bytes memory) {
        return PenroseField.packed();
    }

    function render() external pure returns (string memory) {
        return PenroseField.svg(PenroseField.packed());
    }
}

contract FieldTest is Test {
    FieldHarness internal h;

    function setUp() public {
        h = new FieldHarness();
    }

    function testPinnedPayloadAndHeader() public {
        bytes memory p = h.payload();
        assertEq(p.length, 9865);
        assertEq(uint8(p[0]), uint8(bytes1("P")));
        assertEq(uint8(p[1]), uint8(bytes1("F")));
        assertEq(uint8(p[2]), 1);
        assertEq(uint8(p[3]), 13);
        uint256 count = (uint16(uint8(p[4 + 13 * 4])) << 8) | uint8(p[5 + 13 * 4]);
        assertEq(count, 893);
    }

    function testRenderHasAllPathsAndDeterministicOutput() public {
        string memory a = h.render();
        string memory b = h.render();
        assertEq(keccak256(bytes(a)), keccak256(bytes(b)));
        bytes memory x = bytes(a);
        uint256 paths;
        for (uint256 i; i + 5 < x.length; ++i) {
            if (x[i] == "<" && x[i + 1] == "p" && x[i + 2] == "a" && x[i + 3] == "t" && x[i + 4] == "h") ++paths;
        }
        assertEq(paths, 893);
        assertTrue(x.length > 60000);
    }
}
