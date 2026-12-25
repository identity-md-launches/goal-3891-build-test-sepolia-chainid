// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {WhatWorldEdition} from "../../src/WhatWorldEdition.sol";
import {LibString} from "../../src/libraries/LibString.sol";
import {MarkupCheck} from "./MarkupCheck.sol";

contract ViewerBurner {
    receive() external payable {}
}

/// @notice The read path of the static viewer described in docs/VIEWER.md. Local simulation only.
/// @dev Plate sweeps pause gas metering and do each plate in its own call frame, so memory is
///      released between plates. test_ReadGasAndPayloadSizes measures with metering on.
contract ViewerTest is Test {
    using LibString for uint256;
    using LibString for address;

    uint256 internal constant PRICE = 0.12 ether;
    string internal constant JSON_PREFIX = "data:application/json;base64,";
    string internal constant SVG_PREFIX = "data:image/svg+xml;base64,";

    // Pinned outputs, quoted in docs/VIEWER.md.
    /// @dev keccak256 of the 360 sha256(svg) digests concatenated in id order.
    bytes32 internal constant MANIFEST = 0xabd6e79cbfc244ae41be44fdcfc3c48776cfee7c9ed4e056bb90d31e160bca5e;

    WhatWorldEdition internal edition;
    WhatWorldEdition internal twin; // second deployment: digests do not depend on the address
    address internal broker;

    receive() external payable {}

    function setUp() public {
        vm.chainId(11155111);
        ViewerBurner burner = new ViewerBurner();
        edition = new WhatWorldEdition(makeAddr("ops"), makeAddr("artist"), makeAddr("infra"), address(burner));
        twin = new WhatWorldEdition(makeAddr("ops2"), makeAddr("artist2"), makeAddr("infra2"), address(burner));
        broker = makeAddr("original broker");
    }

    // ------------------------------------------------------------------------------------- ABI

    /// @dev Every read in docs/VIEWER.md: literal selector, and return data decoded as documented.
    function test_DocumentedAbiSelectorsAndReturnTypes() public {
        assertEq(edition.name.selector, bytes4(0x06fdde03));
        assertEq(edition.symbol.selector, bytes4(0x95d89b41));
        assertEq(edition.MAX_SUPPLY.selector, bytes4(0x32cb6b0c));
        assertEq(edition.PRICE.selector, bytes4(0x8d859f3e));
        assertEq(edition.totalSupply.selector, bytes4(0x18160ddd));
        assertEq(edition.svg.selector, bytes4(0x44b285db));
        assertEq(edition.tokenURI.selector, bytes4(0xc87b56dd));
        assertEq(edition.ownerOf.selector, bytes4(0x6352211e));
        assertEq(edition.originalBroker.selector, bytes4(0x50971a5b));
        assertEq(edition.listings.selector, bytes4(0xde74e57b));
        assertEq(edition.supportsInterface.selector, bytes4(0x01ffc9a7));

        _mint(address(this), broker);
        assertEq(abi.decode(_read("name()"), (string)), unicode"What World — The Perfect Sphere of the Trinity");
        assertEq(abi.decode(_read("symbol()"), (string)), "WWD2");
        assertEq(abi.decode(_read("MAX_SUPPLY()"), (uint256)), 360);
        assertEq(abi.decode(_read("PRICE()"), (uint256)), PRICE);
        assertEq(abi.decode(_read("totalSupply()"), (uint256)), 1);
        assertEq(abi.decode(_read("ownerOf(uint256)", 1), (address)), address(this));
        assertEq(abi.decode(_read("originalBroker(uint256)", 1), (address)), broker);
        (address seller, uint256 price) = abi.decode(_read("listings(uint256)", 1), (address, uint256));
        assertEq(seller, address(0));
        assertEq(price, 0);
        assertGt(bytes(abi.decode(_read("svg(uint256)", 1), (string))).length, 40_000);
        assertGt(bytes(abi.decode(_read("tokenURI(uint256)", 1), (string))).length, 40_000);
        assertTrue(edition.supportsInterface(0x80ac58cd));
        assertTrue(edition.supportsInterface(0x5b5e139f));
    }

    // ------------------------------------------------------------------------ empty and invalid

    function test_EmptyCollectionHasUnmintedPreviewsOnly() public {
        assertEq(edition.totalSupply(), 0);
        string memory preview = edition.svg(1);
        MarkupCheck.check(bytes(preview));
        assertEq(keccak256(bytes(preview)), keccak256(bytes(twin.svg(1))));
        _revertsNonexistent(1);
        _revertsNonexistent(360);
        assertEq(edition.originalBroker(1), address(0), "zero is not evidence of a brokerless mint");
        (address seller, uint256 price) = edition.listings(1);
        assertEq(seller, address(0));
        assertEq(price, 0);
    }

    function test_PreviewStaysUnmintedBesideAMintedPiece() public {
        _mint(address(this), address(0));
        assertEq(edition.totalSupply(), 1);
        assertGt(bytes(edition.svg(2)).length, 40_000);
        _revertsNonexistent(2);
    }

    function test_InvalidIds() public {
        uint256[4] memory bad = [uint256(0), 361, 1 << 128, type(uint256).max];
        for (uint256 i; i < bad.length; ++i) {
            _revertsInvalidPlate(bad[i]);
            _revertsNonexistent(bad[i]);
        }
    }

    function testFuzz_InvalidIdAboveSupply(uint256 id) public {
        id = bound(id, 361, type(uint256).max);
        _revertsInvalidPlate(id);
        _revertsNonexistent(id);
    }

    // --------------------------------------------------------------------------------- 1..360

    function test_Sweep_001_060() public {
        _sweep(1, 60);
    }

    function test_Sweep_061_120() public {
        _sweep(61, 120);
    }

    function test_Sweep_121_180() public {
        _sweep(121, 180);
    }

    function test_Sweep_181_240() public {
        _sweep(181, 240);
    }

    function test_Sweep_241_300() public {
        _sweep(241, 300);
    }

    function test_Sweep_301_360() public {
        _sweep(301, 360);
    }

    /// @dev Distinct whole documents and distinct globe drawings (so not only the labels differ),
    ///      and one pinned manifest over all 360 digests.
    function test_All360_DigestsDistinctAndPinned() public {
        vm.pauseGasMetering();
        bytes32[] memory docs = new bytes32[](360);
        bytes32[] memory globes = new bytes32[](360);
        for (uint256 i; i < 360; ++i) {
            (docs[i], globes[i]) = this.digests(i + 1);
            for (uint256 k; k < i; ++k) {
                assertTrue(docs[k] != docs[i], "svg repeats");
                assertTrue(globes[k] != globes[i], "globe repeats");
            }
        }
        bytes32 manifest = keccak256(abi.encodePacked(docs));
        vm.resumeGasMetering();
        emit log_named_bytes32("manifest", manifest);
        assertEq(manifest, MANIFEST);
    }

    function test_DegreeAndLuneTransitions() public view {
        _labels(1, 0, "Turtle");
        _labels(60, 59, "Turtle");
        _labels(61, 60, "Hat");
        _labels(180, 179, "Hat");
        _labels(181, 180, "Spook");
        _labels(300, 299, "Spook");
        _labels(301, 300, "Turtle");
        _labels(360, 359, "Turtle");
    }

    function test_MarkupCheckRejectsActiveOrExternalContent() public {
        string[10] memory bad = [
            "<svg><script></script></svg>",
            "<svg><foreignObject/></svg>",
            '<svg><image x="1"/></svg>',
            '<svg onload="x"></svg>',
            '<svg><path href="#a"/></svg>',
            '<svg><path fill="url(https://e.invalid/a)"/></svg>',
            '<svg id="http://e.invalid"></svg>',
            "<svg>&x;</svg>",
            "<!DOCTYPE svg><svg></svg>",
            "<svg><g></svg>"
        ];
        for (uint256 i; i < bad.length; ++i) {
            vm.expectRevert();
            this.checkMarkup(bytes(bad[i]));
        }
    }

    // ------------------------------------------------------------------------------- metadata

    /// @dev Fills the edition, then verifies both ends and both sides of every lune boundary.
    function test_MetadataForRepresentativeIdsAtFullSupply() public {
        for (uint256 id = 1; id <= 360; ++id) {
            _mint(address(this), id % 2 == 0 ? address(0) : broker);
        }
        assertEq(edition.totalSupply(), 360);
        uint16[8] memory ids = [1, 60, 61, 180, 181, 300, 301, 360];
        vm.pauseGasMetering();
        for (uint256 i; i < ids.length; ++i) {
            uint256 id = ids[i];
            this.verifyMetadata(id, id % 2 == 0 ? address(0) : broker);
        }
        vm.resumeGasMetering();
    }

    function test_OwnershipListingAndBrokerThroughTransferAndResale() public {
        uint256 id = _mint(address(this), broker);
        vm.pauseGasMetering();
        bytes32 uri = keccak256(bytes(edition.tokenURI(id)));
        vm.resumeGasMetering();
        _state(id, address(this), address(0), 0, uri);

        address holder = makeAddr("holder");
        edition.transferFrom(address(this), holder, id);
        _state(id, holder, address(0), 0, uri);

        vm.prank(holder);
        edition.list(id, 1 ether);
        _state(id, address(edition), holder, 1 ether, uri);

        vm.prank(holder);
        edition.delist(id);
        _state(id, holder, address(0), 0, uri);

        vm.prank(holder);
        edition.list(id, 1 ether);
        address buyer = makeAddr("buyer");
        address resaleBroker = makeAddr("resale broker");
        vm.deal(buyer, 1 ether);
        vm.prank(buyer);
        edition.buy{value: 1 ether}(id, resaleBroker);
        _state(id, buyer, address(0), 0, uri);
        assertEq(edition.balances(resaleBroker), 0.025 ether);
        assertEq(broker.balance, 0.024 ether + 0.055 ether);
    }

    // ------------------------------------------------------------------------ samples and cost

    function test_SampleHashes() public {
        _sample(
            1,
            0x1405d444736442ee21c2ef35e7cb7efa1ceb9fdddb7087b7c0444a77d225a0e8,
            0x1ab4a65a582bbe610ca1b15e3a696ef626cfdafbb4e929caa68c3797e2537d7c,
            46675
        );
        _sample(
            61,
            0xd3f17e75d02a37de9f05cf1c45e6019e4d44c0bb6dd34168ead2b970a1202c1e,
            0x13d6d1da5a28f8f204fdbd3b5bb010b3eba73607091902c63d66812ba4b23613,
            46443
        );
        _sample(
            181,
            0xc281102f93532f47c322ae99879132731d2c6f8cfc6d5a48b27d0760de79ce32,
            0x125c67a9dba817850e34b06640ffb1c8fdf55ad81b903c9df0b3490221776005,
            46457
        );
        _sample(
            360,
            0x8105fa01be9b5ab329e1cc637deef4a4ff7dcc93b2f393c89114d3cbfe1ecd95,
            0xb79433bd70df8865944b975134450407e94470105a4292fdc6bea8020c9bc9c1,
            46845
        );
        _mint(address(this), address(0));
        bytes memory uri = bytes(edition.tokenURI(1));
        emit log_named_uint("tokenURI(1) brokerless length", uri.length);
        emit log_named_bytes32("tokenURI(1) brokerless sha256", sha256(uri));
        assertEq(sha256(uri), 0x75725abd255ddca77f106c47893d513082de2399a0eb33b572ef02f52ceaf075);
    }

    function test_ReadGasAndPayloadSizes() public {
        _mint(address(this), broker);
        uint256 g = gasleft();
        bytes memory raw = _read("svg(uint256)", 1);
        uint256 svgGas = g - gasleft();
        emit log_named_uint("svg(1) gas", svgGas);
        emit log_named_uint("svg(1) ABI return bytes", raw.length);
        g = gasleft();
        raw = _read("tokenURI(uint256)", 1);
        uint256 uriGas = g - gasleft();
        emit log_named_uint("tokenURI(1) gas", uriGas);
        emit log_named_uint("tokenURI(1) ABI return bytes", raw.length);
        emit log_named_uint("tokenURI(1) characters", bytes(abi.decode(raw, (string))).length);
        assertLt(svgGas, 15_000_000);
        assertLt(uriGas, 30_000_000);
    }

    // -------------------------------------------------------------------------------- helpers

    function checkMarkup(bytes memory doc) external pure {
        MarkupCheck.check(doc);
    }

    function digests(uint256 id) external view returns (bytes32 doc, bytes32 globe) {
        bytes memory s = bytes(edition.svg(id));
        uint256 from = MarkupCheck.find(s, '<g id="globe"', 0);
        uint256 to = MarkupCheck.find(s, "</g>", from);
        return (sha256(s), keccak256(MarkupCheck.cut(s, from, to)));
    }

    function inspect(uint256 id) external view returns (uint256 size) {
        bytes memory s = bytes(edition.svg(id));
        require(keccak256(s) == keccak256(bytes(twin.svg(id))), "not repeatable");
        MarkupCheck.check(s);
        uint256 d = id - 1;
        uint256 lune = ((d + 60) % 360) / 120;
        _assertLabels(s, id, d, lune == 0 ? "Turtle" : lune == 1 ? "Hat" : "Spook");
        return s.length;
    }

    function _sweep(uint256 first, uint256 last) private {
        vm.pauseGasMetering();
        uint256 min = type(uint256).max;
        uint256 max;
        for (uint256 id = first; id <= last; ++id) {
            uint256 size = this.inspect(id);
            if (size < min) min = size;
            if (size > max) max = size;
        }
        vm.resumeGasMetering();
        emit log_named_uint("smallest svg", min);
        emit log_named_uint("largest svg", max);
        assertGe(min, 46_000);
        assertLt(max, 48_000);
    }

    function _labels(uint256 id, uint256 degree, string memory lune) private view {
        _assertLabels(bytes(edition.svg(id)), id, degree, lune);
    }

    function _assertLabels(bytes memory s, uint256 id, uint256 degree, string memory lune) private pure {
        string memory title = string.concat(
            "<title>What World ", _pad3(id), unicode"/360 · ", _pad3(degree), unicode"° · ", lune, "</title>"
        );
        require(MarkupCheck.find(s, bytes(title), 0) != type(uint256).max, "title: id, degree or lune");
        string memory hand = string.concat('<g id="hand" transform="rotate(', degree.toString(), ' 500 548)"');
        require(MarkupCheck.find(s, bytes(hand), 0) != type(uint256).max, "hand degree");
    }

    /// @dev The documented decoding: strip prefix, base64, UTF-8 JSON, then the same for `image`.
    function verifyMetadata(uint256 id, address original) external view {
        string memory json = string(_fromDataUri(edition.tokenURI(id), JSON_PREFIX));
        string[] memory keys = vm.parseJsonKeys(json, "$");
        assertEq(keys.length, 4);
        assertEq(
            vm.parseJsonString(json, ".name"),
            string.concat(unicode"What World — The Perfect Sphere of the Trinity #", id.toString())
        );
        assertEq(
            vm.parseJsonString(json, ".description"),
            string.concat(
                "Proof House Drop 002 Custom Submission #0. Meridian plate ",
                id.toString(),
                " of 360, rendered fully on-chain."
            )
        );
        assertEq(vm.parseJsonString(json, ".attributes[0].trait_type"), "Meridian");
        assertEq(vm.parseJsonUint(json, ".attributes[0].value"), id, "Meridian trait is the id, not the degree");
        assertEq(vm.parseJsonString(json, ".attributes[1].trait_type"), "Original Broker");
        assertEq(vm.parseJsonString(json, ".attributes[1].value"), original.toHexString());
        assertEq(edition.originalBroker(id), original);
        bytes memory image = _fromDataUri(vm.parseJsonString(json, ".image"), SVG_PREFIX);
        assertEq(keccak256(image), keccak256(bytes(edition.svg(id))), "embedded svg");
        MarkupCheck.check(image);
    }

    function _state(uint256 id, address owner, address seller, uint256 price, bytes32 uri) private {
        assertEq(edition.ownerOf(id), owner);
        (address s, uint256 p) = edition.listings(id);
        assertEq(s, seller);
        assertEq(p, price);
        assertEq(edition.originalBroker(id), broker);
        vm.pauseGasMetering();
        assertEq(keccak256(bytes(edition.tokenURI(id))), uri, "metadata independent of owner and listing");
        this.verifyMetadata(id, broker);
        vm.resumeGasMetering();
    }

    function _sample(uint256 id, bytes32 sha, bytes32 kec, uint256 length) private {
        bytes memory s = bytes(edition.svg(id));
        emit log_named_uint("sample id", id);
        emit log_named_uint("  length", s.length);
        emit log_named_bytes32("  sha256", sha256(s));
        emit log_named_bytes32("  keccak256", keccak256(s));
        assertEq(s.length, length);
        assertEq(sha256(s), sha);
        assertEq(keccak256(s), kec);
    }

    function _mint(address to, address original) private returns (uint256) {
        vm.deal(to, PRICE);
        vm.prank(to);
        return edition.mint{value: PRICE}(original);
    }

    function _read(string memory signature) private view returns (bytes memory) {
        return _call(abi.encodeWithSignature(signature));
    }

    function _read(string memory signature, uint256 id) private view returns (bytes memory) {
        return _call(abi.encodeWithSignature(signature, id));
    }

    function _call(bytes memory data) private view returns (bytes memory) {
        (bool ok, bytes memory ret) = address(edition).staticcall(data);
        require(ok, "read reverted");
        return ret;
    }

    function _revertsInvalidPlate(uint256 id) private view {
        _reverts(abi.encodeWithSelector(edition.svg.selector, id), bytes4(0x55fd815f), id);
    }

    function _revertsNonexistent(uint256 id) private view {
        _reverts(abi.encodeWithSelector(edition.tokenURI.selector, id), bytes4(0x2f4163e7), id);
        _reverts(abi.encodeWithSelector(edition.ownerOf.selector, id), bytes4(0x2f4163e7), id);
    }

    function _reverts(bytes memory data, bytes4 error_, uint256 id) private view {
        (bool ok, bytes memory ret) = address(edition).staticcall(data);
        assertFalse(ok);
        assertEq(ret, abi.encodeWithSelector(error_, id));
    }

    function _fromDataUri(string memory uri, string memory prefix) private pure returns (bytes memory out) {
        bytes memory u = bytes(uri);
        bytes memory p = bytes(prefix);
        require(u.length > p.length && keccak256(MarkupCheck.cut(u, 0, p.length)) == keccak256(p), "prefix");
        uint256 n = u.length - p.length;
        require(n % 4 == 0, "base64 length");
        uint256 pad = u[u.length - 1] == "=" ? (u[u.length - 2] == "=" ? 2 : 1) : 0;
        out = new bytes(n / 4 * 3 - pad);
        uint256 bits;
        uint256 count;
        uint256 w;
        for (uint256 i = p.length; i < u.length - pad; ++i) {
            uint8 c = uint8(u[i]);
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
                out[w++] = bytes1(uint8(bits >> count));
            }
        }
        require(w == out.length, "base64 decode");
    }

    function _pad3(uint256 v) private pure returns (string memory) {
        return string.concat(v < 100 ? "0" : "", v < 10 ? "0" : "", v.toString());
    }
}
