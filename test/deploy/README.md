# WWD2 deployment rehearsal

Run from the repository root. These commands simulate locally. They require no signer and send no transactions.

## Reproduce

```sh
forge fmt --check script/Rehearse.s.sol test/deploy/Rehearse.t.sol
forge test --offline --match-path test/deploy/Rehearse.t.sol
forge test --offline --match-path test/deploy/Rehearse.t.sol --match-test test_TwoCreations -vv
```

For the optional fork, set `SEPOLIA_RPC` to a read-only endpoint with historical state. Check the header first because the EVM cannot read the current block's hash with BLOCKHASH.

```sh
(
  set -eu
  test "$(cast block 12410164 --field hash --rpc-url "$SEPOLIA_RPC")" = \
    0xa77b09f78ef52f9c474a420872ad6d5ef99c28edf7688d6d0f12b5c5c06f9886
  forge test --offline --match-path test/deploy/Rehearse.t.sol --match-test test_Smoke \
    --fork-url "$SEPOLIA_RPC" --fork-block-number 12410164 --no-storage-caching -vv
)
```

The smoke test checks the fork's own chain ID and height. Only the standalone local EVM needs a simulated Sepolia ID. All actors and the ETH sink are fixtures created in test code.

## Rehearse with explicit recipients

The actual Ops, artist, infrastructure and IMD burner addresses were not supplied. Obtain all four before using the command below. The burner must already have code at the selected height. Verify its implementation and recipients independently. Receiving ETH proves neither a purchase nor a burn of IMD.

```sh
forge script script/Rehearse.s.sol:Rehearse --offline \
  --fork-url "$SEPOLIA_RPC" --fork-block-number 12410164 \
  --sig 'run(address,address,address,address)' "$OPS" "$ARTIST" "$INFRASTRUCTURE" "$BURNER"
```

## Validation checklist

- Confirm chain 11155111, four nonzero inputs and burner code. The edition constructor also rejects reserved destinations.
- The script creates WhatWorldEdition first. During construction the edition creates its sole child at nonce 1, the SSTORE2 artwork. Check both returned addresses and their code, including the pinned hash of the 20,404-byte STOP-prefixed payload.
- Verify that the NFT itself is both renderer and ledger, all four immutable roles match, and treasury is 0x4e0fA57Bde726079356537E2F34d671E9F41ADbc. There is no owner setup.
- Check WWD2, initial supply 0 of 360, 0.12 ETH mint and 10,000 wei resale increments.
- Preview piece 1, mint, list in escrow and buy for 1 ETH. Check ownership, original broker, unchanged SVG, payments and remaining broker credits after releasing BUYBACK to the test sink.

## Measurements

Forge 1.9.0 with the repository compiler settings passed five deterministic offline tests. The gasleft delta around the external run call including validation was 7,363,619 gas. The smoke test used 26,037,980 gas both offline and on the verified Sepolia fork above (one test passed). These include simulation overhead and exclude fixture setup. They are not transaction receipts.
