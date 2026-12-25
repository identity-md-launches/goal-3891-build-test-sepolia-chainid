# WWD2 release handoff

State: **not deployed**. This is an offline package for one `WhatWorldEdition` on Sepolia (11155111).
Four constructor inputs are missing and no burner has been verified, so it cannot be deployed yet.
Nothing in this repository signs or broadcasts.

## Files

| File | Content |
|---|---|
| `release/WhatWorldEdition.abi.json` | ABI of the edition |
| `release/WhatWorldEdition.creation.hex` | Creation code, 37,119 bytes, **without** constructor arguments |
| `release/manifest.json` | Compiler, settings, source digests, code digests, the two creations. Unknown values are `null` |
| `tools/release/export.mjs` | Exporter, checker, unsigned request builder and runtime verifier |

Three different byte strings are easy to confuse:

- **Creation code** runs once in the deployment transaction. Append the four ABI-encoded arguments (128 bytes) to get the 37,247-byte initcode.
- **Runtime template** (15,472 bytes) is compiler output whose immutable slots are zero. It never exists on chain. The manifest gives its digest and slot offsets.
- **Deployed runtime** is the template with the slots filled, including the edition and artwork addresses. Its hash is unknown until deployment and is not the template's hash.

## Rebuild and check

Needs Node 20 or later, Forge 1.9.0 and an installed solc 0.8.26. The checks use no network.

```sh
node tools/release/export.mjs --check             # fresh build in a temporary directory, writes nothing here
node --test test/release/export.test.mjs          # missing or bad inputs, mismatches, local execution
forge test --offline --match-path test/release/Release.t.sol
```

`--check` exits 0 on a match, 1 on a mismatch or failed build, 2 on bad arguments or inputs. After an intended
source change, run `node tools/release/export.mjs` without a mode, review the diff, then run `--check`.
The release directory must hold exactly these three files. Keep deployment records elsewhere, because
the manifest describes the build and always says `not_deployed`.

## Inputs still needed

Constructor order is `ops_, artist_, infrastructure_, burner_`. Each must come from its owner, in EIP-55 form.
Do not infer one from a website, a mainnet deployment or a test fixture.

| Input | Requirement |
|---|---|
| Ops, artist, infrastructure | Confirmed by the recipient. Must accept ETH and be able to call `withdraw()` |
| Burner | Existing Sepolia contract that passes the preflight below |

Treasury is the `SEPOLIA_TREASURY` constant `0x4e0fA57Bde726079356537E2F34d671E9F41ADbc`, not an input.
All are immutable. The edition has no admin, so a wrong value can only be fixed by deploying another edition.

## Burner preflight (required before wiring)

The reference is upstream
[`ImdBuybackBurner.sol`](https://github.com/mylesdaughtry/proof-house-contracts/blob/main/src/ImdBuybackBurner.sol)
(git blob `66f258a65f6dc30934b4fb715dcf3add3ce42804`, read 2026-12-25).

**The edition cannot be the burner's `house`.** `burnEth` starts with `msg.sender == house.owner()`, for every
caller. The edition has no `owner()`, so the call would revert. The public fallback after 60 idle days evaluates
the same line first, so it reverts too. That burner has no other ETH exit: ETH released to it would stay there forever.

Upstream documents a burner on Ethereum mainnet only. A mainnet address is not a Sepolia burner.
If none exists on Sepolia, stop. Deploying a burner, house, token or pool is outside this handoff.

Record evidence for each item, at one pinned Sepolia block:

1. **Authenticity.** The Proof House or IMD team confirms the address. Its code matches reviewed source built with known settings, immutables included. It is not an upgradeable proxy, or its upgrade control is accepted in writing.
2. **Independent house.** `house()` is a contract other than the edition. `owner()` returns successfully with a known curator who agrees to run swaps. Review who can transfer or renounce that ownership and whether `owner()` could ever revert.
3. **Token and pool.** `imd()` is the canonical Sepolia IMD. `poolManager()` is the official Sepolia Uniswap v4 PoolManager. `poolFee()`, `poolTickSpacing()` and `poolHooks()` identify an initialized ETH/IMD pool with ETH as currency0. Review any hook.
4. **Liquidity.** Active liquidity can absorb expected releases (0.006 ETH per brokered mint, 0.024 ETH without a broker) at an acceptable price.
5. **Pinned-fork swap proof.** On a fork at that block, with the real contracts and no mocks: release ETH from a locally created edition to the burner, then call `burnEth` as the house owner with a nonzero minimum and a deadline. Require `Burned`, burner ETH down by `ethIn` and the dead address's IMD up by `imdOut`. Also show that an excessive minimum reverts and spends nothing.

Tests here use a contract that only receives ETH. **An ETH receipt is not evidence of a purchase or a burn.**
The edition constructor checks only that the burner has code.

## Deploy with a wallet

Do this only when all four inputs are confirmed and the preflight is recorded. First run the checks above from
a clean checkout of the reviewed commit. Create `inputs.json` outside the repository, replacing every `null`:

```json
{ "ops": null, "artist": null, "infrastructure": null, "burner": null }
```

1. **Build the unsigned request.** This rechecks the release first, and refuses missing, unchecksummed, zero, precompile, dead or BUYBACK addresses. It cannot check ownership or on-chain code.

   ```sh
   node tools/release/export.mjs --prepare inputs.json > request.json
   DATA=$(node -p 'JSON.parse(require("fs").readFileSync("request.json")).data')
   ```

   Have a second person compare `constructorInputs` in `request.json` with the confirmed addresses.

2. **Rehearse on a fork.** Take a recent block and use the [rehearsal script](../test/deploy/README.md) with the same four inputs. It sends nothing.

3. **Check chain and signer.** Set `RPC` to a Sepolia endpoint and `DEPLOYER` to the signing account.

   ```sh
   test "$(cast chain-id --rpc-url "$RPC")" = 11155111
   cast code "$BURNER" --rpc-url "$RPC"            # must not be 0x
   NONCE=$(cast nonce "$DEPLOYER" --rpc-url "$RPC")
   cast compute-address "$DEPLOYER" --nonce "$NONCE"   # expected edition address
   cast estimate --from "$DEPLOYER" --rpc-url "$RPC" --create "$DATA"
   ```

   Local measurement was about 7.9M gas ([gas report](../reports/gas.md)). Use the live estimate plus a margin, below 16,777,216.

4. **Sign in the wallet.** The hardware-wallet form is below. `--browser` replaces `--ledger` for a browser wallet. Never put a private key in the command, an environment file or this repository.

   ```sh
   cast send --ledger --from "$DEPLOYER" --chain 11155111 --nonce "$NONCE" --rpc-url "$RPC" --create "$DATA"
   ```

   Confirm in the wallet: Sepolia, contract creation (no recipient), zero value, the expected nonce. This command
   signs **and broadcasts**. If the nonce, inputs or source changed since step 1, discard the request and start again.

## Verify the deployment

One transaction makes two contracts: the edition, then its SSTORE2 artwork child from the edition's constructor.

```sh
cast receipt "$TX" --rpc-url "$RPC"                          # status 1, contractAddress as computed
cast code "$EDITION" --rpc-url "$RPC" > runtime.hex
node tools/release/export.mjs --verify-runtime runtime.hex --inputs inputs.json --edition "$EDITION"
cast nonce "$EDITION" --rpc-url "$RPC"                       # 2: exactly one child was created
POINTER=$(cast call "$EDITION" 'artPointer()(address)' --rpc-url "$RPC")
cast compute-address "$EDITION" --nonce 1                    # must equal POINTER
cast nonce "$POINTER" --rpc-url "$RPC"                       # 1
cast code "$POINTER" --rpc-url "$RPC" | cast keccak          # creations[1].expectedRuntime.keccak256
```

`--verify-runtime` compares every byte, so it proves all eight immutables, including the four inputs in order.
The child has 20,404 bytes starting with `00`. Then read `totalSupply()` (0), `MAX_SUPPLY()` (360),
`PRICE()` (120000000000000000) and `symbol()` (WWD2), and view `svg(1)`.

## Receipts to collect

Keep each as separate evidence, with transaction hash, block number and hash, status and gas used. The manifest
shows the fields as `null`.

| Evidence | What it must show |
|---|---|
| Deployment | Created edition address, plus the checks above |
| Release | Edition `releaseBuyback()`: `BuybackReleased(caller, buybackBurner, amount)` and burner ETH up by `amount`. Proves delivery only |
| Swap | Burner `burnEth(...)` by the curator: PoolManager `Swap` and burner `Burned(ethIn, imdOut, ...)` for the intended pool |
| Disposal | IMD `Transfer` of `imdOut` to `0x000000000000000000000000000000000000dEaD` and the matching balance increase |

Upstream swaps and disposes in the same `burnEth` transaction, so those two rows may cite one hash, but check
both effects. IMD held by the burner is disposed of separately by `burnImd()`, with `ImdBurned(amount)`.
Upstream sends IMD to the dead address and does not reduce `totalSupply()`. Reconcile released wei with the sum of `ethIn`
and the burner's remaining ETH. Other senders can also fund the burner.

## What has been shown

| Claim | Evidence |
|---|---|
| Files match the source | Fresh offline build, `--check` |
| Creation code makes the edition and one child, and the runtime equals the filled template | Local EVM with fixture addresses |
| Real recipients, burner, swap, disposal, deployment | **None yet** |
