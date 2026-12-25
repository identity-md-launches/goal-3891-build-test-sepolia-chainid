// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @notice Strict allow-list reader for the plate SVG: known elements and attributes only, balanced
///         tags, no entities, comments, declarations, or references other than url(#id).
library MarkupCheck {
    bytes private constant ELEMENTS =
        " svg title desc defs radialGradient linearGradient stop clipPath path circle g text tspan ";
    bytes private constant ATTRIBUTES = " xmlns viewBox width height role aria-label id cx cy r offset stop-color stop-opacity x1 y1 x2 y2 d fill"
        " clip-path stroke stroke-opacity stroke-width stroke-linejoin stroke-dasharray stroke-dashoffset"
        " fill-opacity opacity transform font-family font-weight text-anchor font-size letter-spacing x y ";
    string private constant NAMESPACE = "http://www.w3.org/2000/svg";

    function check(bytes memory s) internal pure {
        bytes32[] memory stack = new bytes32[](16);
        uint256 depth;
        uint256 roots;
        uint256 i;
        require(s.length > 0 && s[0] == "<", "starts with an element");
        while (i < s.length) {
            if (s[i] != "<") {
                require(s[i] != "&" && s[i] != ">", "text");
                require(depth > 0, "text outside root");
                ++i;
                continue;
            }
            bool closing = s[++i] == "/";
            if (closing) ++i;
            uint256 start = i;
            while (s[i] != " " && s[i] != ">" && s[i] != "/") ++i;
            bytes memory name = cut(s, start, i);
            require(_listed(ELEMENTS, name), string.concat("element ", string(name)));
            if (closing) {
                require(s[i] == ">" && depth > 0 && stack[--depth] == keccak256(name), "unbalanced");
                ++i;
                continue;
            }
            if (depth == 0) require(++roots == 1 && keccak256(name) == keccak256("svg"), "one svg root");
            while (s[i] == " ") {
                i = _attribute(s, i + 1);
            }
            if (s[i] == "/") {
                require(s[++i] == ">", "tag end");
            } else {
                require(s[i] == ">", "tag end");
                stack[depth++] = keccak256(name);
            }
            ++i;
        }
        require(depth == 0 && roots == 1, "unclosed");
    }

    function _attribute(bytes memory s, uint256 i) private pure returns (uint256) {
        uint256 start = i;
        while (s[i] != "=") ++i;
        bytes memory name = cut(s, start, i);
        require(_listed(ATTRIBUTES, name), string.concat("attribute ", string(name)));
        require(s[++i] == '"', "quoted value");
        start = ++i;
        while (s[i] != '"') {
            require(s[i] != "<" && s[i] != "&" && s[i] != "\\", "value");
            ++i;
        }
        bytes memory value = cut(s, start, i);
        if (keccak256(name) == keccak256("xmlns")) {
            require(keccak256(value) == keccak256(bytes(NAMESPACE)), "namespace");
        } else {
            // ':' rules out every URL scheme; a url() may only point inside the document.
            require(find(value, ":", 0) == type(uint256).max, "scheme");
            if (find(value, "//", 0) != type(uint256).max) revert("external");
            if (find(value, "url", 0) != type(uint256).max) {
                require(find(value, "url(#", 0) == 0 && find(value, ")", 0) == value.length - 1, "url");
            }
        }
        return i + 1;
    }

    function _listed(bytes memory list, bytes memory word) private pure returns (bool) {
        if (word.length == 0 || find(word, " ", 0) != type(uint256).max) return false;
        return find(list, bytes.concat(" ", word, " "), 0) != type(uint256).max;
    }

    function cut(bytes memory s, uint256 from, uint256 to) internal pure returns (bytes memory out) {
        require(from <= to && to <= s.length, "range");
        out = new bytes(to - from);
        assembly ("memory-safe") {
            mcopy(add(out, 32), add(add(s, 32), from), sub(to, from))
        }
    }

    /// @dev First index of `needle` at or after `from`, or type(uint256).max.
    function find(bytes memory s, bytes memory needle, uint256 from) internal pure returns (uint256) {
        uint256 n = needle.length;
        if (n == 0 || n > s.length) return type(uint256).max;
        bytes32 want = keccak256(needle);
        bytes1 first = needle[0];
        for (uint256 i = from; i <= s.length - n; ++i) {
            if (s[i] != first) continue;
            bytes32 got;
            assembly ("memory-safe") {
                got := keccak256(add(add(s, 32), i), n)
            }
            if (got == want) return i;
        }
        return type(uint256).max;
    }
}
