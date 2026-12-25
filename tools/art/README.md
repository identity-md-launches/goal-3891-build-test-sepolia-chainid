# Penrose field pack

`what-world-001.svg` is the pinned Plate 001 artwork input: 97,065 bytes, SHA-256 `e4d452c4f31059114cfab1ef331b57b9a0e3ee891fd78d10afe2a4473e639f25`. Run `python3 tools/art/pack_penrose.py tools/art/what-world-001.svg` offline to validate the pin, extract the 13 `frameClip` fills, and reproduce the PF/1 payload.

The payload is 9,865 bytes, SHA-256 `f64e848c6088e68f02360e4372a29906587c910aae69bc4c2d7e27a7c8c0d383`, with 893 distinct closed shapes (885 four-vertex rhombs and 8 clipped three-vertex boundary shapes). It stores RGB, opacity hundredths, 16-bit initial coordinates, and signed one-byte deltas. Attribution: https://pds.ein.place/drop/what-world-002/what-world-001.svg.
