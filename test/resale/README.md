# AccountedDrop resale simulation tests

`Resale.t.sol` uses the landed `AccountedDrop`, shared `MockRenderer`, a local ETH sink
(`ResaleBurner`), and a switchable rejecting NFT/ETH receiver. No RPC, deployment,
broadcast, publication, real IMD purchase, or live burn is involved.

## Independent accounting oracle

For each successful sale, snapshot every fixture address's ETH, pending payment, and
embedded ledger balance. Independently calculate 9,000 / 200 / 250 / 550 bps amounts
and aggregate by address, including the buyer's gross debit. Compare all deltas,
require receipts + pending + ledger credits = gross, and reconcile total escrow
custody to all outstanding liabilities after every sale. Each role's amount times
10,000 must equal gross times its literal bps; no production split constant or
remainder formula is used to calculate expected payouts.

Require exactly four Share events with the expected id, role, recipient, exact
amount, and gross sum; independently check the broker Credited event, Sold receipt,
and individual PaymentDeferred events. BUYBACK is the missing active broker's
ledger destination; treasury is the missing original broker's push destination.

## Executed transitions and combinations

- Each consecutive-sale fuzz case executes eight list/cancel/relist/buy cycles on
  id 1, with two intervening gifts per cycle. Active brokers change every sale:
  absent, buyer/self, original broker (possibly absent), seller, artist,
  independent broker, different independent broker, absent. One buyer is also
  the seller. Listings alternate direct owner and approved operator callers.
- Original brokers include zero, initial seller/self, independent broker, and
  artist. The deterministic boundary test exercises all four, plus a sale where
  seller, buyer, artist, and active broker coincide (and original broker also
  coincides in the artist-original mode).
- Gifts exercise transferFrom and both safeTransferFrom overloads, to EOAs and a
  receiver contract. Check callback operator/from/id/data, unchanged complete
  accounting, no Share events, cleared approvals, and stable originalBroker.
- Invalid-action fuzzing covers zero/off-grid listing prices, unauthorized listing,
  approval, transfer and cancellation, escrow theft, token approvals stale after
  listing/cancellation/sale/gift, wrong payments (under/over/zero), reserved brokers,
  purchases after cancellation, and repeat purchases. Exact revert bytes and full
  tracked accounting/token snapshots must stay unchanged.
- Rejecting-payee fuzzing accumulates failed pushes over mint and two resales,
  including seller/artist/grandfather/active-broker overlap and brokerless mint
  treasury fallback. Refused pending and ledger withdrawals must roll back; opening
  the receiver permits separate eventual claims. Repeated claims fail, BUYBACK is
  released only to the test burner, and final liabilities/custody are zero.
- A deterministic authorization test covers operator-for-all listing, revocation,
  correct owner recorded as seller, cancellation, and a still-enabled old owner's
  global approval having no power over a subsequent buyer's NFT.

Consecutive-sale prices always include exactly one 10,000-wei unit and otherwise
use 1..(2^96 - 1) units. Other fuzz properties use uint96 + 1 units (up to 2^96).
The deterministic boundary test buys at exactly (2^96 - 1) units and one unit for
every original-broker mode. Arithmetic and fixture funding safely accommodate the
entire range.

## Checks

Frozen Foundry configuration sets 512 runs and seed `0x2002`. Commands from root:

```sh
forge fmt --check test/resale/Resale.t.sol
forge test --offline --match-path test/resale/Resale.t.sol
forge test --offline --match-path test/resale/Resale.t.sol --fuzz-seed 0x2003
git diff --check
```

Both seeds passed: five named tests, zero failures, zero skips per invocation.
Three fuzz properties ran 512 cases each per seed: 3,072 fuzz cases across the two
seeds, plus two deterministic tests per seed. The three fuzz properties together
execute 5,632 successful resales per seed; deterministic tests add nine more.
Each seed also exercises 9,216 fuzzed gifts and 4,608 fuzzed cancellations.
The suites finished in 21.85 seconds (0x2002) and 25.89 seconds (0x2003) on this machine. These counts
measure local simulations, not Sepolia activity or independent verification.

No remaining failures. During development, a bytes-ternary type mismatch and a
stack-depth compiler error in the oracle were repaired in the test source without
changing compiler settings or production contracts.
