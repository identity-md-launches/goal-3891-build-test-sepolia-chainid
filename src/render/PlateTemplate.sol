// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @title PlateTemplate
/// @notice The SVG text shared by all 360 plates. Used in creation code only, so it never adds
///         to a contract's runtime. Artwork after Plate 001,
///         https://pds.ein.place/drop/what-world-002/what-world-001.svg.
/// @dev Each `~X` marks a value that PlateRenderer fills in: P padded piece, D padded degree,
///      R degree, S seconds, T solar time, I/N/U/A lune index, name, upper-case name and range,
///      C/K lune accent and text colour, F field, L lune washes, G graticule, B lune boundaries.
library PlateTemplate {
    function text() internal pure returns (bytes memory) {
        // forgefmt: disable-start
        return
            // Document, accessibility label and paint servers.
            unicode'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1000 1250" width="1000" height="1250" role="img" aria-label="What World — The Perfect Sphere of the Trinity, Piece ~P of 360">'
            unicode'<title>What World ~P/360 · ~D° · ~N</title><desc>R=6371009 m; lune area 4πR²/3; 49+15 bits; R/r=φ; solar time ~S s</desc><defs>'
            unicode'<radialGradient id="ga" cx="26%" cy="86%" r="58%"><stop offset="0%" stop-color="#E8643A" stop-opacity=".34"/><stop offset="32%" stop-color="#D9468F" stop-opacity=".22"/><stop offset="62%" stop-color="#8E86E0" stop-opacity=".14"/><stop offset="100%" stop-color="#ECEADF" stop-opacity="0"/></radialGradient>'
            unicode'<radialGradient id="gb" cx="82%" cy="22%" r="54%"><stop offset="0%" stop-color="#38BDF8" stop-opacity=".3"/><stop offset="40%" stop-color="#10B981" stop-opacity=".18"/><stop offset="72%" stop-color="#4B5BD6" stop-opacity=".1"/><stop offset="100%" stop-color="#ECEADF" stop-opacity="0"/></radialGradient>'
            unicode'<radialGradient id="ge" cx="38%" cy="32%" r="68%"><stop offset="0%" stop-color="#7DF9FF"/><stop offset="28%" stop-color="#0EA5E9"/><stop offset="60%" stop-color="#2563EB"/><stop offset="86%" stop-color="#4B5BD6"/><stop offset="100%" stop-color="#1E1B4B"/></radialGradient>'
            unicode'<linearGradient id="gh" x1="0" y1="0" x2="1" y2="1"><stop offset="0%" stop-color="#10B981" stop-opacity=".82"/><stop offset="45%" stop-color="#0EA5E9" stop-opacity=".78"/><stop offset="78%" stop-color="#4B5BD6" stop-opacity=".78"/><stop offset="100%" stop-color="#E8643A" stop-opacity=".82"/></linearGradient>'
            unicode'<clipPath id="cf"><path d="M34,34h932v1182h-932z"/></clipPath><clipPath id="cs"><circle cx="500" cy="548" r="236"/></clipPath></defs>'
            // Cream base, spectrum wash and the clipped Penrose P3 field.
            unicode'<path fill="#ECEADF" d="M0,0h1000v1250h-1000z"/><path fill="url(#ga)" d="M0,0h1000v1250h-1000z"/><path fill="url(#gb)" d="M0,0h1000v1250h-1000z"/>'
            unicode'<g id="field" clip-path="url(#cf)" stroke="#141414" stroke-opacity=".16" stroke-width=".75" stroke-linejoin="round">~F</g>'
            // Frame, print shadows, paper plaques and accent bars.
            unicode'<path fill="none" stroke="#141414" stroke-width="2.4" d="M34,34h932v1182h-932z"/><path fill="#141414" d="M60,56h888v126h-888zM60,206h206v96h-206zM742,206h206v96h-206zM60,808h206v96h-206zM742,808h206v96h-206zM374,850h260v28h-260zM60,956h888v236h-888z"/>'
            unicode'<path fill="#F7F5EE" stroke="#141414" stroke-width="1.9" d="M56,52h888v126h-888zM56,202h206v96h-206zM738,202h206v96h-206zM56,804h206v96h-206zM738,804h206v96h-206zM370,846h260v28h-260zM56,952h888v236h-888z"/>'
            unicode'<path fill="#10B981" d="M56,202h206v6h-206z"/><path fill="#4B5BD6" d="M738,202h206v6h-206z"/><path fill="~C" d="M56,804h206v6h-206z"/><path fill="#D9468F" d="M738,804h206v6h-206z"/>'
            // Astrolabe bezel with 5 and 30 degree graduations.
            unicode'<g fill="none" stroke="#141414"><circle cx="500" cy="548" r="282" fill="#F7F5EE" fill-opacity=".74" stroke-width="2"/><circle cx="500" cy="548" r="269" stroke-opacity=".28" stroke-width=".9"/>'
            unicode'<circle cx="500" cy="548" r="278" stroke-opacity=".5" stroke-width="5" stroke-dasharray="0.8 23.460" stroke-dashoffset="0.4"/><circle cx="500" cy="548" r="276" stroke="#4B5BD6" stroke-width="12" stroke-dasharray="1.6 142.913" stroke-dashoffset="0.8"/>'
            unicode'<path stroke="#E8643A" stroke-width="2.6" d="M500,277V255M734.7,683.5L753.7,694.5M265.3,683.5L246.3,694.5"/></g>'
            // Blue globe: lune washes, graticule, parallels, boundaries and centred meridian.
            unicode'<circle cx="500" cy="548" r="241" fill="none" stroke="#38BDF8" stroke-opacity=".45" stroke-width="6"/><circle cx="500" cy="548" r="236" fill="url(#ge)"/>'
            unicode'<g id="globe" clip-path="url(#cs)" fill="none" stroke-linejoin="round">~L'
            unicode'<path transform="rotate(180 500 548)" stroke="#FFF" stroke-width=".65" stroke-dasharray="2.5 4" opacity=".26" d="~G"/><path stroke="#E0F7FF" stroke-width=".8" opacity=".58" d="~G"/>'
            unicode'<path stroke="#E0F7FF" stroke-width=".85" opacity=".62" d="M361.2,738.9A156.1,58.5 0 0 0 638.8,738.9M301.3,675.3A204.4,76.6 0 0 0 698.7,675.3M272.7,611.6A228.5,85.6 0 0 0 727.3,611.6M264,548A236,88.4 0 0 0 736,548M272.7,484.4A228.5,85.6 0 1 0 727.3,484.4M301.3,420.7A204.4,76.6 0 1 0 698.7,420.7M361.2,357.1A156.1,58.5 0 1 0 638.8,357.1"/>'
            unicode'<path stroke="#FFE27A" stroke-width="2.4" d="~B"/>'
            unicode'<path fill="#FFD859" fill-opacity=".34" d="M500,329.2L503.2,359.5 506.2,402.6 508.7,455.7 510.7,515.1 511.9,576.6 512.4,636.3 511.9,689.9 510.7,733.9 508.7,765.2 506.2,781.6L500,784L493.8,781.6 491.3,765.2 489.3,733.9 488.1,689.9 487.6,636.3 488.1,576.6 489.3,515.1 491.3,455.7 493.8,402.6 496.8,359.5z"/><path stroke="#FFF" stroke-width="2" d="M500,329.2V784"/></g>'
            unicode'<circle cx="500" cy="548" r="236" fill="none" stroke="#141414" stroke-width="2.4"/>'
            // Gold inner ring at R/phi, four inscribed triangles and twelve jewels.
            unicode'<g fill="none"><path stroke="#FFF4B8" stroke-width="1.1" opacity=".72" d="M500,402.1 626.3,620.9 373.7,620.9zM572.9,421.7 572.9,674.3 354.1,548zM626.3,475.1 500,693.9 373.7,475.1zM645.9,548 427.1,674.3 427.1,421.7z"/><circle cx="500" cy="548" r="145.9" stroke="#FFE27A" stroke-width="1.8" stroke-dasharray="7 3.5"/></g>'
            unicode'<g stroke="#141414" stroke-width="1.4"><circle cx="500" cy="402.1" r="5" fill="#F59E0B"/><circle cx="572.9" cy="421.7" r="5" fill="#E8643A"/><circle cx="626.3" cy="475.1" r="5" fill="#F43F5E"/><circle cx="645.9" cy="548" r="5" fill="#D9468F"/><circle cx="626.3" cy="620.9" r="5" fill="#A855F7"/><circle cx="572.9" cy="674.3" r="5" fill="#6366F1"/><circle cx="500" cy="693.9" r="5" fill="#4B5BD6"/><circle cx="427.1" cy="674.3" r="5" fill="#0EA5E9"/><circle cx="373.7" cy="620.9" r="5" fill="#06B6D4"/><circle cx="354.1" cy="548" r="5" fill="#10B981"/><circle cx="373.7" cy="475.1" r="5" fill="#22C55E"/><circle cx="427.1" cy="421.7" r="5" fill="#EAB308"/></g>'
            // Meridian hand: turns clockwise by one degree per plate. North and south poles.
            unicode'<g id="hand" transform="rotate(~R 500 548)" stroke="#141414"><path stroke="#141414" stroke-width="5" d="M500,402V262"/><path stroke="#FFF" stroke-width="2" d="M500,402V262"/><circle cx="500" cy="402.1" r="8" fill="#FFF" stroke-width="2"/><circle cx="500" cy="402.1" r="3.6" fill="~C"/>'
            unicode'<path fill="~C" stroke-width="2" d="M500,304L488,258H512z"/></g>'
            unicode'<circle cx="500" cy="329.2" r="6.2" fill="#141414" stroke="#FFF" stroke-width="2"/><circle cx="500" cy="329.2" r="2.6" fill="#FFD859"/>'
            unicode'<circle cx="500" cy="766.8" r="4.5" fill="none" stroke="#FFE27A" stroke-width="1.4" stroke-dasharray="2 2"/>'
            // Cardinal lune badges.
            unicode'<g stroke="#141414" stroke-width="1.6"><path fill="#141414" stroke="none" d="M435,219h134v22h-134z"/><path fill="#10B981" d="M433,217h134v22h-134z"/><path fill="#141414" stroke="none" d="M773.9,695h134v22h-134z"/><path fill="#4B5BD6" d="M771.9,693h134v22h-134z"/><path fill="#141414" stroke="none" d="M96.1,695h134v22h-134z"/><path fill="#D9468F" d="M94.1,693h134v22h-134z"/></g><g font-family="ui-monospace,SFMono-Regular,Menlo,Consolas,monospace" font-weight="700">'
            unicode'<g fill="#FFF" text-anchor="middle" font-size="11.5" letter-spacing="1.6"><text x="500" y="232">0° · TURTLE</text><text x="838.9" y="708">120° · HAT</text><text x="161.1" y="708">240° · SPOOK</text></g>'
            // Header plaque and ratio callout.
            unicode'<g text-anchor="middle" fill="#141414"><text x="500" y="80" fill="#4B5BD6" font-size="12.5" letter-spacing="3.4">WHAT WORLD · MORNING$TART · MERIDIAN ~P / 360</text>'
            unicode'<text x="500" y="132" font-family="Arial Black,Impact,Helvetica Neue,sans-serif" font-size="37" font-weight="900" letter-spacing="1.2">THE PERFECT SPHERE <tspan fill="#E8643A">OF THE TRINITY</tspan></text>'
            unicode'<text x="500" y="162" fill="#3A3A36" font-size="12" letter-spacing="2">TRIGONAL HOSOHEDRON {2,3} · LUNE ~I · ~U · MERIDIAN ~D°</text><text x="500" y="864" font-size="11.5" letter-spacing=".4">SPHERE / RING : R/r = φ (1.618…)</text></g>'
            // Corner coordinate cards.
            unicode'<g fill="#141414">'
            unicode'<g><text x="70" y="229" fill="#047857" font-size="11" letter-spacing="1.8">EXACT SPHERE S²</text><text x="70" y="250" font-size="13">R = 6,371,009 m</text>'
            unicode'<g fill="#3A3A36" font-size="10.8" font-weight="400"><text x="70" y="269">WGS84 → S² projection</text><text x="70" y="286">Whole-number geometry</text></g></g>'
            unicode'<g text-anchor="end"><text x="930" y="229" fill="#4B5BD6" font-size="11" letter-spacing="1.8">64-BIT SPACE</text><text x="930" y="250" font-size="13">49 surface + 15 elev</text>'
            unicode'<g fill="#3A3A36" font-size="10.8" font-weight="400"><text x="930" y="269">2⁴⁹ equal-area cells</text><text x="930" y="286">49+15 = 64 bits</text></g></g>'
            unicode'<g><text x="70" y="831" fill="~K" font-size="11" letter-spacing="1.8">ACTIVE LUNE</text><text x="70" y="852" font-size="13">~I · ~N ~A</text>'
            unicode'<g fill="#3A3A36" font-size="10.8" font-weight="400"><text x="70" y="871">Area 4πR²/3 exact</text><text x="70" y="888">Curvature excess 4π/3</text></g></g>'
            unicode'<g text-anchor="end"><text x="930" y="831" fill="#BE185D" font-size="11" letter-spacing="1.8">WHAT CLOCK</text><text x="930" y="852" font-size="13">~T</text>'
            unicode'<g fill="#3A3A36" font-size="10.8" font-weight="400"><text x="930" y="871">240 × ~R = ~S s</text><text x="930" y="888">dΘ/dt = 15″/s</text></g></g>'
            unicode'</g>'
            // Hat monotile medallion and column rules.
            unicode'<g stroke="#141414"><path fill="#ECEADF" stroke-width="1.6" d="M76,974h144v192h-144z"/>'
            unicode'<path fill="url(#gh)" stroke-width="1.8" stroke-linejoin="round" d="M117.9,1070.4L92.2,1093.6 105.5,1108.4 144.7,1100.1 150.8,1081.1 183.8,1091.8 209.5,1068.6 196.2,1053.8 176.6,1057.9 169.4,1024 136.4,1013.3 130.3,1032.4 110.7,1036.5z"/>'
            unicode'<path stroke-width="1.4" d="M248,998H572M602,998H924"/></g>'
            unicode'<text x="148" y="1152" text-anchor="middle" fill="#141414" font-size="9.5" letter-spacing="1.4">HAT · TILE(1, √3)</text>'
            // Canonical invariants.
            unicode'<text x="248" y="988" fill="#4B5BD6" font-size="11.5" letter-spacing="2">CANONICAL INVARIANTS</text><g fill="#3A3A36" font-size="11"><text x="248" y="1026">AREA</text><text x="248" y="1054">SHELL</text><text x="248" y="1082">EDITION</text><text x="248" y="1110">ICOSIANS</text><text x="248" y="1138">EARTH FIT</text><text x="248" y="1164" font-size="9.8" font-weight="400">Earth fitted to the sphere; sphere never bent.</text></g>'
            unicode'<g fill="#141414" font-size="11.5" text-anchor="end"><text x="572" y="1026">510,065,912,997,056 m²</text><text x="572" y="1054">[−10,935 m, +8,849 m]</text><text x="572" y="1082">3 lunes × 120 = 360</text><text x="572" y="1110">h·h̄ = 2; h + h̄ = φ²</text><text x="572" y="1138" fill="#047857">WGS84 → S² exact</text></g>'
            // Plate coordinates.
            unicode'<text x="602" y="988" fill="#E8643A" font-size="11.5" letter-spacing="2">PLATE ~P · COORDINATES</text><g fill="#3A3A36" font-size="11"><text x="602" y="1026">MERIDIAN</text><text x="602" y="1054">LUNE</text><text x="602" y="1082">SOLAR TIME</text><text x="602" y="1110">FIELD</text><text x="602" y="1138">MEDIUM</text><text x="602" y="1164" font-size="9.8" font-weight="400">Deterministic vector · Zero scripts · Zero links.</text></g>'
            unicode'<g fill="#141414" font-size="11.5" text-anchor="end"><text x="924" y="1026">~D° (~P/360)</text><text x="924" y="1054" fill="~K">~I · ~N ~A</text><text x="924" y="1082" fill="#4B5BD6">~T (~S s)</text><text x="924" y="1110" fill="#C2410C">Penrose P3 (φ rhombs)</text><text x="924" y="1138" fill="#BE185D">Pure On-Chain SVG</text></g>'
            unicode'</g></svg>';
        // forgefmt: disable-end
    }
}
