# What World — The Perfect Sphere of the Trinity

Proof House Drop 002 · Custom Submission #0 · WWD2 · Sepolia 11155111

## Release boundary

Deployable entry point [WhatWorldEdition](../src/WhatWorldEdition.sol) takes
`constructor(address ops_, address artist_, address infrastructure_, address burner_)`
in that order. All four **remain unsupplied**. Obtain verified Sepolia recipients and an
already deployed payable IMD burner. Zero, the edition, BUYBACK and the art pointer
are invalid role destinations. Burner code is required. Check chain ID separately.
Treasury is fixed at `0x4e0fA57Bde726079356537E2F34d671E9F41ADbc`.
There is no admin, upgrade, pause, recovery or role rotation.

The edition inherits AccountedDrop and PlateRenderer. Both `ledger()` and `renderer()`
return the edition. Construction creates one data child. Supply, ownership, approvals,
listings, broker records and liabilities start empty. Expect zero ETH unless prefunded.
Read `ops()`, `artist()`, `infrastructure()`, `treasury()`, `buybackBurner()`,
`BUYBACK()` and `artPointer()` to verify wiring.

Credit to Proof House's [ArtHouse.sol and ArtifactsPiece.sol](https://github.com/mylesdaughtry/proof-house-contracts)
for the broker ledger and piece model. WWD2 specializes these ideas with one immutable
collection, fixed splits, a direct broker boost, permanent mint attribution, native resale
escrow and on-chain rendering. No external Proof House deployment is called.
Standalone WhatWorldDrop takes injected ledger and renderer dependencies.
Standalone BrokerLedger accepts public funded credits and uses `withdraw()` for broker
funds. These foundations have separate custody and remain under Core tests.
Use the edition ABI for integration.

## Ownership and payments

Anyone can call `mint(address broker)` with exactly 120000000000000000 wei.
It returns the next ID (1–360), assigns it to the caller and writes
`originalBroker(id)` once, including zero. Self-brokering and overlapping roles
are allowed. For both mint and buy, zero means absent. The edition, BUYBACK
bucket key and artwork pointer cannot be brokers.

| Mint recipient | bps | ETH | Payment if named | If broker absent |
|---|---:|---:|---|---|
| Proof House Ops | 500 | 0.006 | push | same |
| IMD buyback | 500 | 0.006 | BUYBACK credit | same |
| Artist | 200 | 0.0024 | push | same |
| Mint broker | 1,500 | 0.018 | broker credit | BUYBACK credit |
| Original broker boost | 2,000 | 0.024 | push | treasury push |
| What World Open Infrastructure | 5,300 | 0.0636 | push | same |
| Total | 10,000 | 0.12 | | |

Owner or approved spender can `list(uint256 id,uint256 price)`. Price in wei must
be positive and divisible by 10,000 (10,000 works, 10,001 reverts). Escrow takes
ownership and records the prior owner as seller. Only that seller can `delist(id)`.
`buy(uint256 id,address broker)` requires the exact listed value. It clears the listing
and transfers to the caller. Token approvals clear on transfer. Transfers to
zero or to the edition revert `InvalidRecipient`, so only `list` puts NFTs in escrow.

For the full allowed price grid, let `units = price / 10,000`, where
`1 <= units <= floor((2^256 - 1) / 10,000)`. Resale shares are computed as
`units × 9,000` to seller, `units × 250` to active broker or BUYBACK,
`units × 200` to artist, and `units × 550` to the mint broker or treasury.
Their sum is `units × 10,000 = price`, with no rounding dust. Division before
multiplication also covers prices above the former `price × 550` overflow
boundary: the last safe `units` for that expression is
`floor((2^256 - 1) / 550 / 10,000)`, and its successor remains valid here.
The full-grid regression exercises those boundaries and the maximum for each
of the four original/active broker combinations.

| Each escrow sale | bps | Payment | Missing broker |
|---|---:|---|---|
| Seller | 9,000 | push | unchanged |
| Buyer's active broker | 250 | broker credit | BUYBACK credit |
| Artist | 200 | push | unchanged |
| Original mint broker | 550 | automatic push | treasury push |
| Total | 10,000 | | |

Broker fallbacks are independent. At 10,000 wei with neither broker the seller gets
9,000, BUYBACK accrues 250, artist gets 200 and treasury gets 550.
Gifts through `transferFrom` or either `safeTransferFrom` pay zero and preserve
attribution. External sale consideration cannot be detected or taxed.

## Custody and callbacks

Every share equals value × bps / 10,000 exactly. Infrastructure and seller receive
the respective remainders. For each completed sale or mint, input equals successful
pushes plus new pending amounts plus ledger credits. Count each role once even when
addresses coincide. At transaction boundaries, in wei,

```text
liabilities = sum(pending[a]) + sum(balances[a])   (include BUYBACK once)
edition ETH = liabilities + forced or prefunded surplus
edition NFT balance = number of open listings
```

Plain ETH sends revert. No surplus sweep exists. Ledger self-calls move no net ETH.
`credit(address)` accepts funded calls only from the locked edition. Ownership,
listing changes and Share events precede payout calls. Pushes request 50,000 gas,
ignore return data and record failures in `pending` with PaymentDeferred. Allow
enough outer gas for every fallback. A caller supplying too little gas can force
deferral; payees then claim with `withdraw()`. A successful call counts as delivery.

| Permissionless entry | Debited in full | Sole destination |
|---|---|---|
| `withdraw()` | pending of caller | caller |
| `withdrawBroker()` | balances of caller except BUYBACK | caller |
| `releaseBuyback()` by anyone | balances of BUYBACK | immutable burner |

Empty claims revert. Claims clear before sending with available gas. Failure reverts
the debit. Contracts unable to initiate a claim or receive ETH can strand funds forever.
Mint, list, delist, buy and all three claims share a lock. ERC-721 approvals and
transfers remain callable under normal authorization during callbacks. A recipient
can move its NFT before settlement returns. Safe transfers check the receiver hook
after transfer and revert on rejection. Mint and buy omit that hook.

**Burn evidence required.** Code length and successful ETH delivery prove only
that the burner existed at construction and accepted payment respectively. Verify
its implementation, any upgrade controls, canonical Sepolia IMD token and swap
route. Reconcile released wei to swap receipts, IMD acquired and token burn events
with the disposal address's balance increase. The referenced upstream burner sends
IMD to the dead address; that does **not** reduce ERC-20 `totalSupply()`. Test
fixtures only accept ETH. The referenced burner also calls its separate house's
`owner()` in `burnEth`; the edition has no `owner()`, so naming this edition as
that house strands released ETH. See the [burner preflight](RELEASE.md).

## Art and reads

[Drop reference](https://pds.ein.place/drop/what-world-002/) and
[Plate 001 source](https://pds.ein.place/drop/what-world-002/what-world-001.svg)
are credited in the [packing notes](../tools/art/README.md) with the local input pin.
The renderer reuses 893 field shapes in 13 fills packed into 9,865 bytes.
It reconstructs the composition from a shared template, plate labels and an integer
orthographic globe tilted 22°, advancing one degree per ID from zero. Expect different
path encoding, rounded geometry and possible font variation from the source SVG.
There are no scripts or external references.

The constructor checks the SSTORE2 child's code hash over STOP, template and field.
Runtime / initcode limits are 24,576 / 49,152 bytes. The child uses 20,404 / 20,414.
Edition uses 15,472 runtime bytes and 37,247 initcode bytes including 128
constructor argument bytes in the verified offline build.

Read `name()`, `symbol()`, `MAX_SUPPLY()`, `PRICE()`, `PRICE_UNIT()` and
`totalSupply()`. Preview `svg(uint256)` for IDs 1–360 even before mint.
`ownerOf(uint256)` and `tokenURI(uint256)` require a minted ID. URI returns Base64
JSON containing a Base64 SVG image. Read `listings(id)` for (seller, price) when
the edition owns the token. Zero seller means unlisted. Check supply before interpreting
a zero original broker. `balanceOf(address)` counts NFTs. `balances(address)` and
`pending(address)` report separate wei claims. See [viewer selectors](VIEWER.md)
and the [verification record](../README.md) for gas and release constraints.
