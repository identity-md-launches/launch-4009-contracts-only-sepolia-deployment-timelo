// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {DropTestBase} from "./helpers/DropTestBase.sol";
import {VaultHandler} from "./helpers/VaultHandler.sol";

/// @notice Random sequences of claims, forgeries, deposits, forced ether, sweeps and time steps.
contract VaultInvariantsTest is DropTestBase {
    VaultHandler internal handler;

    function setUp() public override {
        super.setUp();
        bytes32[] memory leaves = new bytes32[](3);
        (leaves[0], leaves[1], leaves[2]) = (LEAF_A, LEAF_B, LEAF_C);
        bytes32[][] memory proofs = new bytes32[][](3);
        (proofs[0], proofs[1], proofs[2]) = (_proofA(), _proofB(), _proofC());
        handler = new VaultHandler(drop, TEST_ROOT, leaves, proofs);

        bytes4[] memory actions = new bytes4[](8);
        actions[0] = handler.advance.selector;
        actions[1] = handler.claimGenuine.selector;
        actions[2] = handler.claimForged.selector;
        actions[3] = handler.claimWithEther.selector;
        actions[4] = handler.deposit.selector;
        actions[5] = handler.forceEther.selector;
        // Listed twice: sweeping needs time to have passed expiry first.
        actions[6] = handler.sweep.selector;
        actions[7] = handler.sweep.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: actions}));
        targetContract(address(handler));
    }

    /// @notice Every call ended as the model says: the right result or the right error.
    /// forge-config: default.invariant.runs = 256
    /// forge-config: default.invariant.depth = 64
    function invariant_everyCallMatchesTheModel() public view {
        assertEq(handler.violation(), "");
    }

    /// @notice The vault holds what came in less what was swept, and the swept ether is all accounted for.
    /// forge-config: default.invariant.runs = 256
    /// forge-config: default.invariant.depth = 64
    function invariant_etherIsConserved() public view {
        assertEq(address(drop).balance, handler.moneyIn() - handler.moneyOut(), "vault balance");
        assertEq(handler.paidOut(), handler.moneyOut() - handler.refunded(), "recipients");
        if (handler.clock() < EXPIRY) assertEq(handler.paidOut(), 0, "ether left before expiry");
    }

    /// @notice A claim keeps its first claimant, leaf and time for good; nothing else is ever recorded.
    /// forge-config: default.invariant.runs = 256
    /// forge-config: default.invariant.depth = 64
    function invariant_claimsAreFinal() public view {
        uint256 claimed;
        for (uint256 i; i < handler.trackedCount(); ++i) {
            (uint256 index, VaultHandler.Claim memory expected) = handler.tracked(i);
            assertEq(drop.isClaimed(index), expected.claimant != address(0), "flag");
            _assertRecord(index, expected.claimant, expected.leaf, expected.claimedAt);
            if (drop.isClaimed(index)) {
                ++claimed;
                (,, uint64 at) = drop.claimRecord(index);
                assertGe(at, UNLOCK, "claimed before unlock");
                assertLt(at, EXPIRY, "claimed after expiry");
            }
        }
        assertEq(claimed, handler.claimsMade(), "claims recorded");
    }

    /// @notice No sequence changes the terms of the drop or creates supply.
    /// forge-config: default.invariant.runs = 64
    /// forge-config: default.invariant.depth = 64
    function invariant_termsNeverChange() public {
        vm.warp(handler.clock());
        assertEq(drop.isWindowOpen(), handler.clock() >= UNLOCK && handler.clock() < EXPIRY);
        assertEq(drop.totalSupply(), 0);
        assertEq(drop.MERKLE_ROOT(), TEST_ROOT);
        assertEq(drop.owner(), OWNER);
        assertEq(drop.UNLOCK_AT(), UNLOCK);
        assertEq(drop.EXPIRES_AT(), EXPIRY);
    }

    /// @notice The handler really reaches claims, refusals and sweeps, so the invariants are not vacuous.
    function testHandlerReachesEveryOutcome() public {
        handler.deposit(0, 5 ether);
        handler.claimGenuine(0, 0, 0); // too early
        handler.sweep(1, 0); // owner, too early
        assertEq(handler.claimsRefused(), 1);
        assertEq(handler.sweepsRefused(), 1);

        handler.advance(0); // unlock
        assertEq(handler.clock(), UNLOCK);
        for (uint256 how; how < 5; ++how) {
            handler.claimForged(0, 0, 0, how, keccak256("noise"));
        }
        assertEq(handler.claimsRefused(), 6);
        handler.claimWithEther(0, 0, 1);
        handler.claimGenuine(0, 0, 0);
        handler.claimGenuine(1, 0, 1); // duplicate
        handler.advance(1); // last second
        handler.claimGenuine(1, 2, 2);
        assertEq(handler.claimsMade(), 2);
        assertEq(handler.claimsRefused(), 7);

        handler.advance(2); // expiry
        assertEq(handler.clock(), EXPIRY);
        handler.claimGenuine(1, 4, 0);
        assertEq(handler.claimsRefused(), 8);
        handler.sweep(0, 0); // a stranger
        for (uint256 to; to < 7; ++to) {
            handler.forceEther(3 ether);
            handler.sweep(1, to);
        }
        assertEq(handler.sweepsMade(), 4);
        assertEq(handler.sweepsRefused(), 5);
        assertGt(handler.refunded(), 0);

        invariant_everyCallMatchesTheModel();
        invariant_etherIsConserved();
        invariant_claimsAreFinal();
        invariant_termsNeverChange();
    }
}
