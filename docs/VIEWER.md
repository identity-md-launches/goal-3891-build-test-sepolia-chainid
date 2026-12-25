# WWD2 static Sepolia viewer: interface specification

What the release's static website reads from `WhatWorldEdition` (Proof House Drop 002 Custom Submission #0,
*What World — The Perfect Sphere of the Trinity*) and how it shows it. The read path is exercised by
`test/viewer/Viewer.t.sol`. Everything here comes from **local Foundry simulation**. No contract has been
broadcast, no address exists yet, and no live RPC or browser behaviour has been tested.

## 1. Release configuration

| Setting | Rule |
|---|---|
| `contractAddress` | **Required.** The actual released `WhatWorldEdition` address. There is no default or placeholder. Without a well-formed 20-byte address the site shows "Release address not configured" and makes no calls. |
| `rpcUrl` | A public Sepolia JSON-RPC endpoint chosen at release. Verify browser CORS and response size. A 30M `eth_call` budget is needed for full `tokenURI` metadata; a provider capped at 16,777,216 gas can serve the verified `svg` fallback. |
| chain | Fixed: `11155111` (`0xaa36a7`). |

The viewer is read-only. It uses `eth_chainId`, `eth_blockNumber`, `eth_getCode` and `eth_call` (and optionally
`eth_getLogs`). It never calls `eth_requestAccounts`, never asks for a signature and never sends a transaction.
It loads no external art, fonts, scripts or images: plates come only from the contract.

## 2. ABI

All functions are `view`/`pure` and are called with `eth_call`. Selectors are asserted in
`test_DocumentedAbiSelectorsAndReturnTypes`.

| Signature | Selector | Returns | Notes |
|---|---|---|---|
| `name()` | `0x06fdde03` | `string` | `What World — The Perfect Sphere of the Trinity` (UTF-8, em dash) |
| `symbol()` | `0x95d89b41` | `string` | `WWD2` |
| `MAX_SUPPLY()` | `0x32cb6b0c` | `uint256` | 360 |
| `PRICE()` | `0x8d859f3e` | `uint256` | wei, `120000000000000000` (0.12 ETH) |
| `totalSupply()` | `0x18160ddd` | `uint256` | minted IDs are exactly `1..totalSupply` (no burn) |
| `svg(uint256)` | `0x44b285db` | `string` | any ID 1..360, minted or not |
| `tokenURI(uint256)` | `0xc87b56dd` | `string` | minted only |
| `ownerOf(uint256)` | `0x6352211e` | `address` | minted only; the contract itself while listed |
| `originalBroker(uint256)` | `0x50971a5b` | `address` | written once at mint; zero = none named |
| `listings(uint256)` | `0xde74e57b` | `(address seller, uint256 price)` | zero seller = not listed |
| `supportsInterface(bytes4)` | `0x01ffc9a7` | `bool` | `true` for `0x80ac58cd` and `0x5b5e139f` |

Optional reads (compiled getters; selectors from `cast sig`): `balances(address)` `0x27e235e3` (broker ledger
credit, wei), `pending(address)` `0x5eebea20` (refused push payments, wei). These are different buckets; do not
add them under one label.

Errors (the four bytes at the start of revert data, followed by the 32-byte ID):

| Error | Selector | Raised by |
|---|---|---|
| `InvalidPlate(uint256)` | `0x55fd815f` | `svg` with ID 0 or above 360 |
| `NonexistentToken(uint256)` | `0x2f4163e7` | `tokenURI`, `ownerOf` for any unminted or invalid ID |

`originalBroker` and `listings` do **not** revert for unminted IDs; they return zeros. Never read those zeros as
"minted without a broker". A failed or empty getter response is unknown, not zero.

Optional history (`eth_getLogs`, filtered by the contract address; topic0 from `cast sig-event`):

| Event | topic0 |
|---|---|
| `Minted(uint256 indexed id, address indexed minter, address indexed originalBroker)` | `0x5758c4c0a4d007ca9768a0a574eedc39af88c4423f4ad0f8895b1b8fd1e76133` |
| `Listed(uint256 indexed id, address indexed seller, uint256 price)` | `0x50955776c5778c3b7d968d86d8c51fb6b29a7a74c20866b533268e209fc08343` |
| `Delisted(uint256 indexed id, address indexed seller)` | `0x8e51b30707579d5dafbd56c2b27a7d382dd32fce8afa83687e99daf0ee47f8af` |
| `Sold(uint256 indexed id, address indexed seller, address indexed buyer, uint256 price, address broker)` | `0xc3de1a0f458d43f83c7f4eccaa5e45519fc5153d39b014d7df96992a5bcc82bd` |

A resale (buyer's) broker exists only per sale, in `Sold.broker`. There is no current-value getter for it.

### Decoding

1. **Words.** Return data is hex in 32-byte words. `uint256`: parse as `BigInt` (never `Number` for wei).
   `address`: last 20 bytes of the word. `bool`: the word is 0 or 1.
2. **`string`.** Word 0 is the offset (`0x20`), the word at the offset is the byte length `n`, then `n` bytes
   padded to 32. Check `offset + 32 + n` fits in the response, take exactly `n` bytes and decode with
   `new TextDecoder("utf-8", {fatal: true})`.
3. **`listings`.** Two words: seller, price.
4. **`tokenURI`.** Require the prefix `data:application/json;base64,`. Base64-decode to **bytes**, then UTF-8
   decode (plain `atob` output is not UTF-8 text and corrupts the em dash), then `JSON.parse`.
5. **`image`.** Require the prefix `data:image/svg+xml;base64,`. For valid full metadata, its decoded bytes equal
   `svg(id)` exactly. If decoding or validation fails, mark metadata unavailable and request `svg(id)` at the same
   block; never infer mint status from that failure.
6. **Preview URI.** `svg(id)` bytes → base64 (encode in chunks; do not spread 47k bytes into one call) →
   `data:image/svg+xml;base64,…`.

Metadata JSON has exactly the keys `name`, `description`, `attributes`, `image`:

```json
{"name":"What World — The Perfect Sphere of the Trinity #61",
 "description":"Proof House Drop 002 Custom Submission #0. Meridian plate 61 of 360, rendered fully on-chain.",
 "attributes":[{"trait_type":"Meridian","value":61},
               {"trait_type":"Original Broker","value":"0x…40 lower-case hex digits"}],
 "image":"data:image/svg+xml;base64,…"}
```

Owner and listing are not in the metadata; it is the same before and after transfer, listing and resale.

## 3. ID and degree

`id` is the token and piece number, 1..360. `degree = id - 1` is the plate's meridian, 0..359. The metadata
trait called `Meridian` holds the **ID**, not the degree. Label them separately: "Piece 061 / 360" and
"Meridian 060°".

`lune = floor(((degree + 60) % 360) / 120)`:

| Lune | Name | Degrees | IDs |
|---|---|---|---|
| 0 | Turtle | 300..359 and 0..59 | 301..360 and 1..60 |
| 1 | Hat | 60..179 | 61..180 |
| 2 | Spook | 180..299 | 181..300 |

## 4. Loading, chain check and failures

Order: validate configuration → `eth_chainId == 0xaa36a7` → `eth_blockNumber` (block `B`) → `eth_getCode` at
`B` → `name`, `symbol`, `MAX_SUPPLY`, `PRICE`, `supportsInterface` at `B` → `totalSupply` at `B` → details at
`B`. Pass the explicit hex block number `B` as the second parameter to every `eth_getCode`/`eth_call`, including
`tokenURI`, `svg`, `ownerOf`, `originalBroker`, `listings` and retries. Do not retry at `latest` or mix blocks
within a refresh. Optional history uses `toBlock: B`. Verify the expected name, symbol, 360 supply cap, 0.12 ETH
price and ERC-721/ERC-721 Metadata interfaces before any token reads. The page shows "as of block B".

A **successful**, well-formed `totalSupply()` in 0..360 at `B` establishes mint status for IDs 1..360:
`id <= supply` is minted and `id > supply` is unminted. `tokenURI` is only a metadata read. Failure, revert,
empty data, malformed URI or a provider gas cap cannot change confirmed mint status. If the supply read fails
or returns empty, malformed or out-of-range data, status is **unknown**; retain stale data with its old block
label or show a neutral loading/error state and Retry.
Never render unknown as unminted. On an unexpected `NonexistentToken` for an ID confirmed minted at `B`, treat
the refresh as inconsistent and retry all state at one new block; do not relabel it unminted.

For a confirmed minted piece, request `tokenURI(id)` with 30M forwarded gas where the provider allows it.
If the call or metadata decoding fails, request `svg(id)` with 16,777,216 gas at the same `B`. When that
succeeds, render the plate with a visible **METADATA UNAVAILABLE** label and Retry. Keep the separately
confirmed minted label and independently successful owner, escrow and original-broker reads. Do not fabricate
metadata attributes, description or an `image` JSON field from the SVG or ID. Deterministic piece, degree and
lune navigation labels remain ordinary UI labels, not claimed metadata traits. If `svg` also fails, show an
image unavailable state and Retry; do not replace it with an unminted preview.

| State | Detection | Behaviour |
|---|---|---|
| Wrong chain | successful `eth_chainId` differs | Stop. "This RPC is not Sepolia (11155111)." Show no token data. |
| Missing contract | successful `eth_getCode` at `B` returns `0x` | Stop. "No contract at the configured address on Sepolia." |
| Wrong contract | successful, decoded identity differs from WWD2 | Stop. "Address is not the WWD2 edition." Make no token reads. |
| Identity unavailable | chain, code or identity read fails or returns empty/malformed data | Stop token reads, show identity unknown and Retry at `B`; do not present a mismatched or unminted identity. |
| Network or supply error | fetch failure, timeout, HTTP error, JSON-RPC error, empty or malformed data | "Could not read Sepolia state", with Retry at `B`. Never render this as unminted, empty or zero. Previously shown data stays, marked "stale, as of block B". |
| Stale response | response belongs to an older request generation, address or block | Discard. Keep a counter per refresh and per detail view, abort superseded fetches with `AbortController`, and compare the counter, address and block before every DOM write. A new `totalSupply` lower than the last (lagging node or reorg) is not applied without a refresh at a newer block. |
| Invalid token | input is not an integer 1..360 | Reject locally: "Enter a piece number from 1 to 360." Make no call. If `InvalidPlate` still comes back, show the same text. |
| Unminted token | successful `totalSupply` at `B` and `id > supply` | On-chain preview marked **UNMINTED PREVIEW**; no owner, broker, listing or token link. `NonexistentToken` alone is not sufficient. |
| Metadata unavailable | minted at `B`, full metadata fails, `svg` succeeds | Show plate and **METADATA UNAVAILABLE**, with Retry. Mint status remains confirmed; display only independently read state. |
| Listing read fails | minted at `B`, `listings(id)` fails or returns empty/malformed data | Show "Listing unknown", not "Not listed" or price zero. Owner, escrow seller/price and original broker have separate read states. |
| Empty collection | successful `totalSupply == 0` | "No pieces minted yet (0 / 360)." The gallery still offers all 360 previews, each marked unminted. |
| Sold out | `totalSupply == 360` | "360 / 360 minted." |

## 5. Gallery

- Static files only (HTML, CSS, JS). No wallet library.
- CSS grid, `grid-template-columns: repeat(auto-fill, minmax(min(100%, 220px), 1fr))`; plate boxes use
  `aspect-ratio: 4 / 5` (the SVG is 1000×1250) to avoid layout shift.
- Navigation: 30 pages of 12, first/previous/next/last buttons, a labelled number input (min 1, max 360) with a
  Go button, and lune filters. Deep link `#/piece/<id>`. Controls are real buttons and links, fully keyboard
  usable, with visible focus; current page uses `aria-current="page"`; load and error text uses
  `aria-live="polite"`; moving to a detail view moves focus to its heading.
- Plates are rendered **only** as inert `<img src="data:image/svg+xml;base64,…">` after checking the exact
  data-URI prefix and base64 bytes. Never inline SVG, use `innerHTML`, `<object>` or `<iframe>`, or let an RPC
  string choose an arbitrary URL. `alt` = `Piece 061 of 360, meridian 60 degrees, Hat lune` (plus
  `, unminted preview` or `, metadata unavailable` as applicable). Set all visible text with `textContent`.
- Confirmed minted: use validated `tokenURI(id).image`, falling back to `svg(id)` and the HTML badge
  **METADATA UNAVAILABLE** when full metadata fails. Unminted: use `svg(id)` with a visible HTML badge
  **UNMINTED PREVIEW**. The SVG itself does not say whether a piece is minted, so badges are outside it.
  Preview cards (including unminted or status-unknown previews) have no owner, broker or token link.
  A minted detail view may show those fields only from separate successful reads at `B`.
- All chain strings go to the DOM with `textContent`. Build links only from validated values.
- Fetch lazily (`IntersectionObserver`), at most 2 concurrent `svg`/`tokenURI` calls, back off on HTTP 429.
  `svg(id)` is immutable, so cache it by `(chain, contract, id)`; re-read owner, listing and supply.
  Never fetch all 360 on page load.

### Labels

| Value | Label |
|---|---|
| successful `originalBroker` non-zero for minted ID | "Original broker (recorded at mint, earns 5.5% of every resale)" |
| successful `originalBroker` zero for minted ID | "No original broker — the 5.5% resale share goes to the project treasury" |
| failed `originalBroker` read | "Original broker unknown"; never interpret as zero |
| successful `listings.seller` non-zero | "Listed: held in contract escrow" + "Seller <seller>" + "Price <ETH>". Keep `ownerOf` as contract escrow owner, separate from the seller and price. |
| successful `listings.seller` zero | "Not listed"; show "Owner <ownerOf>" only after a separate successful owner read |
| failed `listings` or `ownerOf` read | "Listing unknown" or "Owner unknown" respectively; no zero-valued claim or link |
| `Sold.broker` (history) | "Resale broker for this sale (2.5% ledger credit)"; zero: "No resale broker — 2.5% to IMD Buyback & Burn" |

Economics, if explained on the page (bps of 10,000): mint Ops 500, Buyback 500, artist 200, broker ledger 1,500,
direct original broker 2,000, infrastructure 5,300; without a broker 1,500 goes to Buyback and 2,000 to treasury.
Resale seller 9,000, buyer's broker ledger 250, artist 200, original broker 550; a missing resale broker routes
to Buyback, a missing original broker to treasury. Plain transfers pay nothing.

### Explorer links (`rel="noopener noreferrer"`)

- Contract: `https://sepolia.etherscan.io/address/<contract>`
- Token (minted only): `https://sepolia.etherscan.io/nft/<contract>/<id>`
- Owner, seller, broker (non-zero only): `https://sepolia.etherscan.io/address/<address>`
- Transaction: `https://sepolia.etherscan.io/tx/<hash>`

## 6. Example outputs and sizes

`svg(id)` does not depend on the deployment address or deployer, so these should match the released contract if
it is built from the same source and settings. Verify one at release time (WebCrypto `SHA-256`).

| ID | SVG bytes | sha256 | keccak256 |
|---|---|---|---|
| 1 | 46,675 | `0x1405d444736442ee21c2ef35e7cb7efa1ceb9fdddb7087b7c0444a77d225a0e8` | `0x1ab4a65a582bbe610ca1b15e3a696ef626cfdafbb4e929caa68c3797e2537d7c` |
| 61 | 46,443 | `0xd3f17e75d02a37de9f05cf1c45e6019e4d44c0bb6dd34168ead2b970a1202c1e` | `0x13d6d1da5a28f8f204fdbd3b5bb010b3eba73607091902c63d66812ba4b23613` |
| 181 | 46,457 | `0xc281102f93532f47c322ae99879132731d2c6f8cfc6d5a48b27d0760de79ce32` | `0x125c67a9dba817850e34b06640ffb1c8fdf55ad81b903c9df0b3490221776005` |
| 360 | 46,845 | `0x8105fa01be9b5ab329e1cc637deef4a4ff7dcc93b2f393c89114d3cbfe1ecd95` | `0xb79433bd70df8865944b975134450407e94470105a4292fdc6bea8020c9bc9c1` |

- `tokenURI(1)` minted with no broker: 83,473 characters,
  sha256 `0x75725abd255ddca77f106c47893d513082de2399a0eb33b572ef02f52ceaf075`.
- All-360 manifest, `keccak256(sha256(svg(1)) ‖ … ‖ sha256(svg(360)))`:
  `0xabd6e79cbfc244ae41be44fdcfc3c48776cfee7c9ed4e056bb90d31e160bca5e`.

| Payload | Measured |
|---|---|
| SVG, all 360 | 46,443 to 47,009 bytes |
| `svg(1)` ABI return | 46,752 bytes (about 94 KB as hex in JSON-RPC) |
| `tokenURI(1)` ABI return | 83,552 bytes (about 167 KB as hex) |
| `svg(1)` call gas | about 8.9M |
| `tokenURI(1)` call gas | about 17.9M |
| One gallery page of 12 | about 1.1 MB (previews) to 2.0 MB (minted) of RPC response |

`MetadataFallback.t.sol` also measures minted IDs 1, 61, 181, 360 with explicit forwarded budgets.
Their `svg` calls succeed at 16,777,216 gas (caller-inclusive measured 8.85M–8.91M); their `tokenURI`
calls exhaust that budget and succeed at 30M (caller-inclusive measured 17.95M–18.49M). Decoded images
match the corresponding `svg` bytes. At supply 1, `svg(2)` succeeds while `tokenURI(2)` returns
`NonexistentToken(2)`. These are **local Foundry simulations**, not public RPC or browser results.
The provider's gas cap, response-size limit and browser CORS remain unverified.

## 7. Test coverage

`forge test --offline --match-path test/viewer/Viewer.t.sol` (18 tests; fuzz seed `0x2002`, 512 runs):

- IDs 1..360 in six batches: identical output from two deployments, element and attribute allow-list
  (`MarkupCheck.sol`: no script, `foreignObject`, `image`, `href`, event handler, entity, declaration or URL
  other than the namespace and `url(#id)`), title and hand rotation matching ID, degree and lune.
- One sweep: 360 distinct documents, 360 distinct globe drawings, pinned manifest.
- Lune boundaries 60/61, 180/181, 300/301 and the 360/1 wrap.
- Invalid IDs (fixed and fuzzed) with exact revert data; empty collection; unminted preview.
- At full supply, IDs 1, 60, 61, 180, 181, 300, 301, 360 with and without broker: decoded JSON and embedded SVG
  against `svg(id)`.
- Owner, listing, original broker and unchanged metadata through transfer, list, delist and resale.

`forge test --offline --match-path test/viewer/MetadataFallback.t.sol` (2 deterministic tests):

- Actual edition minted through piece 360; IDs 1, 61, 181 and 360 each prove capped `svg` success,
  capped `tokenURI` gas failure, 30M `tokenURI` success and exact decoded image equality.
- With supply 1, piece 2 has a capped `svg` preview and exact `NonexistentToken(2)` metadata revert.
- Each budget is passed to the callee by low-level `staticcall{gas: …}` with a checked caller reserve above
  EIP-150's 63/64 threshold; caller gas consumption is logged separately from the forwarded limit.

Not covered: JavaScript, browser rendering, accessibility tooling, a live RPC, a deployed address, event log
queries. Plate text uses system font stacks, so glyph rendering differs by device while the bytes do not.

## 8. Order for the website

1. Input required before publishing: the released Sepolia address (and, if wanted for history, its deployment
   block). Choose the RPC URL. If the address is missing, do not publish a stand-in.
2. Build the static site to sections 2 to 5, with no build-time art: no downloaded or pre-rendered plates.
3. Browser mock acceptance: wrong chain, missing code, identity mismatch, supply 0 and 360, failed/empty supply,
   malformed or empty `eth_call` data, out-of-order replies, retry pinned to `B`, invalid IDs 0 and 361,
   minted `tokenURI` gas-cap failure with successful `svg` fallback, invalid metadata/image, both calls failing,
   unminted preview, failed listing/owner/original-broker reads and separately confirmed escrow seller/price.
   Verify stale replies cannot replace newer state, and previews have no owner, broker or token links.
4. Browser/provider acceptance: exercise 16,777,216 and 30M `eth_call` caps; roughly 94 KB SVG and 167 KB
   metadata hex payloads plus JSON-RPC overhead; response-size limits, HTTP 429, CORS allow/deny and provider
   errors. Check inert `<img>` data-URI rendering, safe text labels, visible fallback and Retry, keyboard-only
   navigation of 1..360, 320 px width without horizontal scroll, no requests except the RPC and site, and no
   wallet prompt. These checks belong to the later website work and have not yet run.
5. After deployment: use the actual Sepolia address and public RPC; confirm `eth_chainId`, code and identity at
   one block, compare `svg(1)`'s SHA-256 with section 6, test both gas budgets and all four sample IDs on the
   chosen provider, inspect response size/CORS in a browser, and check explorer links. No live input exists yet.
