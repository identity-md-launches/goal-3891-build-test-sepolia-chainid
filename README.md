# What World — The Perfect Sphere of the Trinity

Proof House Drop 002 · Custom Submission #0 · WWD2 · Sepolia 11155111

[WhatWorldEdition](src/WhatWorldEdition.sol) combines a 360-piece ERC-721,
broker accounting, resale escrow and SVG rendering. Anyone can mint for exactly
0.12 ETH with an optional permanent broker. See the [release specification](docs/SPEC.md)
for constructor order, ABI, payouts, callback behavior and custody equations.

**Hold release.** Ops, artist, infrastructure and a verified IMD burner are missing.
Two repository checks also fail below. This checkout provides simulations and
a viewer interface specification. No live deployment or published viewer is evidenced.

## Offline verification

Use Forge 1.9.0 with solc 0.8.26 installed locally and the vendored sources.
Run each command independently at the repository root. The frozen profile uses
Cancun, 200 optimizer runs, no via-IR and no bytecode hash or CBOR metadata.

```sh
forge build --offline --sizes
forge fmt --check
forge build --offline --sizes --skip test
forge test --offline --fuzz-seed 0x2002
forge test --offline --fuzz-seed 0x2003
forge snapshot --offline --match-path test/gas/Gas.t.sol --check reports/edition.snap
```

### Integrated record at 4fd84f4

Rerun on 4fd84f4, the first commit with every target landed (source unchanged since 9ee63b3).

- Full sizes exited 1. [Maker](test/render/Renderer.t.sol#L15) embeds renderer
  creation code and exceeds EIP-170 by 404 bytes (24,980 runtime). This breaks
  the full build gate. Load artifact creation bytes in the test and pass them to
  the helper instead. `--skip test` sizes exited 0 with lint warnings only
  (edition 15,495 runtime / 37,142 initcode, renderer 4,028 / 24,849).
- Formatting exited 1 at `src/art/PenroseField.sol` and `test/art/Field.t.sol`
  only. The art maintainer should run
  `forge fmt src/art/PenroseField.sol test/art/Field.t.sol` and recheck the payload.
- Both seeds exited 0 with 133 passed in 17 suites each, zero failed or
  skipped, in about 7 minutes each on two cores (viewer suite about 347 s).
  Allow more than 10 minutes on slower runners. Each ran 30 Core, 11 edition, 8 ledger, 9 mint, 5 resale, 9 invariant
  suite, 2 field, 20 renderer, 18 viewer, 5 rehearsal and 16 gas tests.
  Thirteen fuzz tests ran 512 cases each and renderer determinism ran 24.
  Distinct roles, overlapping roles and forced surplus each ran 32 invariant runs.
  All 360 previews and pinned digests passed.
- Gas snapshot exited 0 across 16 tests in five suites. No baseline was rewritten.

### Review findings

No split, liability or withdrawal defect was found. All shares are exact multiples of
10,000 wei, every role share goes to exactly one push or credit, and each claim pays
only its entitled caller (or the immutable burner). Remaining risks:

- Gas griefing. A minter or buyer who supplies little outer gas can make 50,000-gas pushes
  fail and defer payees to `pending` ([_push](src/WhatWorldDrop.sol#L428)). Funds stay
  claimable, but payees must call `withdraw()`. Reproduce with a mint call capped near the
  minimum gas that still succeeds.
- Stranding. Payees that cannot receive ETH or call a claim lose access permanently, the
  fixed treasury included. No recovery exists by design.
- Burner checks. A codeless self, BUYBACK or pointer burner reverts `InvalidBurner`
  ([AccountedDrop.sol](src/edition/AccountedDrop.sol#L29)) before `UnclaimablePayee`. The
  outcome is correct but the error differs.
- `tokenURI(1)` is over the 16,777,216 cap (17,985,361 gas in the snapshot harness).

## Handoff

- [Rehearsal](test/deploy/README.md) covers empty deployment, the data child,
  preview, mint, escrow sale and release to a fixture sink. Repeat locally with
  `forge test --offline --match-path test/deploy/Rehearse.t.sol`. The rehearsal
  record separately reports a smoke simulation on a Sepolia fork at block
  12,410,164. This verification used no RPC, signer or broadcast.
- [Gas report](reports/gas.md) measures 7,897,456 deployment gas. For ID 1,
  [tokenURI](src/WhatWorldDrop.sol#L340) costs 17,885,250 gas in isolation,
  above the 16,777,216 transaction budget. Reproduce with the gas suite and
  `-vv`. Prefer direct SVG (8,881,144 gas) for images. Optimize metadata
  encoding before relying on capped on-chain calls.
- [Viewer handoff](docs/VIEWER.md) needs the verified edition address and a
  CORS-enabled Sepolia endpoint supporting 30M gas reads and large responses.
  Verify chain and code, preview unminted IDs via SVG, and test metadata and
  escrow display in a browser before publication. Solidity tests cover the
  contract read path only.
