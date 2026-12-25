// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IBrokerLedger} from "./interfaces/IBrokerLedger.sol";
import {IPlateRenderer} from "./interfaces/IPlateRenderer.sol";
import {IERC721Receiver} from "./interfaces/IERC721Receiver.sol";
import {LedgerBuckets} from "./libraries/LedgerBuckets.sol";
import {Base64} from "./libraries/Base64.sol";
import {LibString} from "./libraries/LibString.sol";

/// @title WhatWorldDrop
/// @notice Proof House Drop 002 Custom Submission #0: "What World — The Perfect Sphere of the Trinity".
///         ERC-721 (symbol WWD2), 360 pieces, ids 1..360 in mint order, 0.12 ether each, with a built-in
///         resale escrow. Every split is in exact integer basis points summing to 10,000.
///         No owner, no setter, no pause, no upgrade: every outside address is a constructor immutable.
/// @dev After settlement, ETH held equals sum(pending) with an external ledger. Embedded custody
///      also holds sum(broker balances) and the BUYBACK bucket. Forced ETH is surplus in either case.
contract WhatWorldDrop {
    using LibString for uint256;
    using LibString for address;

    // ----------------------------------------------------------------------------------------
    // Constants
    // ----------------------------------------------------------------------------------------

    string public constant name = unicode"What World — The Perfect Sphere of the Trinity";
    string public constant symbol = "WWD2";

    uint256 public constant MAX_SUPPLY = 360;
    uint256 public constant PRICE = 0.12 ether;
    uint256 public constant BPS = 10_000;
    /// @notice Resale prices must be a nonzero multiple of this, so every bps share is exact.
    uint256 public constant PRICE_UNIT = 10_000;
    /// @notice Gas forwarded with each push payment; a refused push is credited to pending.
    uint256 public constant PUSH_GAS = 50_000;

    // Primary mint split (sum 10,000)
    uint256 public constant MINT_OPS_BPS = 500;
    uint256 public constant MINT_BUYBACK_BPS = 500;
    uint256 public constant MINT_ARTIST_BPS = 200;
    uint256 public constant MINT_BROKER_LEDGER_BPS = 1_500;
    uint256 public constant MINT_BROKER_DIRECT_BPS = 2_000;
    uint256 public constant MINT_INFRASTRUCTURE_BPS = 5_300;

    // Secondary resale split (sum 10,000)
    uint256 public constant RESALE_SELLER_BPS = 9_000;
    uint256 public constant RESALE_BROKER_BPS = 250;
    uint256 public constant RESALE_ARTIST_BPS = 200;
    uint256 public constant RESALE_GRANDFATHER_BPS = 550;

    /// @notice BrokerLedger bucket key of the IMD Buyback & Burn balance.
    address public constant BUYBACK = LedgerBuckets.BUYBACK;

    // ----------------------------------------------------------------------------------------
    // Immutables
    // ----------------------------------------------------------------------------------------

    IBrokerLedger public immutable ledger;
    IPlateRenderer public immutable renderer;
    address public immutable ops;
    address public immutable artist;
    address public immutable infrastructure;
    address public immutable treasury;

    // ----------------------------------------------------------------------------------------
    // Types, events, errors
    // ----------------------------------------------------------------------------------------

    struct Listing {
        address seller;
        uint256 price;
    }

    /// @notice What a Share event pays for.
    enum Role {
        Ops, // mint 500 -> ops (push)
        Buyback, // mint 500 -> ledger BUYBACK (credit)
        Artist, // mint 200 / resale 200 -> artist (push)
        BrokerLedger, // mint 1,500 -> ledger credit of broker
        BrokerDirect, // mint 2,000 -> broker (push)
        BrokerlessBuyback, // mint 1,500 -> ledger BUYBACK when broker == 0 (credit)
        BrokerlessTreasury, // mint 2,000 -> treasury when broker == 0 (push)
        Infrastructure, // mint 5,300 -> infrastructure (push)
        Seller, // resale 9,000 -> seller (push)
        ResaleBroker, // resale 250 -> ledger credit of buyer's broker
        ResaleBuyback, // resale 250 -> ledger BUYBACK when buyer's broker == 0 (credit)
        Grandfather, // resale 550 -> originalBroker[id] (push)
        GrandfatherTreasury // resale 550 -> treasury when originalBroker[id] == 0 (push)
    }

    event Transfer(address indexed from, address indexed to, uint256 indexed tokenId);
    event Approval(address indexed owner, address indexed approved, uint256 indexed tokenId);
    event ApprovalForAll(address indexed owner, address indexed operator, bool approved);

    event Minted(uint256 indexed id, address indexed minter, address indexed originalBroker);
    event Listed(uint256 indexed id, address indexed seller, uint256 price);
    event Delisted(uint256 indexed id, address indexed seller);
    event Sold(uint256 indexed id, address indexed seller, address indexed buyer, uint256 price, address broker);
    /// @notice One per share of every mint and sale. `recipient` is the paid address or ledger party.
    event Share(uint256 indexed id, Role indexed role, address indexed recipient, uint256 amount);
    /// @notice A push was refused; `amount` was added to pending[recipient].
    event PaymentDeferred(address indexed recipient, uint256 amount);
    event Withdrawn(address indexed recipient, uint256 amount);

    error ZeroAddress();
    error WrongPayment(uint256 sent, uint256 required);
    error SoldOut();
    error InvalidBroker(address broker);
    error NonexistentToken(uint256 id);
    error NotAuthorized();
    error InvalidRecipient(address to);
    error InvalidPrice(uint256 price);
    error NotListed(uint256 id);
    error NotSeller(address caller);
    error NothingToWithdraw();
    error TransferFailed();
    error UnsafeRecipient(address to);
    error Reentrancy();

    // ----------------------------------------------------------------------------------------
    // Storage
    // ----------------------------------------------------------------------------------------

    /// @notice Broker named at mint, written once in mint() and never again (zero = none).
    mapping(uint256 id => address broker) public originalBroker;
    /// @notice Wei owed to recipients whose push was refused; claim with withdraw().
    mapping(address recipient => uint256 amount) public pending;
    mapping(address owner => mapping(address operator => bool)) public isApprovedForAll;

    mapping(uint256 id => address) private _ownerOf;
    mapping(address owner => uint256) private _balanceOf;
    mapping(uint256 id => address) private _approved;
    mapping(uint256 id => Listing) private _listings;
    uint256 private _totalSupply;
    uint256 private _locked = 1;

    modifier nonReentrant() {
        if (_locked != 1) revert Reentrancy();
        _locked = 2;
        _;
        _locked = 1;
    }

    function _isLocked() internal view returns (bool) {
        return _locked == 2;
    }

    constructor(
        address ledger_,
        address renderer_,
        address ops_,
        address artist_,
        address infrastructure_,
        address treasury_
    ) {
        if (
            ledger_ == address(0) || renderer_ == address(0) || ops_ == address(0) || artist_ == address(0)
                || infrastructure_ == address(0) || treasury_ == address(0)
        ) revert ZeroAddress();
        ledger = IBrokerLedger(ledger_);
        renderer = IPlateRenderer(renderer_);
        ops = ops_;
        artist = artist_;
        infrastructure = infrastructure_;
        treasury = treasury_;
    }

    // ----------------------------------------------------------------------------------------
    // Primary mint
    // ----------------------------------------------------------------------------------------

    /// @notice Mints the next id to msg.sender for exactly PRICE and records `broker` as its
    ///         originalBroker forever. `broker` may be zero (none) or msg.sender (self-broker).
    function mint(address broker) external payable nonReentrant returns (uint256 id) {
        if (msg.value != PRICE) revert WrongPayment(msg.value, PRICE);
        uint256 supply = _totalSupply;
        if (supply >= MAX_SUPPLY) revert SoldOut();
        _checkBroker(broker);

        id = supply + 1;
        _totalSupply = id;
        originalBroker[id] = broker;
        _balanceOf[msg.sender] += 1;
        _ownerOf[id] = msg.sender;
        emit Transfer(address(0), msg.sender, id);
        emit Minted(id, msg.sender, broker);

        _payMint(id, broker, msg.value);
    }

    function _payMint(uint256 id, address broker, uint256 value) private {
        uint256 opsShare = value * MINT_OPS_BPS / BPS;
        uint256 buybackShare = value * MINT_BUYBACK_BPS / BPS;
        uint256 artistShare = value * MINT_ARTIST_BPS / BPS;
        uint256 brokerLedgerShare = value * MINT_BROKER_LEDGER_BPS / BPS;
        uint256 brokerDirectShare = value * MINT_BROKER_DIRECT_BPS / BPS;
        // Remainder: equals value * 5,300 / 10,000 exactly because PRICE is a multiple of 10,000 wei.
        uint256 infraShare = value - opsShare - buybackShare - artistShare - brokerLedgerShare - brokerDirectShare;

        // Every Share event first, then every transfer.
        emit Share(id, Role.Ops, ops, opsShare);
        emit Share(id, Role.Buyback, BUYBACK, buybackShare);
        if (broker != address(0)) {
            emit Share(id, Role.BrokerLedger, broker, brokerLedgerShare);
            emit Share(id, Role.BrokerDirect, broker, brokerDirectShare);
        } else {
            emit Share(id, Role.BrokerlessBuyback, BUYBACK, brokerLedgerShare);
            emit Share(id, Role.BrokerlessTreasury, treasury, brokerDirectShare);
        }
        emit Share(id, Role.Artist, artist, artistShare);
        emit Share(id, Role.Infrastructure, infrastructure, infraShare);

        if (broker != address(0)) {
            ledger.credit{value: buybackShare}(BUYBACK);
            ledger.credit{value: brokerLedgerShare}(broker);
            _push(broker, brokerDirectShare);
        } else {
            ledger.credit{value: buybackShare + brokerLedgerShare}(BUYBACK);
            _push(treasury, brokerDirectShare);
        }
        _push(ops, opsShare);
        _push(artist, artistShare);
        _push(infrastructure, infraShare);
    }

    // ----------------------------------------------------------------------------------------
    // Resale escrow
    // ----------------------------------------------------------------------------------------

    /// @notice Lists `id` for `price` wei, moving the piece into this contract. Callable by the
    ///         owner or an approved address; the owner is recorded as seller.
    function list(uint256 id, uint256 price) external nonReentrant {
        address owner = _ownerOf[id];
        if (owner == address(0)) revert NonexistentToken(id);
        if (!_isApprovedOrOwner(msg.sender, owner, id)) revert NotAuthorized();
        if (price == 0 || price % PRICE_UNIT != 0) revert InvalidPrice(price);
        _listings[id] = Listing({seller: owner, price: price});
        _transfer(owner, address(this), id);
        emit Listed(id, owner, price);
    }

    /// @notice Returns a listed piece to its seller. Only the seller may delist.
    function delist(uint256 id) external nonReentrant {
        address seller = _listings[id].seller;
        if (seller == address(0)) revert NotListed(id);
        if (msg.sender != seller) revert NotSeller(msg.sender);
        delete _listings[id];
        _transfer(address(this), seller, id);
        emit Delisted(id, seller);
    }

    /// @notice Buys listed `id` for exactly its price, naming the buyer's `broker` (zero allowed).
    function buy(uint256 id, address broker) external payable nonReentrant {
        Listing memory l = _listings[id];
        if (l.seller == address(0)) revert NotListed(id);
        if (msg.value != l.price) revert WrongPayment(msg.value, l.price);
        _checkBroker(broker);

        delete _listings[id];
        _transfer(address(this), msg.sender, id);
        emit Sold(id, l.seller, msg.sender, msg.value, broker);

        _payResale(id, l.seller, broker, msg.value);
    }

    function _payResale(uint256 id, address seller, address broker, uint256 value) private {
        // The listing grid makes division exact. Each rate <= BPS, so units * rate <= value.
        uint256 units = value / BPS;
        uint256 artistShare = units * RESALE_ARTIST_BPS;
        uint256 brokerShare = units * RESALE_BROKER_BPS;
        uint256 grandfatherShare = units * RESALE_GRANDFATHER_BPS;
        // The seller receives exactly 9,000 wei per grid unit.
        uint256 sellerShare = value - artistShare - brokerShare - grandfatherShare;

        address gf = originalBroker[id];
        address brokerKey = broker != address(0) ? broker : BUYBACK;
        address gfTarget = gf != address(0) ? gf : treasury;

        // Every Share event first, then every transfer.
        emit Share(id, Role.Seller, seller, sellerShare);
        emit Share(id, Role.Artist, artist, artistShare);
        emit Share(id, broker != address(0) ? Role.ResaleBroker : Role.ResaleBuyback, brokerKey, brokerShare);
        emit Share(id, gf != address(0) ? Role.Grandfather : Role.GrandfatherTreasury, gfTarget, grandfatherShare);

        ledger.credit{value: brokerShare}(brokerKey);
        _push(seller, sellerShare);
        _push(artist, artistShare);
        _push(gfTarget, grandfatherShare);
    }

    // ----------------------------------------------------------------------------------------
    // Pull-payment fallback
    // ----------------------------------------------------------------------------------------

    /// @notice Pays the caller everything in pending[msg.sender] (all remaining gas forwarded).
    function withdraw() external nonReentrant {
        uint256 amount = pending[msg.sender];
        if (amount == 0) revert NothingToWithdraw();
        pending[msg.sender] = 0;
        emit Withdrawn(msg.sender, amount);
        (bool ok,) = payable(msg.sender).call{value: amount}("");
        if (!ok) revert TransferFailed();
    }

    // ----------------------------------------------------------------------------------------
    // Views
    // ----------------------------------------------------------------------------------------

    function totalSupply() external view returns (uint256) {
        return _totalSupply;
    }

    /// @notice Listing of `id`; seller == address(0) means not listed.
    function listings(uint256 id) external view returns (address seller, uint256 price) {
        Listing storage l = _listings[id];
        return (l.seller, l.price);
    }

    function ownerOf(uint256 id) public view returns (address owner) {
        owner = _ownerOf[id];
        if (owner == address(0)) revert NonexistentToken(id);
    }

    function balanceOf(address owner) external view returns (uint256) {
        if (owner == address(0)) revert ZeroAddress();
        return _balanceOf[owner];
    }

    function getApproved(uint256 id) external view returns (address) {
        if (_ownerOf[id] == address(0)) revert NonexistentToken(id);
        return _approved[id];
    }

    function supportsInterface(bytes4 interfaceId) external pure returns (bool) {
        return
            interfaceId == 0x01ffc9a7 // ERC-165
                || interfaceId == 0x80ac58cd // ERC-721
                || interfaceId == 0x5b5e139f; // ERC-721 Metadata
    }

    /// @notice data:application/json;base64 metadata whose image is the renderer's SVG, base64-encoded.
    function tokenURI(uint256 id) external view returns (string memory) {
        if (_ownerOf[id] == address(0)) revert NonexistentToken(id);
        string memory image = string.concat("data:image/svg+xml;base64,", Base64.encode(bytes(renderer.svg(id))));
        string memory head = string.concat(
            '{"name":"',
            name,
            " #",
            id.toString(),
            '","description":"Proof House Drop 002 Custom Submission #0. ',
            "Meridian plate ",
            id.toString(),
            ' of 360, rendered fully on-chain."'
        );
        string memory attrs = string.concat(
            ',"attributes":[{"trait_type":"Meridian","value":',
            id.toString(),
            '},{"trait_type":"Original Broker","value":"',
            originalBroker[id].toHexString(),
            '"}]'
        );
        string memory json = string.concat(head, attrs, ',"image":"', image, '"}');
        return string.concat("data:application/json;base64,", Base64.encode(bytes(json)));
    }

    // ----------------------------------------------------------------------------------------
    // ERC-721 transfers (move no ETH)
    // ----------------------------------------------------------------------------------------

    function approve(address spender, uint256 id) external {
        address owner = ownerOf(id);
        if (msg.sender != owner && !isApprovedForAll[owner][msg.sender]) revert NotAuthorized();
        _approved[id] = spender;
        emit Approval(owner, spender, id);
    }

    function setApprovalForAll(address operator, bool approved) external {
        isApprovedForAll[msg.sender][operator] = approved;
        emit ApprovalForAll(msg.sender, operator, approved);
    }

    function transferFrom(address from, address to, uint256 id) public {
        address owner = ownerOf(id);
        if (owner != from) revert NotAuthorized();
        if (to == address(0) || to == address(this)) revert InvalidRecipient(to);
        if (!_isApprovedOrOwner(msg.sender, owner, id)) revert NotAuthorized();
        _transfer(from, to, id);
    }

    function safeTransferFrom(address from, address to, uint256 id) external {
        safeTransferFrom(from, to, id, "");
    }

    function safeTransferFrom(address from, address to, uint256 id, bytes memory data) public {
        transferFrom(from, to, id);
        if (to.code.length != 0) {
            if (
                IERC721Receiver(to).onERC721Received(msg.sender, from, id, data)
                    != IERC721Receiver.onERC721Received.selector
            ) {
                revert UnsafeRecipient(to);
            }
        }
    }

    // ----------------------------------------------------------------------------------------
    // Internals
    // ----------------------------------------------------------------------------------------

    function _isApprovedOrOwner(address spender, address owner, uint256 id) private view returns (bool) {
        return spender == owner || isApprovedForAll[owner][spender] || _approved[id] == spender;
    }

    function _transfer(address from, address to, uint256 id) private {
        delete _approved[id];
        unchecked {
            _balanceOf[from] -= 1;
            _balanceOf[to] += 1;
        }
        _ownerOf[id] = to;
        emit Transfer(from, to, id);
    }

    /// @dev Brokers that could never claim (this contract, the ledger, the BUYBACK key) are refused.
    function _checkBroker(address broker) internal view virtual {
        if (broker == address(this) || broker == address(ledger) || broker == BUYBACK) revert InvalidBroker(broker);
    }

    /// @dev Sends `amount` with PUSH_GAS; if refused, the amount stays here as pending[to].
    function _push(address to, uint256 amount) private {
        bool ok;
        // No return data is copied, so a recipient cannot grief the caller with a return bomb.
        assembly ("memory-safe") {
            ok := call(PUSH_GAS, to, amount, 0, 0, 0, 0)
        }
        if (!ok) {
            pending[to] += amount;
            emit PaymentDeferred(to, amount);
        }
    }
}
