// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {CommonBase} from "forge-std/Base.sol";
import {StdAssertions} from "forge-std/StdAssertions.sol";
import {WhatWorldDrop} from "../../src/WhatWorldDrop.sol";
import {WhatWorldEdition} from "../../src/WhatWorldEdition.sol";
import {AccountedDrop} from "../../src/edition/AccountedDrop.sol";
import {IERC721Receiver} from "../../src/interfaces/IERC721Receiver.sol";

/// @notice Test party whose ETH and ERC-721 callbacks can be switched.
/// @dev Has no immutables or constructor so its code can be etched at the fixed treasury address.
contract SwitchPayee is IERC721Receiver {
    enum Mode {
        Open, // accepts ETH
        Refuse, // reverts on every ETH transfer
        Hungry, // needs more gas than a push forwards: defers pushes, accepts claims
        Reenter // tries every claim again from inside the payment, then accepts it
    }

    Mode public mode;
    /// @dev 0: accept, 1: revert, 2: return a wrong selector.
    uint8 public hook;
    bool public breached;
    uint256 public attempts;

    function setMode(Mode mode_) external {
        mode = mode_;
        // Kept nonzero so that counting an attempt fits in the push stipend.
        if (attempts == 0) attempts = 1;
    }

    function setHook(uint8 hook_) external {
        hook = hook_;
    }

    receive() external payable {
        Mode m = mode;
        if (m == Mode.Refuse) revert("refused");
        if (m == Mode.Hungry) {
            uint256 start = gasleft();
            while (start - gasleft() < 60_000) {}
        }
        if (m == Mode.Reenter) {
            attempts++;
            (bool a,) = msg.sender.call(abi.encodeWithSignature("withdraw()"));
            (bool b,) = msg.sender.call(abi.encodeWithSignature("withdrawBroker()"));
            (bool c,) = msg.sender.call(abi.encodeWithSignature("releaseBuyback()"));
            if (a || b || c) breached = true;
        }
    }

    function onERC721Received(address, address, uint256, bytes calldata) external view returns (bytes4) {
        if (hook == 1) revert("no gifts");
        return hook == 2 ? bytes4(0xdeadbeef) : IERC721Receiver.onERC721Received.selector;
    }
}

/// @dev Sends ETH past the edition's missing receive function (same-transaction SELFDESTRUCT).
contract ForcedEther {
    constructor(address payable target) payable {
        selfdestruct(target);
    }
}

/// @notice Bounded actions on a WhatWorldEdition, with a model derived from operation inputs only.
/// @dev Rates and the mint price are literals from the brief, never read from the edition. Every action
///      completes at least one successful operation or one asserted refusal; none returns early, and an
///      unexpected revert fails the campaign because it runs with fail-on-revert.
contract ConservationHandler is CommonBase, StdAssertions {
    enum Op {
        Mint,
        MintNoBroker,
        List,
        OperatorList,
        Cancel,
        Buy,
        BuyNoActiveBroker,
        BuyNoOriginalBroker,
        Collision,
        Gift,
        GiftRefused,
        PushDeferred,
        Withdraw,
        WithdrawRefused,
        LedgerClaim,
        LedgerClaimRefused,
        Release,
        ReleaseRefused,
        InvalidRefused,
        ModeChange,
        Surplus
    }

    uint256 public constant OPS = uint256(type(Op).max) + 1;
    uint256 public constant ACTIONS = 13;
    uint256 internal constant MINT_PRICE = 0.12 ether;
    uint256 internal constant LAST_ID = 360;
    uint256 internal constant START = 1_000_000 ether;

    WhatWorldEdition public immutable edition;
    address public immutable buyback;
    address public immutable pointer;
    address public immutable ops;
    address public immutable artist;
    address public immutable infrastructure;
    address public immutable treasury;
    address public immutable burner;

    address[] public parties;
    address[] public switches;

    // ---- model: money ----
    uint256 public gross;
    uint256 public released;
    uint256 public surplus;
    /// @dev Cumulative shares owed to a party (or the BUYBACK bucket) in every role it held.
    mapping(address => uint256) public entitled;
    mapping(address => uint256) public spent;
    mapping(address => uint256) public expWallet;
    mapping(address => uint256) public expPending;
    mapping(address => uint256) public expLedger;

    // ---- model: pieces ----
    uint256 public supply;
    mapping(uint256 => address) public expOriginal;
    /// @dev Owner outside escrow; while a price is set this is the recorded seller.
    mapping(uint256 => address) public expHolder;
    mapping(uint256 => uint256) public expPrice;

    // ---- coverage ----
    mapping(Op => uint256) public count;
    uint256 public successes;
    uint256 public actions;
    uint256 public seededSuccesses;
    uint256 public selfBrokerMints;

    constructor(WhatWorldEdition edition_, address[5] memory roles, address[] memory parties_) {
        edition = edition_;
        buyback = address(uint160(uint256(keccak256("whatworld.drop002.ledger.BUYBACK"))));
        pointer = edition_.artPointer();
        (ops, artist, infrastructure, treasury, burner) = (roles[0], roles[1], roles[2], roles[3], roles[4]);
        for (uint256 i; i < parties_.length; ++i) {
            address who = parties_[i];
            bool seen;
            for (uint256 j; j < parties.length; ++j) {
                if (parties[j] == who) seen = true;
            }
            if (seen) continue;
            parties.push(who);
            if (who.code.length != 0) switches.push(who);
            vm.deal(who, START);
            expWallet[who] = START;
        }
    }

    // ------------------------------------------------------------------------------------
    // Actions
    // ------------------------------------------------------------------------------------

    function mint(uint256 who, uint256 broker) public {
        ++actions;
        address minter = _party(who);
        if (supply == LAST_ID) {
            _refused(
                minter, MINT_PRICE, abi.encodeCall(WhatWorldDrop.mint, (address(0))), WhatWorldDrop.SoldOut.selector
            );
            _hit(Op.InvalidRefused);
        } else {
            _mint(minter, _broker(broker, minter));
        }
    }

    function listOwn(uint256 piece, uint256 price) public {
        ++actions;
        uint256 id = _held(piece);
        _list(expHolder[id], id, _price(price));
    }

    function listAsOperator(uint256 piece, uint256 operator, uint256 price) public {
        ++actions;
        uint256 id = _held(piece);
        address owner = expHolder[id];
        address agent = _other(operator, owner);
        price = _price(price);
        _refused(agent, 0, abi.encodeCall(WhatWorldDrop.list, (id, price)), WhatWorldDrop.NotAuthorized.selector);
        bool forAll = operator >> 128 & 1 == 0;
        _authorize(owner, agent, id, forAll);
        _list(agent, id, price);
        if (forAll) _call(owner, 0, abi.encodeCall(WhatWorldDrop.setApprovalForAll, (agent, false)));
        _hit(Op.OperatorList);
    }

    function cancel(uint256 piece) public {
        ++actions;
        uint256 id = _listed(piece);
        _call(expHolder[id], 0, abi.encodeCall(WhatWorldDrop.delist, (id)));
        expPrice[id] = 0;
        _hit(Op.Cancel);
    }

    function buy(uint256 piece, uint256 who, uint256 broker) public {
        ++actions;
        address buyer = _party(who);
        _buy(_listed(piece), buyer, _broker(broker, buyer));
    }

    function gift(uint256 piece, uint256 to, uint256 how) public {
        ++actions;
        uint256 id = _held(piece);
        address owner = expHolder[id];
        address sender = owner;
        bool forAll = how >> 8 & 1 == 0;
        if (how >> 9 & 1 == 1) {
            sender = _other(how >> 16, owner);
            _authorize(owner, sender, id, forAll);
        }
        _gift(sender, id, _party(to), how % 3);
        if (sender != owner && forAll) {
            _call(owner, 0, abi.encodeCall(WhatWorldDrop.setApprovalForAll, (sender, false)));
        }
    }

    /// @dev The receiver's hook refuses first (revert or wrong selector), then accepts the retry.
    function giftRefusedThenRetried(uint256 piece, uint256 to, uint256 how) public {
        ++actions;
        uint256 id = _held(piece);
        address owner = expHolder[id];
        address receiver = switches[to % switches.length];
        uint256 kind = 1 + how % 2;
        bool wrongSelector = how >> 8 & 1 == 1;
        SwitchPayee(payable(receiver)).setHook(wrongSelector ? 2 : 1);
        // Revert("no gifts") or UnsafeRecipient(to).
        bytes4 reason = wrongSelector ? WhatWorldDrop.UnsafeRecipient.selector : bytes4(0x08c379a0);
        _refused(owner, 0, _giftData(owner, receiver, id, kind), reason);
        assertEq(edition.ownerOf(id), owner, "refused gift moved the piece");
        _hit(Op.GiftRefused);
        SwitchPayee(payable(receiver)).setHook(0);
        _gift(owner, id, receiver, kind);
    }

    /// @dev Closes a payee that the next mint or sale must push to. It stays closed afterwards.
    function deferPush(uint256 who, uint256 other, uint256 how) public {
        ++actions;
        _defer(who, other, how);
    }

    function withdrawPending(uint256 who, uint256 how) public {
        ++actions;
        address payee = _creditor(who, true);
        if (payee == address(0)) {
            _defer(who, how >> 16, how >> 32);
            payee = _creditor(who, true);
        }
        _claim(payee, how, true);
    }

    function claimLedger(uint256 who, uint256 how) public {
        ++actions;
        address payee = _creditor(who, false);
        if (payee == address(0)) {
            payee = _party(who);
            _buy(_listed(how >> 16), _party(how >> 32), payee);
        }
        _claim(payee, how, false);
    }

    function release(uint256 caller, uint256 how) public {
        ++actions;
        if (expLedger[buyback] == 0) _buy(_listed(how >> 16), _party(how >> 32), address(0));
        address anyone = _party(caller);
        bytes memory data = abi.encodeCall(AccountedDrop.releaseBuyback, ());
        if (_closeFirst(burner, how)) {
            _refused(anyone, 0, data, WhatWorldDrop.TransferFailed.selector);
            assertEq(edition.balances(buyback), expLedger[buyback], "refused release lost BUYBACK");
            _hit(Op.ReleaseRefused);
            _setMode(burner, _accepting(how >> 8));
        }
        _call(anyone, 0, data);
        uint256 amount = expLedger[buyback];
        expLedger[buyback] = 0;
        expWallet[burner] += amount;
        released += amount;
        _hit(Op.Release);
        _refused(anyone, 0, data, WhatWorldDrop.NothingToWithdraw.selector);
    }

    function setMode(uint256 who, uint256 mode) public {
        ++actions;
        _setMode(switches[who % switches.length], SwitchPayee.Mode(mode % 4));
        _hit(Op.ModeChange);
    }

    /// @dev One asserted refusal per call. The reconciliation that follows proves it changed nothing.
    function invalid(uint256 kind, uint256 who, uint256 piece) public {
        ++actions;
        address caller = _party(who);
        address badBroker = [address(edition), buyback, pointer][piece % 3];
        uint256 unpaid = who >> 128 & 1 == 0 ? 1 : 0;
        kind %= 13;
        if (kind == 0 && supply < LAST_ID) {
            uint256 sent = unpaid == 0 ? MINT_PRICE - 1 : MINT_PRICE + 1;
            _refused(caller, sent, abi.encodeCall(WhatWorldDrop.mint, (caller)), WhatWorldDrop.WrongPayment.selector);
        } else if (kind == 1 && supply < LAST_ID) {
            _refused(
                caller,
                MINT_PRICE,
                abi.encodeCall(WhatWorldDrop.mint, (badBroker)),
                WhatWorldDrop.InvalidBroker.selector
            );
        } else if (kind == 2) {
            uint256 id = _listed(piece);
            uint256 sent = unpaid == 0 ? expPrice[id] - 1 : expPrice[id] + 1;
            _refused(caller, sent, abi.encodeCall(WhatWorldDrop.buy, (id, caller)), WhatWorldDrop.WrongPayment.selector);
        } else if (kind == 3) {
            uint256 id = _listed(piece);
            _refused(
                caller,
                expPrice[id],
                abi.encodeCall(WhatWorldDrop.buy, (id, badBroker)),
                WhatWorldDrop.InvalidBroker.selector
            );
        } else if (kind == 4) {
            uint256 id = _listed(piece);
            _refused(
                _other(who, expHolder[id]),
                0,
                abi.encodeCall(WhatWorldDrop.delist, (id)),
                WhatWorldDrop.NotSeller.selector
            );
        } else if (kind == 5) {
            // Not even the seller can move or relist an escrowed piece.
            uint256 id = _listed(piece);
            address seller = expHolder[id];
            _refused(seller, 0, _giftData(seller, caller, id, 0), WhatWorldDrop.NotAuthorized.selector);
            _refused(seller, 0, _giftData(address(edition), caller, id, 0), WhatWorldDrop.NotAuthorized.selector);
            _refused(seller, 0, abi.encodeCall(WhatWorldDrop.list, (id, 10_000)), WhatWorldDrop.NotAuthorized.selector);
        } else if (kind == 6) {
            uint256 id = _held(piece);
            uint256 price = unpaid == 0 ? 0 : 10_000 + 1 + who % 9_999;
            _refused(
                expHolder[id], 0, abi.encodeCall(WhatWorldDrop.list, (id, price)), WhatWorldDrop.InvalidPrice.selector
            );
        } else if (kind == 7) {
            uint256 id = _held(piece);
            address owner = expHolder[id];
            address thief = _other(who, owner);
            _refused(thief, 0, _giftData(owner, thief, id, who >> 129 & 1), WhatWorldDrop.NotAuthorized.selector);
        } else if (kind == 8) {
            _refused(caller, 1, abi.encodeCall(AccountedDrop.credit, (caller)), WhatWorldDrop.NotAuthorized.selector);
            _refused(buyback, 0, abi.encodeCall(AccountedDrop.withdrawBroker, ()), WhatWorldDrop.NotAuthorized.selector);
        } else if (kind == 9) {
            // A party with nothing of a kind cannot take somebody else's.
            if (expPending[caller] == 0) {
                _refused(
                    caller, 0, abi.encodeCall(WhatWorldDrop.withdraw, ()), WhatWorldDrop.NothingToWithdraw.selector
                );
            }
            if (expLedger[caller] == 0) {
                _refused(
                    caller,
                    0,
                    abi.encodeCall(AccountedDrop.withdrawBroker, ()),
                    WhatWorldDrop.NothingToWithdraw.selector
                );
            }
            _refused(pointer, 0, abi.encodeCall(WhatWorldDrop.withdraw, ()), WhatWorldDrop.NothingToWithdraw.selector);
        } else if (kind == 10) {
            _noAdmin([ops, artist, infrastructure, treasury, burner, address(this)][piece % 6], caller);
        } else if (kind == 11) {
            _refused(caller, 1, "", bytes4(0));
        } else {
            uint256 id = _held(piece);
            address owner = expHolder[id];
            _refused(
                owner,
                0,
                _giftData(owner, unpaid == 0 ? address(0) : address(edition), id, 0),
                WhatWorldDrop.InvalidRecipient.selector
            );
        }
        _hit(Op.InvalidRefused);
    }

    /// @dev Only the surplus campaign targets this.
    function forceSurplus(uint256 amount) public {
        ++actions;
        amount = 1 + amount % 1 ether;
        vm.deal(address(this), amount);
        new ForcedEther{value: amount}(payable(address(edition)));
        surplus += amount;
        _hit(Op.Surplus);
    }

    // ------------------------------------------------------------------------------------
    // Fixed starting activity, scripted driver and final settlement
    // ------------------------------------------------------------------------------------

    /// @notice One of every action, so each run starts with listings, deferred payments and credits.
    function seed() external {
        for (uint256 i; i < 6; ++i) {
            address minter = parties[i % parties.length];
            _mint(minter, i % 3 == 0 ? address(0) : i % 3 == 1 ? minter : parties[(i + 1) % parties.length]);
        }
        for (uint256 a; a < ACTIONS; ++a) {
            act(a, uint256(keccak256(abi.encode("seed", a))));
        }
        // Id 1 was minted without a broker: sell it with no active broker either.
        if (expPrice[1] == 0) _list(expHolder[1], 1, 1 ether);
        _buy(1, parties[0], address(0));
        release(0, 1);
        // Credit a switchable trader, then refuse and retry both kinds of claim.
        _buy(_listed(1), parties[2], parties[1]);
        claimLedger(1, 1);
        _defer(1, 0, 0);
        withdrawPending(1, 1);
        // Leave a listing, a deferred payment, broker credit and BUYBACK for the campaign.
        _listed(2);
        _defer(3, 2, 0);
        _mint(parties[4], address(0));
        actions = 0;
        seededSuccesses = successes;
    }

    /// @notice Runs action `which` with arguments derived from `entropy`.
    function act(uint256 which, uint256 entropy) public {
        uint256 a = uint256(keccak256(abi.encode(entropy, "a")));
        uint256 b = uint256(keccak256(abi.encode(entropy, "b")));
        uint256 c = uint256(keccak256(abi.encode(entropy, "c")));
        if (which == 0) mint(a, b);
        else if (which == 1) listOwn(a, b);
        else if (which == 2) listAsOperator(a, b, c);
        else if (which == 3) cancel(a);
        else if (which == 4) buy(a, b, c);
        else if (which == 5) gift(a, b, c);
        else if (which == 6) giftRefusedThenRetried(a, b, c);
        else if (which == 7) deferPush(a, b, c);
        else if (which == 8) withdrawPending(a, b);
        else if (which == 9) claimLedger(a, b);
        else if (which == 10) release(a, b);
        else if (which == 11) invalid(a, b, c);
        else if (which == 12) setMode(a, b);
        else forceSurplus(a);
    }

    /// @notice Opens every payee and claims everything: only forced ETH may remain.
    function drain() external {
        for (uint256 i; i < switches.length; ++i) {
            _setMode(switches[i], SwitchPayee.Mode.Open);
        }
        for (uint256 i; i < parties.length; ++i) {
            if (expPending[parties[i]] != 0) _claim(parties[i], 0, true);
            if (expLedger[parties[i]] != 0) _claim(parties[i], 0, false);
        }
        if (expLedger[buyback] != 0) release(0, 0);
        reconcile();
        assertEq(address(edition).balance, surplus, "claims left ETH behind");
        uint256 paid;
        for (uint256 i; i < parties.length; ++i) {
            paid += parties[i].balance + spent[parties[i]] - START;
        }
        assertEq(paid, gross, "all gross proceeds reach the parties");
    }

    // ------------------------------------------------------------------------------------
    // Reconciliation
    // ------------------------------------------------------------------------------------

    function reconcile() public view {
        _reconcileMoney();
        _reconcilePieces();
        _reconcileConfiguration();
    }

    function _reconcileMoney() private view {
        uint256 liabilities = edition.balances(buyback);
        assertEq(liabilities, expLedger[buyback], "BUYBACK bucket");
        assertEq(entitled[buyback], released + liabilities, "BUYBACK entitlement = released + held");
        uint256 paid;
        for (uint256 i; i < parties.length; ++i) {
            address who = parties[i];
            uint256 pending = edition.pending(who);
            uint256 credits = edition.balances(who);
            assertEq(pending, expPending[who], "pending");
            assertEq(credits, expLedger[who], "ledger");
            assertEq(who.balance, expWallet[who], "wallet");
            // Observed receipts only; does not depend on which pushes the model expects to be refused.
            uint256 receipts = who.balance + spent[who] - START;
            assertEq(
                entitled[who] + (who == burner ? released : 0), receipts + pending + credits, "entitlement per party"
            );
            paid += receipts;
            liabilities += pending + credits;
        }
        assertEq(gross, paid + liabilities, "gross = payouts + liabilities");
        assertEq(address(edition).balance, liabilities + surplus, "exact ETH backing");

        address[5] memory never = [address(0), address(edition), pointer, buyback, address(this)];
        for (uint256 i; i < 5; ++i) {
            assertEq(edition.pending(never[i]), 0, "pending of an unpayable address");
            if (never[i] != buyback) assertEq(edition.balances(never[i]), 0, "ledger of an unpayable address");
        }
        assertEq(buyback.balance + pointer.balance, 0, "ETH sent to an unspendable address");
    }

    function _reconcilePieces() private view {
        assertEq(edition.totalSupply(), supply, "supply");
        assertLe(supply, LAST_ID, "supply cap");
        uint256[] memory held = new uint256[](parties.length);
        uint256 escrowed;
        for (uint256 id = 1; id <= supply; ++id) {
            assertEq(edition.originalBroker(id), expOriginal[id], "originalBroker is fixed at mint");
            (address seller, uint256 price) = edition.listings(id);
            assertEq(price, expPrice[id], "listing price");
            assertEq(edition.getApproved(id), address(0), "approval survived a transfer");
            if (expPrice[id] != 0) {
                assertEq(seller, expHolder[id], "escrow seller");
                assertEq(edition.ownerOf(id), address(edition), "listed piece is in escrow");
                ++escrowed;
            } else {
                assertEq(seller, address(0), "listing of an unlisted piece");
                assertEq(edition.ownerOf(id), expHolder[id], "owner");
                for (uint256 i; i < parties.length; ++i) {
                    if (parties[i] == expHolder[id]) ++held[i];
                }
            }
        }
        assertEq(edition.balanceOf(address(edition)), escrowed, "escrow holds listed pieces only");
        uint256 total = escrowed;
        for (uint256 i; i < parties.length; ++i) {
            assertEq(edition.balanceOf(parties[i]), held[i], "balanceOf");
            total += held[i];
        }
        assertEq(total, supply, "every piece has one tracked owner");
        assertEq(edition.originalBroker(0), address(0), "id 0");
        assertEq(edition.originalBroker(supply + 1), address(0), "unminted original broker");
        (bool exists,) = address(edition).staticcall(abi.encodeCall(WhatWorldDrop.ownerOf, (supply + 1)));
        assertFalse(exists, "unminted piece has an owner");
    }

    function _reconcileConfiguration() private view {
        assertEq(edition.ops(), ops, "ops");
        assertEq(edition.artist(), artist, "artist");
        assertEq(edition.infrastructure(), infrastructure, "infrastructure");
        assertEq(edition.treasury(), treasury, "treasury");
        assertEq(edition.buybackBurner(), burner, "burner");
        assertEq(edition.BUYBACK(), buyback, "BUYBACK key");
        for (uint256 i; i < switches.length; ++i) {
            assertFalse(SwitchPayee(payable(switches[i])).breached(), "claim re-entered");
        }
    }

    /// @notice Payments during which a payee tried to claim again.
    function reentryAttempts() external view returns (uint256 n) {
        for (uint256 i; i < switches.length; ++i) {
            uint256 a = SwitchPayee(payable(switches[i])).attempts();
            if (a != 0) n += a - 1;
        }
    }

    // ------------------------------------------------------------------------------------
    // Operations and their model
    // ------------------------------------------------------------------------------------

    function _mint(address minter, address broker) private {
        bytes memory ret = _call(minter, MINT_PRICE, abi.encodeCall(WhatWorldDrop.mint, (broker)));
        uint256 id = ++supply;
        assertEq(abi.decode(ret, (uint256)), id, "ids are consecutive from 1");
        expOriginal[id] = broker;
        expHolder[id] = minter;
        _debit(minter, MINT_PRICE);

        uint256 unit = MINT_PRICE / 10_000;
        _oweLedger(buyback, unit * 500);
        _oweLedger(broker == address(0) ? buyback : broker, unit * 1_500);
        _owePush(broker == address(0) ? treasury : broker, unit * 2_000);
        _owePush(ops, unit * 500);
        _owePush(artist, unit * 200);
        _owePush(infrastructure, unit * 5_300);

        _hit(broker == address(0) ? Op.MintNoBroker : Op.Mint);
        if (broker == minter) ++selfBrokerMints;
        if (broker == minter || (broker != address(0) && _isRole(broker)) || _isRole(minter)) ++count[Op.Collision];
    }

    function _list(address caller, uint256 id, uint256 price) private {
        _call(caller, 0, abi.encodeCall(WhatWorldDrop.list, (id, price)));
        expPrice[id] = price;
        _hit(Op.List);
    }

    function _buy(uint256 id, address buyer, address broker) private {
        uint256 price = expPrice[id];
        address seller = expHolder[id];
        address original = expOriginal[id];
        _call(buyer, price, abi.encodeCall(WhatWorldDrop.buy, (id, broker)));
        expPrice[id] = 0;
        expHolder[id] = buyer;
        _debit(buyer, price);

        uint256 unit = price / 10_000;
        _oweLedger(broker == address(0) ? buyback : broker, unit * 250);
        _owePush(seller, unit * 9_000);
        _owePush(artist, unit * 200);
        _owePush(original == address(0) ? treasury : original, unit * 550);

        _hit(Op.Buy);
        if (broker == address(0)) ++count[Op.BuyNoActiveBroker];
        if (original == address(0)) ++count[Op.BuyNoOriginalBroker];
        if (buyer == seller || buyer == broker || seller == broker || seller == original || broker == original) {
            ++count[Op.Collision];
        }
    }

    function _defer(uint256 who, uint256 other, uint256 how) private {
        SwitchPayee.Mode closed = how >> 8 & 1 == 0 ? SwitchPayee.Mode.Refuse : SwitchPayee.Mode.Hungry;
        uint256 before_ = count[Op.PushDeferred];
        if (how % 2 == 0 && supply < LAST_ID) {
            address broker = switches[who % switches.length];
            _setMode(broker, closed);
            _mint(_party(other), broker);
        } else {
            uint256 id = _listed(who);
            address original = expOriginal[id];
            address payee = [artist, expHolder[id], original == address(0) ? treasury : original][(how >> 16) % 3];
            if (payee.code.length == 0) payee = artist;
            _setMode(payee, closed);
            address buyer = _party(other);
            _buy(id, buyer, _broker(how >> 32, buyer));
        }
        assertGt(count[Op.PushDeferred], before_, "no push was deferred");
    }

    function _claim(address payee, uint256 how, bool pendingPayment) private {
        bytes memory data = pendingPayment
            ? abi.encodeCall(WhatWorldDrop.withdraw, ())
            : abi.encodeCall(AccountedDrop.withdrawBroker, ());
        uint256 amount = pendingPayment ? expPending[payee] : expLedger[payee];
        if (_closeFirst(payee, how)) {
            _refused(payee, 0, data, WhatWorldDrop.TransferFailed.selector);
            assertEq(pendingPayment ? edition.pending(payee) : edition.balances(payee), amount, "refused claim lost");
            _hit(pendingPayment ? Op.WithdrawRefused : Op.LedgerClaimRefused);
            _setMode(payee, _accepting(how >> 8));
        }
        _call(payee, 0, data);
        if (pendingPayment) expPending[payee] = 0;
        else expLedger[payee] = 0;
        expWallet[payee] += amount;
        _hit(pendingPayment ? Op.Withdraw : Op.LedgerClaim);
        // The same claim cannot be paid twice.
        _refused(payee, 0, data, WhatWorldDrop.NothingToWithdraw.selector);
    }

    function _gift(address sender, uint256 id, address to, uint256 kind) private {
        _call(sender, 0, _giftData(expHolder[id], to, id, kind));
        expHolder[id] = to;
        _hit(Op.Gift);
    }

    function _giftData(address from, address to, uint256 id, uint256 kind) private pure returns (bytes memory) {
        if (kind == 0) return abi.encodeCall(WhatWorldDrop.transferFrom, (from, to, id));
        if (kind == 1) return abi.encodeWithSignature("safeTransferFrom(address,address,uint256)", from, to, id);
        return abi.encodeWithSignature("safeTransferFrom(address,address,uint256,bytes)", from, to, id, bytes("a gift"));
    }

    function _authorize(address owner, address agent, uint256 id, bool forAll) private {
        _call(
            owner,
            0,
            forAll
                ? abi.encodeCall(WhatWorldDrop.setApprovalForAll, (agent, true))
                : abi.encodeCall(WhatWorldDrop.approve, (agent, id))
        );
    }

    function _noAdmin(address role, address beneficiary) private {
        bytes[10] memory calls = [
            abi.encodeWithSignature("transferOwnership(address)", beneficiary),
            abi.encodeWithSignature("setOps(address)", beneficiary),
            abi.encodeWithSignature("setArtist(address)", beneficiary),
            abi.encodeWithSignature("setTreasury(address)", beneficiary),
            abi.encodeWithSignature("setInfrastructure(address)", beneficiary),
            abi.encodeWithSignature("setOriginalBroker(uint256,address)", 1, beneficiary),
            abi.encodeWithSignature("upgradeTo(address)", beneficiary),
            abi.encodeWithSignature("withdraw(address)", beneficiary),
            abi.encodeWithSignature("sweep(address)", beneficiary),
            abi.encodeWithSignature("pause()")
        ];
        for (uint256 i; i < calls.length; ++i) {
            _refused(role, 0, calls[i], bytes4(0));
        }
    }

    // ------------------------------------------------------------------------------------
    // Model primitives
    // ------------------------------------------------------------------------------------

    function _debit(address who, uint256 amount) private {
        gross += amount;
        spent[who] += amount;
        expWallet[who] -= amount;
    }

    function _oweLedger(address who, uint256 amount) private {
        entitled[who] += amount;
        expLedger[who] += amount;
    }

    function _owePush(address who, uint256 amount) private {
        entitled[who] += amount;
        SwitchPayee.Mode mode = _modeOf(who);
        if (mode == SwitchPayee.Mode.Refuse || mode == SwitchPayee.Mode.Hungry) {
            expPending[who] += amount;
            ++count[Op.PushDeferred];
        } else {
            expWallet[who] += amount;
        }
    }

    // ------------------------------------------------------------------------------------
    // Selection and calls
    // ------------------------------------------------------------------------------------

    function _party(uint256 pick) private view returns (address) {
        return parties[pick % parties.length];
    }

    function _other(uint256 pick, address not) private view returns (address who) {
        who = _party(pick);
        if (who == not) who = _party(pick % parties.length + 1);
    }

    /// @dev Absent and self brokers a quarter of the time each; otherwise any party, roles included.
    function _broker(uint256 pick, address self) private view returns (address) {
        if (pick % 4 == 0) return address(0);
        return pick % 4 == 1 ? self : _party(pick >> 2);
    }

    /// @dev Nonzero multiples of 10,000 wei, from the smallest price to 10 ether.
    function _price(uint256 pick) private pure returns (uint256) {
        uint256 units = pick >> 8;
        return 10_000 * (1 + (pick % 4 == 0 ? units % 10 : units % 1e15));
    }

    function _isRole(address who) private view returns (bool) {
        return who == ops || who == artist || who == infrastructure || who == treasury || who == burner;
    }

    /// @dev An unlisted piece; cancels a listing if there is none.
    function _held(uint256 pick) private returns (uint256 id) {
        id = _find(pick, false);
        if (id != 0) return id;
        id = 1 + pick % supply;
        _call(expHolder[id], 0, abi.encodeCall(WhatWorldDrop.delist, (id)));
        expPrice[id] = 0;
        _hit(Op.Cancel);
    }

    /// @dev A listed piece; lists one if there is none.
    function _listed(uint256 pick) private returns (uint256 id) {
        id = _find(pick, true);
        if (id != 0) return id;
        id = 1 + pick % supply;
        _list(expHolder[id], id, _price(pick >> 16));
    }

    function _find(uint256 pick, bool listed) private view returns (uint256) {
        for (uint256 i; i < supply; ++i) {
            uint256 id = 1 + (pick % supply + i) % supply;
            if ((expPrice[id] != 0) == listed) return id;
        }
        return 0;
    }

    function _creditor(uint256 pick, bool pendingPayment) private view returns (address) {
        for (uint256 i; i < parties.length; ++i) {
            address who = _party(pick % parties.length + i);
            if ((pendingPayment ? expPending[who] : expLedger[who]) != 0) return who;
        }
        return address(0);
    }

    function _modeOf(address who) private view returns (SwitchPayee.Mode) {
        return who.code.length == 0 ? SwitchPayee.Mode.Open : SwitchPayee(payable(who)).mode();
    }

    function _setMode(address who, SwitchPayee.Mode mode) private {
        SwitchPayee(payable(who)).setMode(mode);
    }

    /// @dev True if `payee` refuses claims now, or was made to by `how`.
    function _closeFirst(address payee, uint256 how) private returns (bool) {
        if (payee.code.length == 0) return false;
        if (how % 2 == 1) _setMode(payee, SwitchPayee.Mode.Refuse);
        return _modeOf(payee) == SwitchPayee.Mode.Refuse;
    }

    function _accepting(uint256 pick) private pure returns (SwitchPayee.Mode) {
        if (pick % 3 == 0) return SwitchPayee.Mode.Open;
        return pick % 3 == 1 ? SwitchPayee.Mode.Hungry : SwitchPayee.Mode.Reenter;
    }

    function _hit(Op op) private {
        ++count[op];
        ++successes;
    }

    function _call(address caller, uint256 value, bytes memory data) private returns (bytes memory) {
        vm.prank(caller);
        (bool ok, bytes memory ret) = address(edition).call{value: value}(data);
        if (!ok) {
            assembly ("memory-safe") {
                revert(add(ret, 32), mload(ret))
            }
        }
        return ret;
    }

    /// @dev `reason` zero means the edition has no such entry point and returns no data.
    function _refused(address caller, uint256 value, bytes memory data, bytes4 reason) private {
        vm.prank(caller);
        (bool ok, bytes memory ret) = address(edition).call{value: value}(data);
        assertFalse(ok, "call must be refused");
        if (reason == bytes4(0)) assertEq(ret.length, 0, "unknown entry point");
        else assertEq(bytes4(ret), reason, "refusal reason");
    }
}
