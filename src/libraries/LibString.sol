// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @title LibString
/// @notice Decimal and hex formatting. Internal functions only.
library LibString {
    bytes16 private constant HEX = "0123456789abcdef";

    function toString(uint256 value) internal pure returns (string memory) {
        if (value == 0) return "0";
        uint256 temp = value;
        uint256 digits = 0;
        while (temp != 0) {
            digits++;
            temp /= 10;
        }
        bytes memory buffer = new bytes(digits);
        while (value != 0) {
            digits -= 1;
            // forge-lint: disable-next-line(unsafe-typecast)
            buffer[digits] = bytes1(uint8(48 + (value % 10))); // always 48..57
            value /= 10;
        }
        return string(buffer);
    }

    /// @notice Lower-case, 0x-prefixed, 40-nibble hex form of `account`.
    function toHexString(address account) internal pure returns (string memory) {
        uint256 value = uint256(uint160(account));
        bytes memory buffer = new bytes(42);
        buffer[0] = "0";
        buffer[1] = "x";
        for (uint256 i = 41; i > 1; --i) {
            buffer[i] = HEX[value & 0xf];
            value >>= 4;
        }
        return string(buffer);
    }
}
