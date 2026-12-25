// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPlateRenderer} from "../../src/interfaces/IPlateRenderer.sol";
import {IERC721Receiver} from "../../src/interfaces/IERC721Receiver.sol";

/// @notice Stand-in for the later-wave SSTORE2 renderer: a tiny deterministic SVG per id.
contract MockRenderer is IPlateRenderer {
    function svg(uint256 pieceId) external pure returns (string memory) {
        return string.concat(
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 360 360"><circle cx="180" cy="180" r="',
            _u(pieceId % 180),
            '"/></svg>'
        );
    }

    function _u(uint256 v) private pure returns (string memory s) {
        if (v == 0) return "0";
        while (v != 0) {
            s = string.concat(string(abi.encodePacked(bytes1(uint8(48 + v % 10)))), s);
            v /= 10;
        }
    }
}

/// @notice Refuses every ETH transfer.
contract RejectingReceiver {
    receive() external payable {
        revert("no");
    }

    function withdrawFrom(address target) external {
        (bool ok, bytes memory ret) = target.call(abi.encodeWithSignature("withdraw()"));
        if (!ok) {
            assembly {
                revert(add(ret, 32), mload(ret))
            }
        }
    }
}

/// @notice Burns all forwarded gas on receive, unless `open` is set.
contract GasGuzzler {
    bool public open;
    uint256 public sink;

    function setOpen(bool o) external {
        open = o;
    }

    receive() external payable {
        if (!open) {
            while (true) {
                sink++;
            }
        }
    }

    function withdrawFrom(address target) external {
        (bool ok,) = target.call(abi.encodeWithSignature("withdraw()"));
        require(ok, "withdraw failed");
    }
}

/// @notice On receive, tries to re-enter the drop (mint / withdraw); records whether it got in.
contract ReentrantReceiver {
    address public target;
    bool public reentered;
    uint256 public attempts;

    function setTarget(address t) external {
        target = t;
    }

    receive() external payable {
        if (target != address(0) && attempts == 0) {
            attempts++;
            (bool ok,) = target.call{value: 0}(abi.encodeWithSignature("withdraw()"));
            if (ok) reentered = true;
        }
    }
}

/// @notice A contract that accepts ERC-721 safe transfers (and ETH).
contract NftHolder is IERC721Receiver {
    function onERC721Received(address, address, uint256, bytes calldata) external pure returns (bytes4) {
        return IERC721Receiver.onERC721Received.selector;
    }

    receive() external payable {}
}

/// @notice A contract with no receiver hook.
contract NoHook {}
