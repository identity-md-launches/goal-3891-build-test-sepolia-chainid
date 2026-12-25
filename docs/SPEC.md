# What World — The Perfect Sphere of the Trinity (WWD2) — Contract Specification

Proof House Drop 002, Custom Submission #0. 360 pieces, ERC-721, Sepolia (chainId 11155111).
This document is the specification of `src/BrokerLedger.sol`, `src/WhatWorldDrop.sol` and
`src/interfaces/IPlateRenderer.sol`. Where code and this document disagree, this document states the intent.

## 0. Global rules

| Rule | Meaning |
|---|---|
| No admin | No owner, role, setter, pause, upgrade, proxy or self-destruct in any contract. |
| Immutables | Every outside address is a constructor argument stored as `immutable`; zero is rejected (`ZeroAddress`). |
| Pure constructors | Constructors call no contract (they only check for zero and store). |
| Libraries | Every library function is `internal` (no linked libraries). |
| Exact bps | Every split is in integer basis points over `BPS = 10_000`; shares sum to exactly 10,000 bps of `msg.value`. |
| Dust-free | Mint price (0.12 ether) and every resale price are multiples of 10,000 wei, so every share is exact. The last share (infrastructure at mint, seller at resale) is computed as the remainder, so the sum always equals `msg.value`. |
| CEI | All storage writes (ownership, supply, originalBroker, listings) and all `Share` events happen before any external call. The only write after a call is the `pending` fallback of a refused push. |
| Reentrancy | `mint`, `list`, `delist`, `buy`, `withdraw` (drop) and `withdraw`, `releaseBuyback` (ledger) are `nonReentrant` (one lock per contract). |
| Push with fallback | Each push forwards `PUSH_GAS = 50_000` gas and copies no return data. If the recipient refuses (reverts, runs out of gas), the amount is added to `pending[recipient]` and `PaymentDeferred` is emitted. No recipient can block a mint or a sale. |
| Balance invariant | `WhatWorldDrop`: `address(this).balance == Σ pending[*]`. `BrokerLedger`: `address(this).balance == Σ balances[*]` (apart from ETH force-sent by `selfdestruct`/coinbase, which neither contract can stop). |
| Plain ETH | Neither contract has `receive`/`fallback`; plain ETH sends revert. |

Toolchain: solc 0.8.26, EVM cancun, optimizer 200 runs, `bytecode_hash = "none"`, `cbor_metadata = false`, no via-IR.

## 1. `IPlateRenderer` (`src/interfaces/IPlateRenderer.sol`)

```solidity
function svg(uint256 pieceId) external view returns (string memory);
```
Returns the complete SVG document for piece `pieceId` (1..360). A later wave implements it
(deterministic 360-meridian plate stored with SSTORE2, no scripts, no external references).
Tests use `test/mocks/Mocks.sol:MockRenderer`.

## 2. `BrokerLedger` (`src/BrokerLedger.sol`)

Pull-payment ledger for broker credits and the IMD Buyback & Burn bucket. Implements `IBrokerLedger`.

### Constructor
`constructor(address buybackBurner)`: reverts `ZeroAddress` if zero.

### Constants / immutables / storage
| Name | Value |
|---|---|
| `BUYBACK` (constant address) | `address(uint160(uint256(keccak256("whatworld.drop002.ledger.BUYBACK"))))`, the bucket key of IMD Buyback & Burn. It is a hash with no known private key, so only `releaseBuyback()` can move it. Shared with the drop through `src/libraries/LedgerBuckets.sol`. |
| `buybackBurner` (immutable) | Receives the BUYBACK bucket. |
| `balances(address) → uint256` | Withdrawable wei per party (BUYBACK included). |

### Functions
| Function | Behaviour |
|---|---|
| `credit(address party) payable` | Anyone may call. Reverts `ZeroAddress` if `party == 0`, `ZeroAmount` if `msg.value == 0`. `balances[party] += msg.value`; emits `Credited(msg.sender, party, msg.value)`. |
| `withdraw()` | nonReentrant. Reverts `NothingToWithdraw` if the caller's balance is 0. Zeroes the balance, emits `Withdrawn`, then sends it with all gas; reverts `TransferFailed` if the send fails (the balance is restored by the revert). |
| `releaseBuyback()` | nonReentrant, open to anyone. Reverts `NothingToWithdraw` if `balances[BUYBACK] == 0`. Zeroes it, emits `BuybackReleased(msg.sender, buybackBurner, amount)`, then sends the amount to `buybackBurner`; reverts `TransferFailed` on failure. |

### Events
`Credited(address indexed from, address indexed party, uint256 amount)`,
`Withdrawn(address indexed party, uint256 amount)`,
`BuybackReleased(address indexed caller, address indexed buybackBurner, uint256 amount)`.

### Errors
`ZeroAddress()`, `ZeroAmount()`, `NothingToWithdraw()`, `TransferFailed()`, `Reentrancy()`.

## 3. `WhatWorldDrop` (`src/WhatWorldDrop.sol`)

ERC-721 with metadata (ERC-165 ids `0x01ffc9a7`, `0x80ac58cd`, `0x5b5e139f`), plus a built-in resale escrow.

### Constructor
`constructor(address ledger, address renderer, address ops, address artist, address infrastructure, address treasury)`.
Each is stored as an immutable; any zero argument reverts `ZeroAddress`. The Sepolia test treasury
named by the goal is `0x4e0fA57Bde726079356537E2F34d671E9F41ADbc`. The other addresses are deploy-time inputs.

### Constants
| Name | Value |
|---|---|
| `name` | `What World — The Perfect Sphere of the Trinity` |
| `symbol` | `WWD2` |
| `MAX_SUPPLY` | 360 (ids 1..360 in mint order) |
| `PRICE` | 0.12 ether |
| `BPS` | 10,000 |
| `PRICE_UNIT` | 10,000 wei (a resale price must be a nonzero multiple) |
| `PUSH_GAS` | 50,000 |
| `MINT_OPS_BPS` / `MINT_BUYBACK_BPS` / `MINT_ARTIST_BPS` | 500 / 500 / 200 |
| `MINT_BROKER_LEDGER_BPS` / `MINT_BROKER_DIRECT_BPS` | 1,500 / 2,000 |
| `MINT_INFRASTRUCTURE_BPS` | 5,300 |
| `RESALE_SELLER_BPS` / `RESALE_BROKER_BPS` / `RESALE_ARTIST_BPS` / `RESALE_GRANDFATHER_BPS` | 9,000 / 250 / 200 / 550 |
| `BUYBACK` | same key as `BrokerLedger.BUYBACK` |

### Primary mint split, `mint(address broker) payable returns (uint256 id)`
Requires `msg.value == PRICE` (`WrongPayment(sent, required)`) and `totalSupply < 360` (`SoldOut`).
`broker` may be `address(0)` (no broker) or `msg.sender` (self-broker). Brokers that could never claim are refused with
`InvalidBroker(broker)`: the drop itself, the ledger, and the `BUYBACK` key.
Effects: `id = totalSupply + 1`; `originalBroker[id] = broker` (written here once, never again: the
**Immutable Grandfather Record**); the piece goes to `msg.sender` (no receiver hook at mint); emits `Transfer(0, minter, id)` and `Minted(id, minter, broker)`.

| bps | With broker | Without broker (`broker == 0`) | How |
|---|---|---|---|
| 500 | `ops` (`Role.Ops`) | same | push |
| 500 | ledger `BUYBACK` (`Role.Buyback`) | same | `ledger.credit` |
| 1,500 | ledger credit of `broker` (`Role.BrokerLedger`) | ledger `BUYBACK` (`Role.BrokerlessBuyback`, burns IMD) | `ledger.credit` |
| 2,000 | `broker` (`Role.BrokerDirect`, originalBroker boost) | `treasury` (`Role.BrokerlessTreasury`) | push |
| 200 | `artist` (`Role.Artist`, Artist Tithe) | same | push |
| 5,300 | `infrastructure` (`Role.Infrastructure`, What World Open Infrastructure Revenue; computed as the remainder) | same | push |

Without a broker, the two BUYBACK amounts go in one `credit` call (2,000 bps in total) and still emit two `Share` events.

### Secondary resale escrow
| Function | Behaviour |
|---|---|
| `list(uint256 id, uint256 price)` | nonReentrant. Callable by the owner, the token's approved address or an operator. Reverts `NonexistentToken`, `NotAuthorized`, or `InvalidPrice(price)` unless `price > 0 && price % 10_000 == 0`. Records `Listing{seller: owner, price}`, moves the piece into the contract (clears approval, emits `Transfer`), emits `Listed(id, seller, price)`. A listed piece is owned by the contract, so nobody can transfer it or list it again. |
| `delist(uint256 id)` | nonReentrant. Reverts `NotListed(id)` or `NotSeller(caller)`. Deletes the listing, returns the piece to the seller, emits `Delisted`. |
| `buy(uint256 id, address broker) payable` | nonReentrant. Reverts `NotListed(id)`, `WrongPayment(sent, price)` unless `msg.value == price`, or `InvalidBroker` (same rule as mint). Deletes the listing, transfers the piece to `msg.sender`, emits `Sold(id, seller, buyer, price, broker)`, then pays out as below. |

| bps | Recipient | Role | How |
|---|---|---|---|
| 9,000 | seller (computed as the remainder) | `Seller` | push |
| 200 | `artist` | `Artist` | push |
| 250 | ledger credit of the buyer's `broker`; ledger `BUYBACK` if `broker == 0` | `ResaleBroker` / `ResaleBuyback` | `ledger.credit` |
| 550 | `originalBroker[id]`, automatically on every resale; `treasury` if it is zero | `Grandfather` / `GrandfatherTreasury` | push |

### Transfers
`transferFrom`, `safeTransferFrom` (both overloads), `approve` and `setApprovalForAll` follow ERC-721 and **move no ETH**
(zero tax on non-sale transfers). Transfers to `address(0)` or to the drop itself revert `InvalidRecipient(to)`.
`safeTransferFrom` to a contract requires `onERC721Received` to return its selector (`UnsafeRecipient(to)` otherwise).
The caller must be the owner, the approved address or an operator (`NotAuthorized`). Approval is cleared on every transfer.

### Pull withdrawal
`withdraw()`: nonReentrant. Reverts `NothingToWithdraw` when `pending[msg.sender] == 0`. Zeroes it, emits `Withdrawn`,
sends with all gas, and reverts `TransferFailed` on failure (the amount stays pending).

### Views
`totalSupply()`, `listings(id) → (seller, price)` (seller 0 means not listed), `pending(address)`, `originalBroker(id)`,
`ownerOf(id)` (`NonexistentToken`), `balanceOf(owner)` (`ZeroAddress` for 0), `getApproved(id)`, `isApprovedForAll(owner, operator)`,
`supportsInterface(bytes4)`, the immutables `ledger`, `renderer`, `ops`, `artist`, `infrastructure`, `treasury`, and every constant above.

`tokenURI(id)` (`NonexistentToken` for unminted ids) returns `data:application/json;base64,` + base64 of
```json
{"name":"What World — The Perfect Sphere of the Trinity #<id>",
 "description":"Proof House Drop 002 Custom Submission #0. Meridian plate <id> of 360, rendered fully on-chain.",
 "attributes":[{"trait_type":"Meridian","value":<id>},{"trait_type":"Original Broker","value":"0x<40 hex, lower case>"}],
 "image":"data:image/svg+xml;base64,<base64(renderer.svg(id))>"}
```
(The JSON is emitted on one line with no whitespace between tokens.)

### Events
| Event | When |
|---|---|
| `Transfer`, `Approval`, `ApprovalForAll` | ERC-721 standard. |
| `Minted(uint256 indexed id, address indexed minter, address indexed originalBroker)` | Every mint. |
| `Listed(uint256 indexed id, address indexed seller, uint256 price)` | `list`. |
| `Delisted(uint256 indexed id, address indexed seller)` | `delist`. |
| `Sold(uint256 indexed id, address indexed seller, address indexed buyer, uint256 price, address broker)` | `buy`. |
| `Share(uint256 indexed id, Role indexed role, address indexed recipient, uint256 amount)` | One per share of every mint (6) and every sale (4), all emitted before any transfer. For ledger credits, `recipient` is the ledger party (broker or `BUYBACK`). |
| `PaymentDeferred(address indexed recipient, uint256 amount)` | A push was refused and credited to `pending`. |
| `Withdrawn(address indexed recipient, uint256 amount)` | `withdraw`. |

`enum Role { Ops, Buyback, Artist, BrokerLedger, BrokerDirect, BrokerlessBuyback, BrokerlessTreasury, Infrastructure, Seller, ResaleBroker, ResaleBuyback, Grandfather, GrandfatherTreasury }` (uint8 0..12).

### Errors
`ZeroAddress()`, `WrongPayment(uint256 sent, uint256 required)`, `SoldOut()`, `InvalidBroker(address broker)`,
`NonexistentToken(uint256 id)`, `NotAuthorized()`, `InvalidRecipient(address to)`, `InvalidPrice(uint256 price)`,
`NotListed(uint256 id)`, `NotSeller(address caller)`, `NothingToWithdraw()`, `TransferFailed()`,
`UnsafeRecipient(address to)`, `Reentrancy()`.

## 4. Known limits

- A caller that supplies so little gas that a push receives less than `PUSH_GAS` can push that share into `pending`. Nothing is lost: the recipient calls `withdraw()`.
- Mint uses no receiver hook, so a contract minter must be able to handle ERC-721 tokens itself.
- A recipient that refuses ETH outright (and so cannot `withdraw`) leaves its pending amount in the drop for good. This is by design: there is no admin who could redirect it.
- ETH force-sent by `selfdestruct` makes the balance exceed `Σ pending`; it is unreachable.

## 5. Library files
`src/libraries/Base64.sol` (RFC 4648 encoder), `src/libraries/LibString.sol` (decimal and hex formatting),
`src/libraries/LedgerBuckets.sol` (`BUYBACK` key). All functions are internal.
