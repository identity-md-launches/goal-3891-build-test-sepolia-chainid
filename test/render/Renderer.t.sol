// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {PlateRenderer} from "../../src/render/PlateRenderer.sol";
import {PlateTemplate} from "../../src/render/PlateTemplate.sol";
import {PenroseField} from "../../src/art/PenroseField.sol";
import {AccountedDrop} from "../../src/edition/AccountedDrop.sol";
import {LibString} from "../../src/libraries/LibString.sol";

contract EthSink {
    receive() external payable {}
}

/// @dev Runs CREATE one call deep. The creation code comes from the test, so none of it is embedded here.
contract Maker {
    function make(bytes memory initcode) external returns (address made) {
        assembly ("memory-safe") {
            made := create(0, add(initcode, 0x20), mload(initcode))
            if iszero(made) {
                let ptr := mload(0x40)
                returndatacopy(ptr, 0, returndatasize())
                revert(ptr, returndatasize())
            }
        }
    }
}

/// @dev The shape of the final edition: one contract is drop, ledger and renderer.
contract InheritedEdition is AccountedDrop, PlateRenderer {
    constructor(address ops_, address artist_, address infra_, address treasury_, address burner_)
        AccountedDrop(address(this), ops_, artist_, infra_, treasury_, burner_)
    {}
}

contract RendererTest is Test {
    using LibString for uint256;

    address internal constant TREASURY = 0x4e0fA57Bde726079356537E2F34d671E9F41ADbc;

    PlateRenderer internal r;

    function setUp() public {
        r = new PlateRenderer();
    }

    // ---------------------------------------------------------------------------- data contract

    function test_Pointer_HoldsStopThenTemplateThenField() public view {
        bytes memory code = r.artPointer().code;
        bytes memory payload = bytes.concat(PlateTemplate.text(), PenroseField.packed());
        assertEq(uint8(code[0]), 0, "STOP prefix");
        assertEq(code.length, payload.length + 1, "pointer size");
        assertLe(payload.length, 21_500, "payload bound");
        assertEq(keccak256(code), keccak256(bytes.concat(hex"00", payload)), "pointer bytes");
    }

    function test_Pointer_IsTheOnlyDeployment() public view {
        assertEq(r.artPointer(), vm.computeCreateAddress(address(r), 1));
        assertEq(vm.getNonce(address(r)), 2, "one CREATE after EIP-161 nonce 1");
        assertEq(address(r).balance + r.artPointer().balance, 0);
    }

    function test_Pointer_CallDoesNothing() public {
        (bool ok, bytes memory ret) = r.artPointer().call(hex"12345678");
        assertTrue(ok);
        assertEq(ret.length, 0);
    }

    function test_Constructor_RevertsWhenCreateFails() public {
        Maker maker = new Maker();
        address next = vm.computeCreateAddress(address(maker), 1);
        vm.etch(vm.computeCreateAddress(next, 1), hex"01"); // address collision: CREATE returns 0
        vm.expectRevert(PlateRenderer.ArtworkNotStored.selector);
        maker.make{gas: 20_000_000}(type(PlateRenderer).creationCode); // a collision burns all gas given to CREATE
    }

    /// @dev Too little gas to pay for the data contract must not leave a renderer without artwork.
    function test_Constructor_NeverSucceedsWithoutArtwork() public {
        Maker maker = new Maker();
        uint256 made;
        for (uint256 g = 4_200_000; g < 6_600_000; g += 100_000) {
            try maker.make{gas: g}(type(PlateRenderer).creationCode) returns (address renderer) {
                ++made;
                assertEq(PlateRenderer(renderer).artPointer().code.length, r.artPointer().code.length);
            } catch {}
        }
        assertGt(made, 0, "range covers success");
        assertLt(made, 24, "range covers failure");
    }

    function test_Svg_ReadsTheStoredTemplate() public {
        // One byte changed in the data contract must show in the output: "What" -> "Xhat".
        bytes memory code = r.artPointer().code;
        string memory before = r.svg(1);
        uint256 at = _find(code, "What World", 0);
        code[at] = "X";
        vm.etch(r.artPointer(), code);
        string memory changed = r.svg(1);
        assertEq(_find(bytes(changed), "Xhat World", 0), at - 1, "read from offset one");
        assertEq(bytes(changed).length, bytes(before).length);
    }

    function test_Sizes() public {
        uint256 runtime = address(r).code.length;
        uint256 initcode = type(PlateRenderer).creationCode.length;
        emit log_named_uint("runtime bytes", runtime);
        emit log_named_uint("initcode bytes", initcode);
        emit log_named_uint("payload bytes", r.artPointer().code.length - 1);
        assertLe(runtime, 10_000);
        assertLe(initcode, 49_152);
    }

    function test_NoStorageTouched() public {
        vm.record();
        PlateRenderer fresh = new PlateRenderer();
        fresh.svg(77);
        (bytes32[] memory reads, bytes32[] memory writes) = vm.accesses(address(fresh));
        assertEq(reads.length + writes.length, 0);
    }

    // ---------------------------------------------------------------------------- ids and values

    function test_Svg_RejectsIdsOutsideTheEdition() public {
        uint256[4] memory bad = [uint256(0), 361, 1 << 128, type(uint256).max];
        for (uint256 i; i < bad.length; ++i) {
            vm.expectRevert(abi.encodeWithSelector(PlateRenderer.InvalidPlate.selector, bad[i]));
            r.svg(bad[i]);
        }
    }

    function testFuzz_Svg_RejectsIdsAboveSupply(uint256 id) public {
        id = bound(id, 361, type(uint256).max);
        vm.expectRevert(abi.encodeWithSelector(PlateRenderer.InvalidPlate.selector, id));
        r.svg(id);
    }

    function test_Svg_EdgePlates() public view {
        bytes memory a = bytes(r.svg(1));
        _has(a, "Piece 001 of 360");
        _has(a, unicode"000° (001/360)");
        _has(a, "0h 00m 00s (0 s)");
        bytes memory z = bytes(r.svg(360));
        _has(z, "Piece 360 of 360");
        _has(z, unicode"359° (360/360)");
        _has(z, "23h 56m 00s (86160 s)");
    }

    function test_Svg_LuneTransitions() public view {
        _lune(60, 0);
        _lune(61, 1);
        _lune(180, 1);
        _lune(181, 2);
        _lune(300, 2);
        _lune(301, 0);
    }

    function test_Svg_StatesTheInvariants() public view {
        bytes memory s = bytes(r.svg(200));
        _has(s, "R = 6,371,009 m");
        _has(s, "R=6371009 m");
        _has(s, unicode"Curvature excess 4π/3");
        _has(s, "49 surface + 15 elev");
        _has(s, "49+15 = 64 bits");
        _has(s, unicode"R/r = φ (1.618…)");
        _has(s, 'viewBox="0 0 1000 1250" width="1000" height="1250"');
        _has(s, '<g id="field" clip-path="url(#cf)"');
        _has(s, unicode"HAT · TILE(1, √3)");
    }

    /// @dev Points computed from the projection by hand: at degree 0 the lune boundaries cross the
    ///      equator at x = 500 +- 236 sin 60 and y = 548 + 236 cos 60 sin 22; at degree 60 one faces.
    function test_Svg_GlobeTurnsWithTheDegree() public view {
        bytes memory a = _boundaries(1);
        _has(a, " 704.4,592.2 ");
        _has(a, " 295.6,592.2 ");
        bytes memory b = _boundaries(61);
        _has(b, " 500,636.4 ");
        _has(b, " 500,784");
        assertEq(_find(b, " 704.4,592.2 ", 0), type(uint256).max);
    }

    // ---------------------------------------------------------------------------- all plates

    function test_Svg_All360_AreDistinctSafeAndLabelled() public {
        vm.pauseGasMetering();
        bytes memory first = bytes(r.svg(1));
        _checkMarkup(first); // whole document, field included
        uint256 at = _find(first, '<g id="field"', 0);
        bytes32 fieldDigest = keccak256(_cut(first, at, _find(first, "</g>", at) + 4));
        bytes32[] memory globes = new bytes32[](360);
        uint256 min = type(uint256).max;
        uint256 max;
        for (uint256 id = 1; id <= 360; ++id) {
            (bytes32 globe, uint256 size) = this.inspect(id, fieldDigest); // own frame, so memory is released
            for (uint256 k; k < id - 1; ++k) {
                assertTrue(globes[k] != globe, "globe geometry repeats");
            }
            globes[id - 1] = globe;
            if (size < min) min = size;
            if (size > max) max = size;
        }
        vm.resumeGasMetering();
        emit log_named_uint("smallest svg", min);
        emit log_named_uint("largest svg", max);
        assertLt(max, 48_000);
    }

    /// @dev Checks one plate's markup and labels; returns the digest of its globe drawing.
    function inspect(uint256 id, bytes32 fieldDigest) external view returns (bytes32 globe, uint256 size) {
        bytes memory s = bytes(r.svg(id));
        uint256 d = id - 1;
        string memory piece = _pad3(id);
        string memory degree = _pad3(d);
        _has(s, string.concat("<title>What World ", piece, unicode"/360 · ", degree, unicode"° · "));
        _has(s, string.concat('<g id="hand" transform="rotate(', d.toString(), ' 500 548)"'));
        string memory clock = string.concat(
            (d * 240 / 3600).toString(), "h ", _pad2(d * 240 / 60 % 60), "m 00s (", (d * 240).toString(), " s)"
        );
        _has(s, clock);
        // The field is the same on every plate; plate 1 is read in full by the caller.
        uint256 field = _find(s, '<g id="field"', 0);
        uint256 fieldEnd = _find(s, "</g>", field) + 4;
        require(keccak256(_cut(s, field, fieldEnd)) == fieldDigest, "field differs");
        _checkMarkup(bytes.concat(_cut(s, 0, field), _cut(s, fieldEnd, s.length)));
        uint256 from = _find(s, '<g id="globe"', 0);
        return (keccak256(_cut(s, from, _find(s, "</g>", from))), s.length);
    }

    function test_Svg_FieldMatchesTheLandedDecoder() public view {
        bytes memory mine = bytes(r.svg(1));
        bytes memory reference_ = bytes(PenroseField.svg(PenroseField.packed()));
        uint256 a = _find(mine, '<g id="field"', 0);
        uint256 end = _find(mine, "</g>", a);
        uint256 b;
        uint256 shapes;
        uint256 paths;
        bytes32 fill;
        while (true) {
            // Mine: fill first, one path per run. Landed decoder: one path per shape, fill after it.
            a = _next(mine, a, "<Mz");
            if (a >= end) break;
            if (mine[a] == "<") {
                if (mine[a + 1] == "p") {
                    ++paths;
                    // <path fill="#RRGGBB" fill-opacity=".NN" d="
                    fill = keccak256(abi.encodePacked(_cut(mine, a + 13, a + 19), _cut(mine, a + 36, a + 38)));
                }
                ++a;
                continue;
            }
            if (mine[a] == "z") {
                ++a;
                continue;
            }
            b = _next(reference_, b, "M");
            int256[8] memory p;
            int256[8] memory q;
            uint256 n;
            (p[0], a) = _int(mine, a + 1);
            (p[1], a) = _int(mine, a);
            (q[0], b) = _int(reference_, b + 1);
            (q[1], b) = _int(reference_, b);
            for (n = 2; mine[a] != "z"; ++n) {
                (p[n], a) = _int(mine, a);
                p[n] += p[n - 2]; // relative edges
                (q[n], b) = _int(reference_, b);
            }
            assertEq(keccak256(abi.encode(p)), keccak256(abi.encode(q)), "vertices");
            // Z" fill="#rrggbb" fill-opacity="0.NN"
            assertEq(reference_[b], bytes1("Z"), "same vertex count");
            bytes memory rgb = bytes(vm.toUppercase(string(_cut(reference_, b + 10, b + 16))));
            assertEq(fill, keccak256(abi.encodePacked(rgb, _cut(reference_, b + 34, b + 36))), "fill");
            ++shapes;
        }
        assertEq(shapes, PenroseField.RHOMBS);
        assertEq(paths, 13);
    }

    // ---------------------------------------------------------------------------- determinism

    function test_Svg_SampleDigestsAndGas() public {
        uint256[5] memory ids = [uint256(1), 61, 181, 301, 360];
        bytes32[5] memory pinned = [
            bytes32(0x1ab4a65a582bbe610ca1b15e3a696ef626cfdafbb4e929caa68c3797e2537d7c),
            bytes32(0x13d6d1da5a28f8f204fdbd3b5bb010b3eba73607091902c63d66812ba4b23613),
            bytes32(0x125c67a9dba817850e34b06640ffb1c8fdf55ad81b903c9df0b3490221776005),
            bytes32(0xc2c89268d94d5154e81664441e8568b5246220df70796bfdf75b0ee65e856e0b),
            bytes32(0xb79433bd70df8865944b975134450407e94470105a4292fdc6bea8020c9bc9c1)
        ];
        for (uint256 i; i < ids.length; ++i) {
            uint256 g = gasleft();
            string memory s = r.svg(ids[i]);
            g -= gasleft();
            emit log_named_uint("plate", ids[i]);
            emit log_named_uint("  svg bytes", bytes(s).length);
            emit log_named_uint("  render gas", g);
            emit log_named_bytes32("  keccak256", keccak256(bytes(s)));
            assertLt(g, 12_000_000);
            assertEq(keccak256(bytes(s)), pinned[i], "pinned digest");
        }
    }

    /// forge-config: default.fuzz.runs = 24
    function testFuzz_Svg_SameForEveryCallerBlockAndInstance(uint256 id, address caller, uint64 number, uint64 time)
        public
    {
        id = bound(id, 1, 360);
        bytes32 digest = keccak256(bytes(r.svg(id)));
        PlateRenderer other = new PlateRenderer();
        vm.roll(number);
        vm.warp(time);
        vm.chainId(11155111);
        vm.prevrandao(keccak256(abi.encode(number, time)));
        vm.prank(caller, caller);
        assertEq(keccak256(bytes(r.svg(id))), digest);
        vm.prank(caller);
        assertEq(keccak256(bytes(other.svg(id))), digest);
    }

    // ---------------------------------------------------------------------------- tokenURI

    function test_TokenURI_ThroughExistingBase() public {
        address payee = address(new EthSink());
        _checkTokenURI(new AccountedDrop(address(r), payee, payee, payee, TREASURY, payee));
    }

    function test_TokenURI_ThroughInheritedRenderer() public {
        address payee = address(new EthSink());
        InheritedEdition e = new InheritedEdition(payee, payee, payee, TREASURY, payee);
        assertEq(address(e.renderer()), address(e));
        emit log_named_uint("inherited edition runtime", address(e).code.length);
        emit log_named_uint("inherited edition initcode", type(InheritedEdition).creationCode.length + 160);
        assertLe(address(e).code.length, 24_576);
        assertLe(type(InheritedEdition).creationCode.length + 160, 49_152);
        _checkTokenURI(e);
    }

    function _checkTokenURI(AccountedDrop drop) private {
        address minter = makeAddr("minter");
        vm.deal(minter, 0.24 ether);
        vm.startPrank(minter);
        drop.mint{value: 0.12 ether}(address(0));
        drop.mint{value: 0.12 ether}(address(0));
        vm.stopPrank();

        uint256 g = gasleft();
        string memory uri = drop.tokenURI(2);
        g -= gasleft();
        emit log_named_uint("tokenURI gas", g);
        emit log_named_uint("tokenURI bytes", bytes(uri).length);
        assertLt(g, 25_000_000, "tokenURI gas");

        bytes memory json = _decode64(bytes(uri), bytes("data:application/json;base64,").length);
        _has(json, unicode'{"name":"What World — The Perfect Sphere of the Trinity #2"');
        bytes memory key = '"image":"data:image/svg+xml;base64,';
        uint256 from = _find(json, key, 0) + key.length;
        assertEq(string(_cut(json, json.length - 2, json.length)), '"}');
        bytes memory image = _decode64(_cut(json, from, json.length - 2), 0);
        assertEq(keccak256(image), keccak256(bytes(r.svg(2))), "image is the plate");

        vm.expectRevert(abi.encodeWithSignature("NonexistentToken(uint256)", 3));
        drop.tokenURI(3);
    }

    // ---------------------------------------------------------------------------- helpers

    function _lune(uint256 id, uint256 lune) private view {
        bytes memory s = bytes(r.svg(id));
        string[3] memory label = [
            unicode"0 · Turtle [−60°, +60°)", unicode"1 · Hat [60°, 180°)", unicode"2 · Spook [180°, 300°)"
        ];
        string[3] memory accent = ["#10B981", "#4B5BD6", "#D9468F"];
        assertEq(((id - 1 + 60) % 360) / 120, lune);
        for (uint256 i; i < 3; ++i) {
            assertEq(_find(s, bytes(label[i]), 0) != type(uint256).max, i == lune, "lune label");
            _has(s, string.concat('<path fill="', accent[i], '" fill-opacity=', i == lune ? '".5"' : '".36"'));
        }
        _has(s, string.concat('r="3.6" fill="', accent[lune], '"'));
    }

    function _boundaries(uint256 id) private view returns (bytes memory) {
        bytes memory s = bytes(r.svg(id));
        uint256 from = _find(s, 'stroke="#FFE27A" stroke-width="2.4" d="', 0);
        return _cut(s, from, _find(s, "/>", from));
    }

    /// @dev A strict reader for the plain markup used here: known elements and attributes only,
    ///      balanced tags, quoted values, url() limited to fragments, printable text.
    function _checkMarkup(bytes memory s) private pure {
        bytes32[16] memory open;
        uint256 depth;
        uint256 i;
        require(_starts(s, 0, '<svg xmlns="http://www.w3.org/2000/svg" '), "root");
        while (i < s.length) {
            if (s[i] != "<") {
                require(uint8(s[i]) >= 0x20 && s[i] != "&" && s[i] != "~" && s[i] != ">", "text");
                require(depth != 0, "text outside root");
                ++i;
                continue;
            }
            ++i;
            bool close = s[i] == "/";
            if (close) ++i;
            uint256 from = i;
            while (_isName(s[i])) ++i;
            bytes32 tag = keccak256(_cut(s, from, i));
            if (close) {
                require(s[i] == ">" && depth != 0 && open[--depth] == tag, "closing tag");
                ++i;
                if (depth == 0) break;
                continue;
            }
            require(_knownElement(tag), "element");
            while (s[i] == " ") {
                from = ++i;
                while (_isName(s[i])) ++i;
                bytes32 attribute = keccak256(_cut(s, from, i));
                require(_plainAttribute(s, from, i), "attribute");
                require(s[i] == "=" && s[i + 1] == '"', "quoted value");
                i += 2;
                from = i;
                if (attribute == keccak256("d")) i = _skipPathData(s, i);
                while (s[i] != '"') {
                    require(uint8(s[i]) >= 0x20 && s[i] != "<" && s[i] != "&" && s[i] != "~", "value");
                    if (s[i] == ":" || (s[i] == "/" && s[i + 1] == "/")) {
                        require(attribute == keccak256("xmlns"), "external reference");
                    }
                    if (_starts(s, i, "url(")) require(s[i + 4] == "#", "url is a fragment");
                    ++i;
                }
                ++i;
            }
            if (s[i] == "/") {
                require(s[i + 1] == ">", "empty tag");
                i += 2;
            } else {
                require(s[i] == ">", "tag end");
                ++i;
                open[depth++] = tag;
            }
        }
        require(depth == 0 && i == s.length, "one complete document");
    }

    /// @dev First byte at or after `at` that is not a digit, space, comma, point, minus or path command.
    function _skipPathData(bytes memory s, uint256 at) private pure returns (uint256) {
        bytes memory allowed = " ,.-0123456789MLHVAlhvzZ";
        uint256 set;
        for (uint256 i; i < allowed.length; ++i) {
            set |= 1 << uint8(allowed[i]);
        }
        assembly ("memory-safe") {
            let base := add(s, 32)
            for {} and(shr(byte(0, mload(add(base, at))), set), 1) {} { at := add(at, 1) }
        }
        return at;
    }

    function _knownElement(bytes32 tag) private pure returns (bool) {
        return tag == keccak256("path") || tag == keccak256("text") || tag == keccak256("circle")
            || tag == keccak256("g") || tag == keccak256("stop") || tag == keccak256("tspan") || tag == keccak256("svg")
            || tag == keccak256("defs") || tag == keccak256("title") || tag == keccak256("desc")
            || tag == keccak256("clipPath") || tag == keccak256("linearGradient") || tag == keccak256("radialGradient");
    }

    /// @dev No event handler, link, source or style attribute.
    function _plainAttribute(bytes memory s, uint256 from, uint256 to) private pure returns (bool) {
        if (to == from || _starts(s, from, "on") || _starts(s, from, "src") || _starts(s, from, "style")) return false;
        return !_starts(s, from, "href") && !_starts(s, from, "xlink");
    }

    function _isName(bytes1 c) private pure returns (bool) {
        return (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || (c >= "0" && c <= "9") || c == "-";
    }

    function _starts(bytes memory s, uint256 at, bytes memory word) private pure returns (bool) {
        if (at + word.length > s.length) return false;
        for (uint256 i; i < word.length; ++i) {
            if (s[at + i] != word[i]) return false;
        }
        return true;
    }

    /// @dev Index of `word` at or after `from`, or uint256 max. Compares up to 32 bytes at once.
    function _find(bytes memory s, bytes memory word, uint256 from) private pure returns (uint256) {
        if (word.length > s.length) return type(uint256).max;
        uint256 last = s.length - word.length;
        uint256 drop = word.length < 32 ? 256 - 8 * word.length : 0;
        while (from <= last) {
            assembly ("memory-safe") {
                let want := shr(drop, mload(add(word, 32)))
                let base := add(s, 32)
                for {} and(iszero(gt(from, last)), iszero(eq(shr(drop, mload(add(base, from))), want))) {} {
                    from := add(from, 1)
                }
            }
            if (from <= last && _starts(s, from, word)) return from;
            ++from;
        }
        return type(uint256).max;
    }

    function _has(bytes memory s, string memory word) private pure {
        assertTrue(_find(s, bytes(word), 0) != type(uint256).max, string.concat("missing: ", word));
    }

    function _next(bytes memory s, uint256 at, bytes memory any) private pure returns (uint256) {
        for (; at < s.length; ++at) {
            for (uint256 k; k < any.length; ++k) {
                if (s[at] == any[k]) return at;
            }
        }
        return at;
    }

    /// @dev Reads an integer after at most one separator (space, comma, l or L).
    function _int(bytes memory s, uint256 at) private pure returns (int256 v, uint256) {
        if (s[at] == " " || s[at] == "," || s[at] == "l" || s[at] == "L") ++at;
        bool negative = s[at] == "-";
        if (negative) ++at;
        require(s[at] >= "0" && s[at] <= "9", "digit");
        for (; s[at] >= "0" && s[at] <= "9"; ++at) {
            v = v * 10 + int256(uint256(uint8(s[at]) - 48));
        }
        return (negative ? -v : v, at);
    }

    function _cut(bytes memory s, uint256 from, uint256 to) private pure returns (bytes memory out) {
        require(from <= to && to <= s.length, "cut");
        out = new bytes(to - from);
        assembly ("memory-safe") {
            mcopy(add(out, 32), add(add(s, 32), from), sub(to, from))
        }
    }

    function _decode64(bytes memory s, uint256 from) private pure returns (bytes memory out) {
        bytes memory rank = new bytes(128);
        bytes memory table = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        for (uint256 i; i < 64; ++i) {
            rank[uint8(table[i])] = bytes1(uint8(i));
        }
        uint256 n = s.length - from;
        require(n % 4 == 0, "base64 length");
        uint256 cut = s[s.length - 1] != "=" ? 0 : s[s.length - 2] != "=" ? 1 : 2;
        out = new bytes(n / 4 * 3 - cut);
        uint256 w;
        for (uint256 i = from; i < s.length; i += 4) {
            uint256 v;
            for (uint256 k; k < 4; ++k) {
                v = v << 6 | uint8(rank[uint8(s[i + k])]);
            }
            for (uint256 k; k < 3 && w < out.length; ++k) {
                out[w++] = bytes1(uint8(v >> (16 - 8 * k)));
            }
        }
    }

    function _pad3(uint256 v) private pure returns (string memory) {
        return string.concat(v < 100 ? "0" : "", _pad2(v));
    }

    function _pad2(uint256 v) private pure returns (string memory) {
        return string.concat(v < 10 ? "0" : "", v.toString());
    }
}
