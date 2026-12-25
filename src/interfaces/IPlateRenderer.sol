// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @title IPlateRenderer
/// @notice On-chain SVG renderer for What World Drop 002 plates. A later wave implements it
///         (deterministic 360-meridian plate stored via SSTORE2, no scripts, no external refs).
interface IPlateRenderer {
    /// @notice Returns the complete SVG document (`<svg ...>...</svg>`) for `pieceId` (1..360).
    function svg(uint256 pieceId) external view returns (string memory);
}
