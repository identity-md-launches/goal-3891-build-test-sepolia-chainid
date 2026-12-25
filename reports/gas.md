# WWD2 gas on simulated Sepolia

Local Foundry execution at repository commit 9b7d2cb, chain ID 11155111 set by the tests, without a fork, RPC or broadcast. Nothing here is a Sepolia receipt. **Direct creation used 7,892,423 gas including the SSTORE2 child**, leaving 8,884,793 gas (53.0%) under an assumed 16,777,216 per-transaction cap. The largest measured write was a mint that deferred a refused payment (262,011). The `tokenURI` read exceeds that cap.

## Reproduce from the checkout root

Forge 1.9.0 (6056c5845d34205a83cf7108042adb137325c9df, dist), solc 0.8.26, Cancun, optimizer enabled with 200 runs, via IR off, bytecode hash none, CBOR off, offline. Forge's default call isolation is on unless `--no-isolate` is given. The 16 gas cases in five suites take no fuzz inputs, so the configured seed 0x2002 does not affect them.

```sh
forge --version
forge build --offline --sizes
forge build --offline --sizes --skip test
forge fmt --check test/gas/Gas.t.sol
forge snapshot --offline --match-path test/gas/Gas.t.sol --snap reports/edition.snap -vv
forge snapshot --offline --check reports/edition.snap --match-path test/gas/Gas.t.sol
forge test --offline --gas-report --match-path test/gas/Gas.t.sol
forge test --offline --match-path test/gas/Gas.t.sol -vv
forge test --offline --match-path test/gas/Gas.t.sol --no-isolate -vv
forge test --offline
```

All exited 0. Each gas run reported 16 passed, 0 failed, 0 skipped. The full suite reported 139 passed, 0 failed, 0 skipped in 19 suites (fuzz: 512 runs, seed 0x2002; invariants: 32 runs, depth 100).

## Conditions and accounting

Each test starts from its suite's setUp state. The constructor installs the real art data contract and setup checks that it holds 20,404 bytes. Seller and buyer start with 1 ETH each. Ops, artist, infrastructure, treasury and the third-party original broker hold 1 wei each to avoid new-account charges. **The burner is a test sink with empty receive logic.** All addresses are local fixtures.

Primary cases start at zero supply and empty credits. Other fixtures mint ID 1 for 0.12 ETH with a distinct original broker unless absent or refusing. Listing price is 1 ETH. The four buy cases cover both, original only, active only and no broker. Gift is `transferFrom` on an unlisted token. The refusing broker rejects its 0.024 ETH direct share at mint and accepts it in the withdrawal fixture, which impersonates that contract. Ledger withdrawal clears 0.018 ETH and BUYBACK release sends 0.006 ETH to the sink. A real burner, empty destination accounts or later mints can change these costs.

Each test makes one target call, then reads `lastFrameGas`. Under isolation each write is its own transaction with fresh access sets; the `--no-isolate` run gives the callee frame alone. Self-mint benefits from the warm sender. No failed top-level call enters the figures; only the intended inner push fails.

## Gas units per successful path

- **Execution**: gross callee frame gas from the `--no-isolate` run, including nested calls.
- **Intrinsic**: Gross less Execution. It matches 21,000 plus 4 per zero and 16 per nonzero calldata byte, and depends on the short fixture addresses.
- **Gross**: isolated call figure. Budget gas limits from this, before refunds.
- **Refund**: credit reported for the isolated frame. **Est. net** is Gross less Refund.
- **Snapshot**: harness total for the whole test (caller work, logging, assertions, return copying, refund effects; setUp excluded). It is not a transaction estimate.

| Test suffix | Execution | Intrinsic | Gross | Refund | Est. net | Snapshot |
|---|---:|---:|---:|---:|---:|---:|
| MintThirdParty | 214,660 | 21,216 | 235,876 | 2,800 | 233,076 | 258,729 |
| MintSelf | 212,160 | 21,216 | 233,376 | 2,800 | 230,576 | 256,232 |
| MintAbsent | 162,965 | 21,192 | 184,157 | 2,800 | 181,357 | 207,030 |
| MintRejectedPush | 240,579 | 21,432 | 262,011 | 2,800 | 259,211 | 287,042 |
| List | 88,845 | 21,404 | 110,249 | 7,600 | 102,649 | 123,662 |
| Delist | 53,957 | 21,204 | 75,161 | 15,032 | 60,129 | 81,195 |
| BuyBoth | 127,388 | 21,356 | 148,744 | 17,200 | 131,544 | 157,249 |
| BuyOriginalOnly | 110,308 | 21,332 | 131,640 | 17,200 | 114,440 | 140,144 |
| BuyActiveOnly | 127,408 | 21,356 | 148,764 | 17,200 | 131,564 | 157,234 |
| BuyNeither | 110,328 | 21,332 | 131,660 | 17,200 | 114,460 | 140,151 |
| Gift | 37,675 | 21,508 | 59,183 | 4,800 | 54,383 | 73,293 |
| PendingWithdrawal | 21,131 | 21,064 | 42,195 | 7,600 | 34,595 | 50,228 |
| LedgerWithdrawal | 19,022 | 21,064 | 40,086 | 7,600 | 32,486 | 45,903 |
| BuybackRelease | 22,022 | 21,064 | 43,086 | 7,600 | 35,486 | 54,496 |
| Svg (read) | 8,881,144 | — | 8,881,144 | — | — | 8,930,622 |
| TokenURI (read) | 17,882,750 | — | 17,885,250 | — | — | 17,985,361 |

Against the previous snapshot, only the four buy cases changed (118 gas lower each).

`--gas-report` aggregates include successful setup calls, so repeated preparations weight the mint average. The nested SVG call inside `tokenURI` is counted in the `svg` row too.

| Function | Calls | Min | Mean | Median | Max |
|---|---:|---:|---:|---:|---:|
| mint | 16 | 184,157 | 229,289 | 235,876 | 262,011 |
| buy | 4 | 131,640 | 140,202 | 140,202 | 148,764 |
| list | 6 | 110,249 | 110,249 | 110,249 | 110,249 |
| delist | 1 | 75,161 | 75,161 | 75,161 | 75,161 |
| transferFrom | 1 | 59,183 | 59,183 | 59,183 | 59,183 |
| withdraw | 1 | 42,195 | 42,195 | 42,195 | 42,195 |
| withdrawBroker | 1 | 40,086 | 40,086 | 40,086 | 40,086 |
| releaseBuyback | 1 | 43,086 | 43,086 | 43,086 | 43,086 |
| svg | 2 | 8,881,144 | 8,881,144 | 8,881,144 | 8,881,144 |
| tokenURI | 1 | 17,885,250 | 17,885,250 | 17,885,250 | 17,885,250 |

## Deployment

| Contract | Runtime (bytes) | EIP-170 margin (of 24,576) | Initcode (bytes) | EIP-3860 margin (of 49,152) |
|---|---:|---:|---:|---:|
| WhatWorldEdition | 15,472 | 9,104 | 37,247 (37,119 + four argument words, 128) | 11,905 |
| SSTORE2 data (pointer) | 20,404 | 4,172 | 20,414 | 28,738 |

Full and `--skip test` size builds both pass. The renderer is inherited, so no separate renderer transaction is needed.

Creation was re-measured in a temporary, unsubmitted probe under `test/scratch/`: setUp deploys the `GasSink` burner and derives the `ops`, `artist` and `infra` addresses with `makeAddr`; the test runs `new WhatWorldEdition(ops, artist, infra, burner)` between two `gasleft()` reads, then reads `lastFrameGas`, both code lengths and the initcode bytes. It was run with `-vvvv`, with and without `--no-isolate`, and with `--gas-report`. The edition gas report above shows the same deployment cost and size.

| Figure | Gas | What it covers |
|---|---:|---|
| Isolated creation (`lastFrameGas`, gas report) | 7,892,423 | Transaction-like total, child included once |
| Creation frame (`--no-isolate`) | 7,265,251 | Constructor, child and code deposit; no intrinsic |
| Child creation frame (trace) | 4,085,439 | Already inside both figures above; do not add |
| `gasleft` delta, isolated / not | 7,938,710 / 7,311,538 | Adds 46,287 of caller and Forge `deployCode` overhead |
| Probe harness total, isolated / not | 12,992,860 / 12,352,688 | Includes probe logging and initcode scan; not deployment cost |
| Refund | 0 | |

The difference between the first two figures, 627,172, equals the creation intrinsic: 53,000 base, 2,328 initcode word charge and 571,844 input gas for 2,009 zero and 35,238 nonzero bytes. Constructor addresses can shift it slightly. Code deposit at 200 gas per byte is 3,094,400 for the edition and 4,080,800 for the child. The burner must already exist; its deployment is excluded.

## Metadata reads

Static calls carry no transaction intrinsic in the table. For ID 1, SVG returned 46,675 bytes and `tokenURI` 83,473 bytes before ABI wrapping. `tokenURI` includes a renderer self-call and nested Base64. Its isolated reading is 2,500 above the `--no-isolate` one. Even the lower one exceeds the cap by 1,105,534 gas before transaction or consumer overhead, so a capped transaction cannot rely on this call. Off-chain viewers need an `eth_call` with enough gas and response size (try 25 million gas), or can call `svg` if only the image is needed.

## Limits and gaps

- The cap is an assumption compared against local figures, not read from a node.
- The EVM target is Cancun. Later Sepolia pricing is not modelled. By hand, the EIP-7623 calldata floor (1,450,610 for creation) is below the measured totals.
- No provider was tested: high-gas, large-response metadata calls may be refused. Other plate IDs were not measured.
- The sink's cost says nothing about real burner behaviour. Live ops, artist, infrastructure and burner addresses were not used.
