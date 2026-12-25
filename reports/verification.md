# WWD2 independent release verification

## Boundary and method

Checked the landed trunk at `891b0bcc003dd2420937c066062515e1cbc0a89f`
with Forge 1.9.0, solc 0.8.26, Node 24.21.0, Cancun, optimizer 200,
no via-IR and no bytecode hash. Vendored dependencies and offline compilation
were used. This is **local EVM simulation**, with `vm.chainId(11155111)` where
the tests require Sepolia. This verification used no RPC, new fork, signer,
broadcast or publication. The release manifest still says `not_deployed`.

The release gate is `node tools/verify-release.mjs`. It runs each check to
completion, prints the exit code and returns nonzero if any check fails. Forge
tests use the explicit 512 fuzz runs and two explicit seeds while retaining
the three inline invariant campaigns at 32 runs × depth 100. Their configured
`fail-on-revert` remains on. No test filter, isolation override or shortened
renderer sweep is used.

## Results

| Check actually run from repository root | Exit | Result |
|---|---:|---|
| `forge build --offline --sizes` | 0 | Initial run compiled 51 files including tests; final gate reused that cache and checked the full size table. Edition 15,472-byte runtime, 37,119-byte creation before 128-byte arguments; test helper `Maker` 323-byte runtime. Compiler and Forge lint warnings, no errors. |
| `forge fmt --check` | 0 | Full checkout formatting accepted. |
| `forge test --offline --fuzz-runs 512 --fuzz-seed 0x2002` | 0 | 142 passed, 0 failed, 0 skipped in 20 suites. |
| `forge test --offline --fuzz-runs 512 --fuzz-seed 0x2003` | 0 | 142 passed, 0 failed, 0 skipped in 20 suites. |
| `forge snapshot --offline --check reports/edition.snap --match-path test/gas/Gas.t.sol` | 0 | Committed snapshot matched, 16 passed in five suites. |
| `node tools/release/export.mjs --check` | 0 | Fresh offline creation, ABI, runtime template, child and manifest matched committed files. Gate points Node's `TMPDIR` to disposable `test/scratch/verify-release-tmp` because this sandbox cannot create under `/tmp`. |
| `node tools/verify-release.mjs` | 0 | Six checks above passed. |

The full suite has fourteen 512-run fuzz tests plus one 24-run renderer
determinism fuzz test **per seed**. The three invariant tests each report
32 runs, 3,200 calls and zero reverts per seed (9,600 calls per seed total).
The three scripted campaigns execute 560 actions each, and three sellout
campaigns mint through the 360 cap. The six plate sweep tests cover IDs
1–360; the distinct-digest and pinned-manifest sweep also covers all 360.

The committed gas report distinguishes callee execution from gross isolated
calls and test snapshots. Its gross figures include 235,876 gas for a
third-party-broker mint, 184,157 for a brokerless mint, 148,744 for a
resale with both brokers, 131,660 for one with neither, and 17,885,250
for `tokenURI(1)`. The snapshot check matched those cases; none is a live
transaction receipt.

An initial gate run passed the build, format, both full suites and snapshot,
then failed the exporter at `tools/release/export.mjs:67` with
`ENOENT: mkdtemp '/tmp/wwd2-release-XXXXXX'` (exit 1). The direct supplemental
`node --test test/release/export.test.mjs` also failed 13 tests at
`test/release/export.test.mjs:36` for the same sandbox path. This was an
environment failure, not a source mismatch. The gate now creates and uses
the permitted scratch directory for the exporter. A supplemental rerun with
`TMPDIR="$PWD/test/scratch/node-tmp" node --test test/release/export.test.mjs`
passed 12 tests, 0 failed and 0 skipped.
A scratch-only negative probe put a `forge` shim returning 7 first in `PATH`
and ran `node tools/verify-release.mjs`; it attempted all six checks,
reported their failures and exited 1. The shim and log are not delivered.

## Contract and accounting assessment

The edition is a local ArtHouse-style adaptation: it inherits the locked
broker ledger and renderer, both getters point to the edition, and its
constructor creates exactly one STOP-prefixed SSTORE2 data child. The
constructor has four immutable recipient inputs in order: Ops, artist,
infrastructure, burner. The treasury is fixed to
`0x4e0fA57Bde726079356537E2F34d671E9F41ADbc`; no admin ABI entry
exists. `test_DeploymentHasOneDataPointerAndNoAdmin`, the release tests
and the offline deployment rehearsal cover pointer nonce, code hash,
runtime template, no owner selector and initial state. The burner fixture
only receives ETH.

The primary mint price is exactly 120000000000000000 wei. Each mint distributes
0.006 ETH Ops, 0.006 ETH BUYBACK, 0.0024 ETH artist, 0.018 ETH broker
ledger, 0.024 ETH direct broker and 0.0636 ETH infrastructure: 0.12 ETH
in total. With no broker, the 0.018 ETH joins BUYBACK and the 0.024 ETH
goes to treasury. Self-broker and overlapping-role tests count each role
share once. `originalBroker(id)` is written at mint and remains unchanged
through gift, list, delist and repeated sales, even when zero. Mint 361
reverts. Normal transfers pay no split.

Resale accepts only positive multiples of 10,000 wei. Let
`u = price / 10000`, at most `floor((2^256-1)/10000)`.
The seller, buyer's active broker, artist and mint broker receive respectively
`u×9000`, `u×250`, `u×200`, `u×550`: exactly `price`, with no dust.
Absent active broker routes 250 bps to BUYBACK; absent original broker
routes 550 bps to treasury. `test/resale/FullGrid.t.sol` checks all four
broker combinations at the minimum, the old `price×550` last safe unit,
the first overflow unit and the maximum, plus 512 bounded units per seed.
It checks each wallet/ledger delta, conservation, escrow clearance,
ownership and permanent attribution. The division-first calculation
covers the full uint256 price grid in synthetic EVM balances; the largest
values are arithmetic tests, not plausible funded Sepolia purchases.

Failed 50,000-gas pushes add to `pending`, separately from broker and
BUYBACK `balances`. The invariant handler reconciles each party and checks
`edition ETH = pending + balances + forced surplus`; its `afterInvariant`
drains every accessible liability and checks the final balance. The
scripted and sellout paths repeat that final drain. `withdraw()` belongs
to the pending payee, `withdrawBroker()` to the broker, and anyone can
`releaseBuyback()` only to the immutable burner. A payee unable to call
or receive ETH may strand its own claim; no admin sweep exists. For a
reproducible configuration risk, deploy with `ops_` set to a contract
whose receive function always reverts and which has no method to call
`withdraw()`, then mint once: the 0.006 ETH Ops share remains in
`pending[ops_]` with no accessible claim path.

## Renderer and metadata limits

Local renderer tests validate script-free, external-reference-free SVG,
all 360 meridians and pinned digests. The release child is 20,404 runtime
bytes; edition initcode including arguments is 37,247 bytes. Isolated
creation including the child measured 7,892,423 gas in the
[gas report](gas.md). These are estimates, not Sepolia receipts.
The [submission reference](https://pds.ein.place/drop/what-world-002/)
was reachable; this run made no browser rendering or visual-equivalence
comparison. The renderer uses rounded geometry and can differ from the
source SVG's encoding and fonts.

Reproducible remaining read limitation: after minting ID 1, call
`tokenURI(1)` with exactly 16,777,216 forwarded gas. It exhausts the
budget; `svg(1)` succeeds at the same cap. Run
`forge test --offline --match-path test/viewer/MetadataFallback.t.sol`
to reproduce. The test repeats this for minted IDs 1, 61, 181 and 360:
their full metadata succeeds with 30M gas and its decoded image equals
`svg(id)`. Supply, not a failed metadata call, establishes mint status.
The [viewer handoff](../docs/VIEWER.md) specifies that fallback and
same-block reads. There is no static HTML/JS viewer in this checkout.

## Evidence still missing

- **Prior fork only:** [deployment rehearsal notes](../test/deploy/README.md)
  report a smoke simulation on a pinned Sepolia fork at block 12,410,164.
  This run did not repeat it or verify present chain state.
- **Live:** No Ops, artist, infrastructure or verified Sepolia burner address
  has been provided. No deployed edition or child, transaction receipts,
  live RPC metadata, browser provider check, or published viewer is shown.
- **Burn:** An ETH-receiving fixture proves delivery only. The referenced
  upstream burner requires a separate house with a callable `owner()`;
  the ownerless edition cannot serve as that house. Real burner code,
  owner, token, pool, swap and IMD disposal need the
  [preflight](../docs/RELEASE.md). Sending tokens to a dead address does
  not reduce an ERC-20's `totalSupply()`.

Forge emitted lint warnings including divide-before-multiply at
`src/WhatWorldDrop.sol:269`–`271`, reentrancy/event warnings around the
push fallback, and test-only `selfdestruct` deprecation at
`test/invariant/ConservationHandler.sol:62`. The price grid makes the
division exact; the warnings were not suppressed. Tests passing are not a
formal proof against untested call behavior or recipient contracts.
