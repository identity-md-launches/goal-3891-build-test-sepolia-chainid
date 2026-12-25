// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";
import {WhatWorldEdition} from "../../src/WhatWorldEdition.sol";
import {ConservationHandler, SwitchPayee} from "./ConservationHandler.sol";

/// @notice Stateful conservation campaign on the real WhatWorldEdition. Local simulation only.
/// @dev Bounds are set inline so foundry.toml stays frozen; Foundry reads them only from the concrete
///      contract, so each one declares invariant_Conservation itself. fail-on-revert makes any unexpected revert
///      in an action a failure. The seed is foundry.toml's fuzz seed unless --fuzz-seed is given.
abstract contract ConservationBase is Test {
    address internal constant TREASURY = 0x4e0fA57Bde726079356537E2F34d671E9F41ADbc;
    uint256 internal constant SCRIPT_STEPS = 560;

    ConservationHandler internal handler;
    WhatWorldEdition internal edition;

    /// @return roles ops, artist, infrastructure, treasury, burner
    function _roles(address trader) internal virtual returns (address[5] memory roles);

    function _withSurplus() internal pure virtual returns (bool) {
        return false;
    }

    function setUp() public {
        vm.chainId(11155111);
        vm.etch(TREASURY, type(SwitchPayee).runtimeCode);
        address trader = address(new SwitchPayee());
        address[5] memory roles = _roles(trader);
        edition = new WhatWorldEdition(roles[0], roles[1], roles[2], roles[4]);

        address[] memory parties = new address[](10);
        parties[0] = makeAddr("invariant alice");
        parties[1] = trader;
        parties[2] = makeAddr("invariant bob");
        parties[3] = address(new SwitchPayee());
        parties[4] = makeAddr("invariant carol");
        for (uint256 i; i < 5; ++i) {
            parties[5 + i] = roles[i];
        }
        handler = new ConservationHandler(edition, roles, parties);
        handler.seed();
        handler.reconcile();
        _assertCoverage(1);

        bytes4[] memory selectors = new bytes4[](_withSurplus() ? 14 : 13);
        selectors[0] = handler.mint.selector;
        selectors[1] = handler.listOwn.selector;
        selectors[2] = handler.listAsOperator.selector;
        selectors[3] = handler.cancel.selector;
        selectors[4] = handler.buy.selector;
        selectors[5] = handler.gift.selector;
        selectors[6] = handler.giftRefusedThenRetried.selector;
        selectors[7] = handler.deferPush.selector;
        selectors[8] = handler.withdrawPending.selector;
        selectors[9] = handler.claimLedger.selector;
        selectors[10] = handler.release.selector;
        selectors[11] = handler.invalid.selector;
        selectors[12] = handler.setMode.selector;
        if (_withSurplus()) selectors[13] = handler.forceSurplus.selector;
        targetContract(address(handler));
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    /// @notice After every action: gross = payouts + liabilities, exact backing, per-party amounts,
    ///         supply, escrow and owners, fixed originalBroker and unchanged recipients.
    function _checkConservation() internal view {
        handler.reconcile();
        if (!_withSurplus()) assertEq(handler.surplus(), 0, "normal sequences have no surplus");
    }

    /// @dev End of each run: no action was a no-op, and every wei can be claimed exactly once.
    function afterInvariant() public {
        assertGt(handler.actions(), 0, "no action ran");
        assertGe(handler.successes() - handler.seededSuccesses(), handler.actions(), "an action did nothing");
        handler.drain();
    }

    /// @notice Fixed long sequence that shows how often each operation succeeds.
    function test_ScriptedCampaignCoversEveryOperation() public {
        uint256 kinds = _withSurplus() ? 14 : 13;
        for (uint256 i; i < SCRIPT_STEPS; ++i) {
            // Every kind equally often, in an order that changes from round to round.
            uint256 entropy = uint256(keccak256(abi.encode(uint256(0x2002), i)));
            uint256 which = (i % kinds * 5 + uint256(keccak256(abi.encode(i / kinds)))) % kinds;
            handler.act(which, entropy);
            _reconcileUnmetered();
        }
        assertEq(handler.actions(), SCRIPT_STEPS);
        _assertCoverage(10);
        assertGt(handler.reentryAttempts(), 10, "re-entry coverage");
        _logCounts();
        handler.drain();
    }

    /// @notice Sells all 360 pieces with trades in between, then checks the cap and drains.
    function test_SelloutConservesAndStops() public {
        uint256 i;
        while (handler.supply() < 360) {
            uint256 entropy = uint256(keccak256(abi.encode("sellout", i)));
            handler.act(i % 4 == 3 ? 1 + entropy % 12 : 0, entropy);
            if (++i % 16 == 0) _reconcileUnmetered();
        }
        _reconcileUnmetered();
        uint256 refusedBefore = handler.count(ConservationHandler.Op.InvalidRefused);
        uint256 grossBefore = handler.gross();
        handler.mint(1, 2);
        assertEq(handler.count(ConservationHandler.Op.InvalidRefused), refusedBefore + 1, "361st mint refused");
        assertEq(handler.gross(), grossBefore);
        // Every other action keeps working after sellout.
        for (uint256 a = 1; a < 13; ++a) {
            handler.act(a, a);
            _reconcileUnmetered();
        }
        assertEq(edition.totalSupply(), 360);
        handler.drain();
    }

    /// @dev Checks after every step would exhaust the test's gas limit. They are views, so leaving them
    ///      unmetered changes no action.
    function _reconcileUnmetered() private {
        vm.pauseGasMetering();
        handler.reconcile();
        vm.resumeGasMetering();
    }

    function _assertCoverage(uint256 least) private view {
        assertGe(handler.selfBrokerMints(), least == 1 ? 1 : 5, "self-broker mint coverage");
        for (uint256 k; k < handler.OPS(); ++k) {
            ConservationHandler.Op op = ConservationHandler.Op(k);
            // The prologue forces no ETH; only the surplus campaign does.
            if (op == ConservationHandler.Op.Surplus && (least == 1 || !_withSurplus())) continue;
            assertGe(handler.count(op), least, string.concat("coverage of op ", vm.toString(k)));
        }
    }

    function _logCounts() private view {
        string[21] memory names = [
            "mint, broker",
            "mint, no broker",
            "list",
            "list by operator",
            "cancel",
            "buy",
            "buy, no active broker",
            "buy, no original broker",
            "colliding roles",
            "gift",
            "gift refused",
            "push deferred",
            "pending withdrawn",
            "pending claim refused",
            "ledger claimed",
            "ledger claim refused",
            "BUYBACK released",
            "BUYBACK release refused",
            "invalid call refused",
            "payee mode changed",
            "surplus forced"
        ];
        for (uint256 k; k < names.length; ++k) {
            console2.log(names[k], handler.count(ConservationHandler.Op(k)));
        }
        console2.log("re-entry attempts", handler.reentryAttempts());
        console2.log("self-broker mints", handler.selfBrokerMints());
        console2.log("supply", handler.supply());
        console2.log("gross wei", handler.gross());
    }
}

/// @notice Every role is a different switchable contract.
contract ConservationDistinctRolesTest is ConservationBase {
    /// forge-config: default.invariant.runs = 32
    /// forge-config: default.invariant.depth = 100
    /// forge-config: default.invariant.fail-on-revert = true
    function invariant_Conservation() public view {
        _checkConservation();
    }

    function _roles(address) internal override returns (address[5] memory) {
        return [
            address(new SwitchPayee()),
            address(new SwitchPayee()),
            address(new SwitchPayee()),
            TREASURY,
            address(new SwitchPayee())
        ];
    }
}

/// @notice Treasury is also ops; one trader is also artist, infrastructure and burner.
contract ConservationCollidingRolesTest is ConservationBase {
    /// forge-config: default.invariant.runs = 32
    /// forge-config: default.invariant.depth = 100
    /// forge-config: default.invariant.fail-on-revert = true
    function invariant_Conservation() public view {
        _checkConservation();
    }

    function _roles(address trader) internal pure override returns (address[5] memory) {
        return [TREASURY, trader, trader, TREASURY, trader];
    }
}

/// @notice Adds ETH forced in by SELFDESTRUCT, which must stay a separate, unclaimable surplus.
contract ConservationForcedSurplusTest is ConservationBase {
    /// forge-config: default.invariant.runs = 32
    /// forge-config: default.invariant.depth = 100
    /// forge-config: default.invariant.fail-on-revert = true
    function invariant_Conservation() public view {
        _checkConservation();
    }

    function _roles(address) internal override returns (address[5] memory) {
        return [
            address(new SwitchPayee()),
            address(new SwitchPayee()),
            address(new SwitchPayee()),
            TREASURY,
            address(new SwitchPayee())
        ];
    }

    function _withSurplus() internal pure override returns (bool) {
        return true;
    }
}
