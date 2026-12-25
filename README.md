# What World — The Perfect Sphere of the Trinity

Proof House Drop 002 · Custom Submission #0 · `WWD2` · Sepolia chain 11155111.

[WhatWorldEdition](src/WhatWorldEdition.sol) is a 360-piece ERC-721 with a public
0.12 ETH mint, permanent `originalBroker` record, native resale escrow and
on-chain SVG renderer. The edition embeds the ArtHouse-style broker ledger and
creates one SSTORE2 artwork child. It has no owner, upgrade, pause, recovery or
role setter. The [specification](docs/SPEC.md) gives the exact 10,000-bps paths,
price grid and liability equations.

## Verify the offline release

Use Node 20+, Forge 1.9.0, installed solc 0.8.26 and the vendored sources.
From the repository root, run:

```sh
node tools/verify-release.mjs
```

The entry point runs a full `forge build --offline --sizes` including tests,
`forge fmt --check`, the complete offline Forge suite with 512 fuzz runs at
each of seeds `0x2002` and `0x2003`, the committed gas snapshot check, and
`node tools/release/export.mjs --check`. It reports each command's exit code
and exits nonzero if any command fails. The suite retains its inline invariant
settings (32 runs × depth 100) and all 360-plate sweeps. Allow time for the
renderer and metadata tests to finish.

See the [independent verification record](reports/verification.md) for exact
commands, counts, measurements and limitations. The [gas report](reports/gas.md)
and [release handoff](docs/RELEASE.md) describe the local deployment rehearsal
and unsigned artifacts.

## Release status

**Hold deployment and publication.** The four constructor inputs (Ops, artist,
infrastructure and a verified Sepolia IMD burner) have not been supplied.
Local tests use fixture recipients and an ETH-receiving sink; an ETH receipt
does not prove an IMD purchase or disposal. No deployed edition, release
receipt, authenticated burn path or published static viewer is evidenced.
The [viewer specification](docs/VIEWER.md) is a handoff, not a deployed site.

`tokenURI(1)` uses about 17.9M gas locally and fails a 16,777,216-gas
forwarded budget. A capped provider can serve `svg(id)` for the four tested
minted IDs; the viewer must mark full metadata unavailable and retain the
mint status established by `totalSupply()` at one block. Browser CORS,
provider response limits and live rendering still need testing.

No transaction is signed or broadcast by the offline verification entry point.
