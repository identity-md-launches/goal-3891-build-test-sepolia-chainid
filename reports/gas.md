# WWD2 gas on simulated Sepolia

Local Foundry execution with chain ID 11155111, without a fork, RPC or broadcast. **Deployment used 7,897,456 gas**, leaving 8,879,760 gas (52.9%) under the requested 16,777,216 cap. The largest measured write was a successful mint that deferred a refused payment. The full metadata read exceeded that cap.

## Reproduce from the checkout root

Forge 1.9.0 (6056c5845d34205a83cf7108042adb137325c9df, dist), solc 0.8.26+commit.8a97fa7a, Cancun, optimizer enabled with 200 runs, via IR off, bytecode hash none, CBOR off. Default call isolation enabled. All 16 tests in five suites are deterministic. The configured fuzz seed 0x2002 is unused.

```sh
forge --version
forge fmt --check test/gas/Gas.t.sol
forge snapshot --offline --match-path test/gas/Gas.t.sol --snap reports/edition.snap -vv
forge snapshot --offline --match-path test/gas/Gas.t.sol --check reports/edition.snap
forge test --offline --gas-report --match-path test/gas/Gas.t.sol
forge test --offline --match-path test/gas/Gas.t.sol --no-isolate -vv
forge test --offline --match-path test/gas/Gas.t.sol --match-test test_List -vvvvv
forge test --offline --match-path test/gas/Gas.t.sol --match-test test_List --no-isolate -vvvvv
forge build --offline --sizes
forge build --offline --sizes --skip test
```

Snapshot comparison exited 0 with 16 passed, zero failed or skipped. The gas report and secondary measurement run also passed. Full sizes exited 1 because the existing test helper Maker (test/render/Renderer.t.sol line 15) has a 24,980-byte runtime, 404 over EIP-170. Production sizes exited 0. Use the last command to check deployable sources independently. The renderer test owner could move helper deployment to a test using artifact bytecode.

## Conditions and accounting

Each test starts from its suite's setUp state. The integrated constructor installs the real PlateRenderer data contract. Setup checks its code length. Seller and buyer start with 1 ETH each. Ops, artist, infrastructure, treasury and the original broker have 1 wei each to avoid new-account charges. The burner is a payable sink with empty receive logic. All addresses are local fixtures.

Primary cases start at zero supply and empty credits. Other fixtures mint ID 1 for 0.12 ETH with a distinct original broker unless explicitly absent or rejecting. Listing price is 1 ETH. Buy cases vary both original and active brokers independently. Gift uses transferFrom on an unlisted token. The rejecting original broker refuses its 0.024 ETH direct share, then accepts it in the withdrawal fixture. That test impersonates the recipient contract and excludes any forwarding wrapper. Broker withdrawal clears 0.018 ETH and release sends 0.006 ETH to the sink. Real burner logic, empty destination accounts and subsequent mints can change costs.

Each test performs one target action before sampling lastFrameGas and checking the outcome. Default isolation gives writes separate transaction contexts with fresh access sets. The second run disables isolation to measure the callee frame alone. Setup remains outside the test and no preliminary edition reads warm the measured slots. Self-mint benefits from the warm sender. No failed top-level calls enter the figures. Only the intentional inner push fails.

## Gas units per successful path

Execution is gross callee gas from the secondary run, including nested work. Intrinsic is the isolated write minus execution, matching 21,000 plus 4 per zero calldata byte and 16 per nonzero byte. The short fixture addresses affect calldata. Gross is the default call log. Refund is the isolated frame's reported credit. Net estimates gross less refund for a direct transaction with these inputs. Budget for gross before refunds. Snapshot measures the whole test including caller work, logging, assertions, return copying and refund effects, excluding setUp. It is unsuitable as a transaction estimate.

| Test suffix | Execution | Intrinsic | Gross | Refund | Est. net | Snapshot |
|---|---:|---:|---:|---:|---:|---:|
| MintThirdParty | 214,660 | 21,216 | 235,876 | 2,800 | 233,076 | 258,729 |
| MintSelf | 212,160 | 21,216 | 233,376 | 2,800 | 230,576 | 256,232 |
| MintAbsent | 162,965 | 21,192 | 184,157 | 2,800 | 181,357 | 207,030 |
| MintRejectedPush | 240,579 | 21,432 | 262,011 | 2,800 | 259,211 | 287,042 |
| List | 88,845 | 21,404 | 110,249 | 7,600 | 102,649 | 123,662 |
| Delist | 53,957 | 21,204 | 75,161 | 15,032 | 60,129 | 81,195 |
| BuyBoth | 127,506 | 21,356 | 148,862 | 17,200 | 131,662 | 157,367 |
| BuyOriginalOnly | 110,426 | 21,332 | 131,758 | 17,200 | 114,558 | 140,262 |
| BuyActiveOnly | 127,526 | 21,356 | 148,882 | 17,200 | 131,682 | 157,352 |
| BuyNeither | 110,446 | 21,332 | 131,778 | 17,200 | 114,578 | 140,269 |
| Gift | 37,675 | 21,508 | 59,183 | 4,800 | 54,383 | 73,293 |
| PendingWithdrawal | 21,131 | 21,064 | 42,195 | 7,600 | 34,595 | 50,228 |
| LedgerWithdrawal | 19,022 | 21,064 | 40,086 | 7,600 | 32,486 | 45,903 |
| BuybackRelease | 22,022 | 21,064 | 43,086 | 7,600 | 35,486 | 54,496 |
| Svg | 8,881,144 | — | 8,881,144 | — | — | 8,930,622 |
| TokenURI | 17,882,750 | — | 17,885,250 | — | — | 17,985,361 |

Forge gas-report aggregates include successful setup calls. Repeated preparations weight the mint average. The nested SVG call also appears in the SVG row and is already included in tokenURI.

| Function | Calls | Min | Mean | Median | Max |
|---|---:|---:|---:|---:|---:|
| mint | 16 | 184,157 | 229,289 | 235,876 | 262,011 |
| buy | 4 | 131,758 | 140,320 | 140,320 | 148,882 |
| list | 6 | 110,249 | 110,249 | 110,249 | 110,249 |
| svg | 2 | 8,881,144 | 8,881,144 | 8,881,144 | 8,881,144 |

## Deployment

| Contract | Initcode with arguments (bytes) | Remaining of 49,152 | Runtime (bytes) | Remaining of 24,576 |
|---|---:|---:|---:|---:|
| WhatWorldEdition | 37,270 | 11,882 | 15,495 | 9,081 |
| SSTORE2 data | 20,414 | 28,738 | 20,404 | 4,172 |

The sizes command reports 37,142 bytes before four 32-byte ABI words. The data child has a ten-byte loader and a STOP-prefixed payload. The renderer is inherited. No separate renderer transaction is needed.

The isolated creation trace and gas report agree at 7,897,456. The child creation frame accounts for 4,085,439 within that total. Code deposits alone cost 3,099,000 and 4,080,800 respectively at 200 gas/byte. The non-isolated constructor frame costs 7,267,354 with the just-created burner warm. The isolated total reconciles with an additional 2,500 for cold burner access and 627,602 intrinsic (53,000 creation base, 2,330 initcode word charge and 572,272 input gas for 2,004 zero and 35,266 nonzero bytes). Different constructor addresses can shift input cost slightly. The burner must already exist and its deployment is excluded.

## Metadata reads

Static calls have no transaction intrinsic in the table. For ID 1, SVG returned 46,675 bytes and tokenURI returned 83,473 bytes before ABI wrapping. The URI includes a renderer self-call and nested Base64 encoding. Its isolated reading is 2,500 above the secondary run, consistent with cold versus warm self-access. Even the lower reading exceeds the cap by 1,105,534 gas before transaction or consumer overhead. A capped transaction cannot rely on this URI call. Off-chain viewers should use eth_call with sufficient provider gas and response limits (try 25 million gas), or fetch SVG directly if only the image is needed. Provider policies and other plate IDs were not measured.
