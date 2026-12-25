// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPlateRenderer} from "../interfaces/IPlateRenderer.sol";
import {PenroseField} from "../art/PenroseField.sol";
import {PlateTemplate} from "./PlateTemplate.sol";

/// @title PlateRenderer
/// @notice Draws the 360 What World meridian plates. The shared SVG template and the packed Penrose
///         field are written once, in the constructor, as the code of a data contract (SSTORE2).
/// @dev Meant to be inherited by the NFT: no storage, no constructor argument, no setter.
///      Data contract code: STOP | PlateTemplate.text() | PenroseField.packed().
///      Globe: orthographic view, radius 236 at (500, 548), north pole tilted 22 degrees towards the
///      viewer, the plate's meridian facing. Angles are whole degrees, sines are scaled by 2^15 and
///      coordinates are rounded to tenths of a pixel, so every node returns the same bytes.
///      Arithmetic is unchecked where every operand comes from a plate id in 1..360 or the fixed
///      artwork: products stay below 2^70 and memory offsets below 2^20.
contract PlateRenderer is IPlateRenderer {
    /// @notice The data contract holding the artwork; its first byte is STOP.
    address public immutable artPointer;

    error InvalidPlate(uint256 pieceId);
    error ArtworkNotStored();

    /// @dev Output buffer. The largest plate is under 48,000 bytes.
    uint256 private constant MAX_SVG = 65_536;
    /// @dev sin(0..90 degrees) * 2^15, two bytes each.
    bytes private constant SINES =
        hex"0000023c047806b308ee0b280d610f9911d01406163a186c1a9d1ccb1ef721212348256c278e29ac2bc72ddf2ff3320334103618381d3a1c3c183e0e400041ed43d445b74794496b4b3d4d084ece508e524753fa55a6574c58eb5a825c135d9d5f1f609a620e637a64de663a678e68da6a1e6b5a6c8d6db86eda6ff47104720d730c740274ef75d376ae77807848790779bc7a687b0b7ba37c337cb87d347da67e0e7e6d7ec17f0c7f4c7f837fb07fd37fec7ffb8000";
    int256 private constant ONE = 32_768;
    int256 private constant SIN_TILT = 12_275; // sin 22
    int256 private constant COS_TILT = 30_382; // cos 22

    constructor() {
        bytes memory art = bytes.concat(hex"00", PlateTemplate.text(), PenroseField.packed());
        // PUSH2 size, DUP1, PUSH1 10, RETURNDATASIZE, CODECOPY, RETURNDATASIZE, RETURN, then the data.
        // forge-lint: disable-next-line(unsafe-typecast)
        bytes memory init = abi.encodePacked(hex"61", uint16(art.length), hex"80600a3d393df3", art);
        address pointer;
        assembly ("memory-safe") {
            pointer := create(0, add(init, 32), mload(init))
        }
        if (pointer == address(0) || pointer.codehash != keccak256(art)) revert ArtworkNotStored();
        artPointer = pointer;
    }

    /// @inheritdoc IPlateRenderer
    function svg(uint256 pieceId) external view returns (string memory) {
        if (pieceId == 0 || pieceId > 360) revert InvalidPlate(pieceId);

        bytes memory art = _readArt();
        uint256 field;
        uint256 at;
        bytes memory out = new bytes(MAX_SVG);
        uint256 w;
        assembly ("memory-safe") {
            at := add(art, 32)
            field := add(at, mload(art))
            w := add(out, 32)
        }
        field -= PenroseField.PAYLOAD_BYTES;

        // Copy the template up to each `~X`, then write the value it names.
        while (true) {
            uint256 mark;
            (at, w, mark) = _copyToMark(at, field, w);
            if (mark == 0) break;
            w = _value(w, mark, pieceId - 1, field);
        }

        assembly ("memory-safe") {
            w := sub(w, add(out, 32))
            mstore(out, w)
        }
        // Every plate is far below the bound; test/render checks all 360.
        assert(w <= MAX_SVG);
        return string(out);
    }

    // ----------------------------------------------------------------------------------------
    // Template
    // ----------------------------------------------------------------------------------------

    /// @dev The data contract's code without its STOP byte.
    function _readArt() private view returns (bytes memory art) {
        address pointer = artPointer;
        art = new bytes(pointer.code.length - 1);
        assembly ("memory-safe") {
            extcodecopy(pointer, add(art, 32), 1, mload(art))
        }
    }

    /// @dev Copies [at, end) to `w` until a `~`. Returns the character after it, or 0 at the end.
    function _copyToMark(uint256 at, uint256 end, uint256 w) private pure returns (uint256, uint256, uint256 mark) {
        assembly ("memory-safe") {
            for {} lt(at, end) {} {
                let c := byte(0, mload(at))
                at := add(at, 1)
                if eq(c, 0x7e) {
                    mark := byte(0, mload(at))
                    at := add(at, 1)
                    break
                }
                mstore8(w, c)
                w := add(w, 1)
            }
        }
        return (at, w, mark);
    }

    function _value(uint256 w, uint256 mark, uint256 d, uint256 field) private pure returns (uint256) {
        uint256 lune = ((d + 60) % 360) / 120;
        if (mark == uint8(bytes1("P"))) return _padded(w, d + 1, 3);
        if (mark == uint8(bytes1("D"))) return _padded(w, d, 3);
        if (mark == uint8(bytes1("R"))) return _number(w, d);
        if (mark == uint8(bytes1("S"))) return _number(w, 240 * d);
        if (mark == uint8(bytes1("T"))) return _clock(w, 4 * d);
        if (mark == uint8(bytes1("I"))) return _number(w, lune);
        if (mark == uint8(bytes1("N"))) return _put(w, _pick(lune, "Turtle", "Hat", "Spook"));
        if (mark == uint8(bytes1("U"))) return _put(w, _pick(lune, "TURTLE", "HAT", "SPOOK"));
        if (mark == uint8(bytes1("A"))) {
            return _put(w, _pick(lune, unicode"[−60°, +60°)", unicode"[60°, 180°)", unicode"[180°, 300°)"));
        }
        if (mark == uint8(bytes1("C"))) return _put(w, _accent(lune));
        if (mark == uint8(bytes1("K"))) return _put(w, _pick(lune, "#047857", "#4B5BD6", "#BE185D"));
        if (mark == uint8(bytes1("F"))) return _field(w, field);
        if (mark == uint8(bytes1("L"))) return _lunes(w, d, lune);
        if (mark == uint8(bytes1("G"))) return _graticule(w, d);
        return _boundaries(w, d); // B
    }

    function _accent(uint256 lune) private pure returns (string memory) {
        return _pick(lune, "#10B981", "#4B5BD6", "#D9468F");
    }

    function _pick(uint256 lune, string memory a, string memory b, string memory c)
        private
        pure
        returns (string memory)
    {
        return lune == 0 ? a : lune == 1 ? b : c;
    }

    // ----------------------------------------------------------------------------------------
    // Globe
    // ----------------------------------------------------------------------------------------

    /// @dev Three washes bounded by two meridians and the limb. The plate's own lune is stronger.
    function _lunes(uint256 w, uint256 d, uint256 active) private pure returns (uint256) {
        bytes memory sines = SINES;
        for (uint256 i; i < 3; ++i) {
            uint256 west = 120 * i + 660 - d; // longitude 120i - 60, relative to d, kept positive
            w = _put(w, '<path fill="');
            w = _put(w, _accent(i));
            w = _put(w, i == active ? '" fill-opacity=".5" d="M' : '" fill-opacity=".36" d="M');
            w = _meridian(w, sines, west, true);
            w = _char(w, "L");
            w = _meridian(w, sines, west + 120, false);
            w = _put(w, "A236,236 0 0 1");
            w = _limb(w, sines, west);
            w = _put(w, 'z"/>');
        }
        return w;
    }

    /// @dev Meridians every 15 degrees of longitude, without the three lune boundaries.
    function _graticule(uint256 w, uint256 d) private pure returns (uint256) {
        bytes memory sines = SINES;
        for (uint256 lon; lon < 360; lon += 15) {
            if (lon % 120 == 60) continue;
            w = _char(w, "M");
            w = _meridian(w, sines, lon + 360 - d, false);
        }
        return w;
    }

    function _boundaries(uint256 w, uint256 d) private pure returns (uint256) {
        bytes memory sines = SINES;
        for (uint256 lon = 60; lon < 360; lon += 120) {
            w = _char(w, "M");
            w = _meridian(w, sines, lon + 360 - d, false);
        }
        return w;
    }

    /// @dev Points of the visible part of a meridian, every 5 degrees: pole to limb, or limb to
    ///      pole when `up`. `lon` is relative to the facing meridian.
    function _meridian(uint256 w, bytes memory sines, uint256 lon, bool up) private pure returns (uint256) {
        unchecked {
            int256 sinLon = _sin(sines, lon);
            int256 cosLon = _sin(sines, lon + 90);
            if (up) w = _limb(w, sines, lon);
            for (uint256 i; i < 36; ++i) {
                uint256 lat = up ? 275 + 5 * i : 450 - 5 * i; // -85..90 or 90..-85
                int256 sinLat = _sin(sines, lat);
                int256 cosLat = _sin(sines, lat + 90);
                // Distance towards the viewer: hidden points are left out.
                if (sinLat * SIN_TILT * ONE + cosLat * cosLon * COS_TILT <= 0) continue;
                w = _point(
                    w,
                    2360 * cosLat * sinLon * ONE,
                    2360 * (cosLat * cosLon * SIN_TILT - sinLat * COS_TILT * ONE),
                    ONE * ONE * ONE
                );
            }
            return up ? w : _limb(w, sines, lon);
        }
    }

    /// @dev Where the meridian meets the edge of the visible disc.
    function _limb(uint256 w, bytes memory sines, uint256 lon) private pure returns (uint256) {
        unchecked {
            int256 x = _sin(sines, lon) * SIN_TILT;
            int256 y = _sin(sines, lon + 90) * ONE;
            return _point(w, 2360 * x, 2360 * y, _sqrt(x * x + y * y));
        }
    }

    /// @dev Writes " X,Y" for the globe centre plus (x, y) / unit, both in tenths of a pixel.
    function _point(uint256 w, int256 x, int256 y, int256 unit) private pure returns (uint256) {
        unchecked {
            w = _tenths(_char(w, " "), 5000 * unit + x, unit);
            return _tenths(_char(w, ","), 5480 * unit + y, unit);
        }
    }

    function _tenths(uint256 w, int256 v, int256 unit) private pure returns (uint256) {
        unchecked {
            // The globe spans 264..784, so v is positive.
            // forge-lint: disable-next-line(unsafe-typecast)
            uint256 t = uint256((v + unit / 2) / unit);
            w = _number(w, t / 10);
            return t % 10 == 0 ? w : _number(_char(w, "."), t % 10);
        }
    }

    function _sin(bytes memory sines, uint256 degree) private pure returns (int256) {
        unchecked {
            degree %= 360;
            uint256 i = degree % 180;
            if (i > 90) i = 180 - i;
            int256 v;
            assembly ("memory-safe") {
                v := shr(240, mload(add(add(sines, 32), shl(1, i))))
            }
            return degree < 180 ? v : -v;
        }
    }

    function _sqrt(int256 v) private pure returns (int256 r) {
        unchecked {
            r = 1 << 31; // above the root of every value _limb passes; Newton descends to the floor
            while (true) {
                int256 next = (r + v / r) / 2;
                if (next >= r) return r;
                r = next;
            }
        }
    }

    // ----------------------------------------------------------------------------------------
    // Penrose field (PF/1, see PenroseField)
    // ----------------------------------------------------------------------------------------

    /// @dev Same shapes, fills and opacities as PenroseField.svg, with one path per run of equal
    ///      fills and relative edges: about a third of the bytes and less than half the gas.
    function _field(uint256 w, uint256 p) private pure returns (uint256) {
        unchecked {
            uint256 palette = p + 4;
            p = palette + 4 * _read(p + 3, 1);
            uint256 records = _read(p, 2);
            p += 2;
            uint256 last = type(uint256).max;
            for (uint256 r; r < records; ++r) {
                uint256 tag = _read(p, 1);
                uint256 color = tag & 0x7f;
                if (color != last) {
                    if (r != 0) w = _put(w, '"/>');
                    w = _put(w, '<path fill="#');
                    w = _hex(w, _read(palette + 4 * color, 3));
                    w = _put(w, '" fill-opacity=".');
                    w = _padded(w, _read(palette + 4 * color + 3, 1), 2);
                    w = _put(w, '" d="');
                    last = color;
                }
                w = _signed(_char(w, "M"), _signedRead(p + 1, 2), false);
                w = _signed(w, _signedRead(p + 3, 2), true);
                w = _char(w, "l");
                p += 5;
                uint256 values = tag & 0x80 == 0 ? 6 : 4; // three edges, or two for a clipped triangle
                for (uint256 k; k < values; ++k) {
                    w = _signed(w, _signedRead(p + k, 1), k != 0);
                }
                p += values;
                w = _char(w, "z");
            }
            return _put(w, '"/>');
        }
    }

    function _read(uint256 p, uint256 size) private pure returns (uint256 v) {
        assembly ("memory-safe") {
            v := shr(sub(256, shl(3, size)), mload(p))
        }
    }

    function _signedRead(uint256 p, uint256 size) private pure returns (int256 v) {
        assembly ("memory-safe") {
            v := sar(sub(256, shl(3, size)), mload(p))
        }
    }

    // ----------------------------------------------------------------------------------------
    // Text. `w` is the memory address of the next output byte.
    // ----------------------------------------------------------------------------------------

    /// @dev Appends a string of at most 32 bytes.
    function _put(uint256 w, string memory s) private pure returns (uint256 next) {
        assembly ("memory-safe") {
            mstore(w, mload(add(s, 32)))
            next := add(w, mload(s))
        }
    }

    /// @dev Appends one character without allocating a string for it.
    function _char(uint256 w, bytes1 c) private pure returns (uint256 next) {
        assembly ("memory-safe") {
            mstore(w, c)
            next := add(w, 1)
        }
    }

    function _signed(uint256 w, int256 v, bool separate) private pure returns (uint256) {
        unchecked {
            if (v < 0) {
                w = _char(w, "-");
                v = -v;
            } else if (separate) {
                w = _char(w, " ");
            }
            // forge-lint: disable-next-line(unsafe-typecast)
            return _number(w, uint256(v)); // v >= 0 here
        }
    }

    function _number(uint256 w, uint256 v) private pure returns (uint256) {
        unchecked {
            uint256 digits = 1;
            for (uint256 q = v / 10; q != 0; q /= 10) {
                ++digits;
            }
            return _padded(w, v, digits);
        }
    }

    /// @dev Exactly `digits` decimal digits of `v`.
    function _padded(uint256 w, uint256 v, uint256 digits) private pure returns (uint256 next) {
        assembly ("memory-safe") {
            next := add(w, digits)
            for { let at := next } gt(at, w) {} {
                at := sub(at, 1)
                mstore8(at, add(48, mod(v, 10)))
                v := div(v, 10)
            }
        }
    }

    /// @dev Solar offset of `minutes_` as "0h 00m 00s"; whole degrees are always whole minutes.
    function _clock(uint256 w, uint256 minutes_) private pure returns (uint256) {
        w = _put(_number(w, minutes_ / 60), "h ");
        return _put(_padded(w, minutes_ % 60, 2), "m 00s");
    }

    /// @dev Six upper-case hex digits.
    function _hex(uint256 w, uint256 rgb) private pure returns (uint256 next) {
        assembly ("memory-safe") {
            next := add(w, 6)
            for { let at := next } gt(at, w) {} {
                at := sub(at, 1)
                let n := and(rgb, 15)
                mstore8(at, add(add(48, n), mul(7, gt(n, 9))))
                rgb := shr(4, rgb)
            }
        }
    }
}
