// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {TimeLockMerkleDropH19} from "../src/TimeLockMerkleDropH19.sol";
import {DropTestBase} from "./helpers/DropTestBase.sol";
import {AcceptingReceiver, RejectingReceiver, ReenteringReceiver} from "./helpers/Receivers.sol";

contract TimeLockMerkleDropH19Test is DropTestBase {
    function testFixedParametersAndMetadata() public view {
        assertEq(production.DROP_HOUR(), 19);
        assertEq(production.UNLOCK_AT(), UNLOCK);
        assertEq(production.EXPIRES_AT(), EXPIRY);
        assertEq(production.EXPIRES_AT() - production.UNLOCK_AT(), 86_400);
        assertEq(production.MERKLE_ROOT(), ROOT);
        assertEq(production.symbol(), "TLMD19");
        assertEq(production.totalSupply(), 0);
        assertEq(production.owner(), OWNER);
        assertFalse(production.isClaimed(0));
        assertFalse(production.isClaimed(type(uint256).max));
        // The fixture differs from production only in the root word.
        assertEq(drop.MERKLE_ROOT(), TEST_ROOT);
        assertEq(address(drop).code.length, address(production).code.length);
        _assertUnclaimed(0);
        _assertUnclaimed(type(uint256).max);
    }

    function testEtchedFixtureDiffersFromProductionOnlyInRootWord() public {
        TimeLockMerkleDropH19 copy = new TimeLockMerkleDropH19();
        uint256 forward = _etchRoot(copy, ROOT, TEST_ROOT);
        assertEq(address(copy).code, address(drop).code, "fixture bytes");
        uint256 backward = _etchRoot(copy, TEST_ROOT, ROOT);
        assertEq(forward, backward, "same number of root words swapped");
        assertEq(address(copy).code, address(production).code, "round trip restores production bytes");
    }

    function testWindowBoundaries() public {
        assertFalse(drop.isWindowOpen());
        vm.warp(UNLOCK);
        assertTrue(drop.isWindowOpen());
        vm.warp(EXPIRY - 1);
        assertTrue(drop.isWindowOpen());
        vm.warp(EXPIRY);
        assertFalse(drop.isWindowOpen());
        vm.warp(type(uint256).max);
        assertFalse(drop.isWindowOpen());
    }

    function testClaimRevertsOneSecondBeforeUnlock() public {
        vm.expectRevert(TimeLockMerkleDropH19.NotYetUnlocked.selector);
        drop.claim(19, LEAF_A, _proofA());
        _assertUnclaimed(19);
    }

    function testClaimAtUnlockStoresRecordAndEmitsAllFields() public {
        vm.warp(UNLOCK);
        vm.expectEmit(true, true, true, true, address(drop));
        emit TimeLockMerkleDropH19.DropClaimed(19, 19, alice, LEAF_A, uint64(UNLOCK));
        _claim(19, alice);
        assertTrue(drop.isClaimed(19));
        _assertRecord(19, alice, LEAF_A, uint64(UNLOCK));
    }

    function testClaimAtLastValidSecond() public {
        vm.warp(EXPIRY - 1);
        vm.expectEmit(true, true, true, true, address(drop));
        emit TimeLockMerkleDropH19.DropClaimed(19, 256, bob, LEAF_A, uint64(EXPIRY - 1));
        _claim(256, bob);
        assertTrue(drop.isClaimed(256));
        _assertRecord(256, bob, LEAF_A, uint64(EXPIRY - 1));
    }

    function testEveryTestLeafClaimsWithItsOwnProof() public {
        vm.warp(UNLOCK);
        address carol = makeAddr("carol");
        vm.prank(alice);
        drop.claim(0, LEAF_A, _proofA());
        vm.prank(bob);
        drop.claim(1, LEAF_B, _proofB());
        vm.prank(carol);
        drop.claim(2, LEAF_C, _proofC());
        _assertRecord(0, alice, LEAF_A, uint64(UNLOCK));
        _assertRecord(1, bob, LEAF_B, uint64(UNLOCK));
        _assertRecord(2, carol, LEAF_C, uint64(UNLOCK));
    }

    function testClaimRevertsExactlyAtExpiry() public {
        vm.warp(EXPIRY);
        vm.expectRevert(TimeLockMerkleDropH19.DropExpired.selector);
        drop.claim(19, LEAF_A, _proofA());
        _assertUnclaimed(19);
    }

    function testClaimRevertsAfterExpiry() public {
        vm.warp(type(uint256).max);
        vm.expectRevert(TimeLockMerkleDropH19.DropExpired.selector);
        drop.claim(type(uint256).max, LEAF_A, _proofA());
        _assertUnclaimed(type(uint256).max);
    }

    /// @dev The public root with an empty proof satisfies the plain OpenZeppelin predicate but
    ///      proves no membership; claim() must refuse it on the production bytecode at both ends
    ///      of the window, at a small index and at the maximum index.
    function testProductionRejectsRootAsLeafWithEmptyProof() public {
        bytes32[] memory empty = new bytes32[](0);
        assertTrue(production.verifyLeaf(ROOT, empty), "plain predicate accepts root as leaf");

        vm.warp(UNLOCK);
        vm.prank(address(0xBAD));
        vm.expectRevert(TimeLockMerkleDropH19.InvalidProof.selector);
        production.claim(7, ROOT, empty);
        assertFalse(production.isClaimed(7));
        (address claimant, bytes32 leaf, uint64 claimedAt) = production.claimRecord(7);
        assertEq(claimant, address(0));
        assertEq(leaf, bytes32(0));
        assertEq(claimedAt, 0);

        vm.warp(EXPIRY - 1);
        vm.prank(address(0xBAD));
        vm.expectRevert(TimeLockMerkleDropH19.InvalidProof.selector);
        production.claim(type(uint256).max, ROOT, empty);
        assertFalse(production.isClaimed(type(uint256).max));
    }

    function testEmptyProofRejectedEvenWhenVerifyLeafPasses() public {
        bytes32[] memory empty = new bytes32[](0);
        assertTrue(drop.verifyLeaf(TEST_ROOT, empty));
        vm.warp(UNLOCK);
        vm.expectRevert(TimeLockMerkleDropH19.InvalidProof.selector);
        drop.claim(19, TEST_ROOT, empty);
        _assertUnclaimed(19);
        // A genuine member is unaffected and can still take the index afterwards.
        _claim(19, alice);
        _assertRecord(19, alice, LEAF_A, uint64(UNLOCK));
    }

    function testInvalidLeafDoesNotConsumeIndexOrEmitClaim() public {
        vm.warp(UNLOCK);
        vm.recordLogs();
        vm.expectRevert(TimeLockMerkleDropH19.InvalidProof.selector);
        drop.claim(19, bytes32(uint256(1)), _proofA());
        assertEq(vm.getRecordedLogs().length, 0);
        _assertUnclaimed(19);
        _claim(19, alice);
        _assertRecord(19, alice, LEAF_A, uint64(UNLOCK));
    }

    function testInvalidNonEmptyProofDoesNotConsumeIndex() public {
        vm.warp(UNLOCK);
        bytes32[] memory proof = new bytes32[](2);
        proof[0] = keccak256("invalid sibling one");
        proof[1] = keccak256("invalid sibling two");
        assertFalse(drop.verifyLeaf(LEAF_A, proof));
        vm.expectRevert(TimeLockMerkleDropH19.InvalidProof.selector);
        drop.claim(19, LEAF_A, proof);
        _assertUnclaimed(19);
    }

    function testWrongSiblingOrderIsRejected() public {
        vm.warp(UNLOCK);
        bytes32[] memory proof = new bytes32[](2);
        proof[0] = LEAF_C;
        proof[1] = LEAF_B;
        assertFalse(drop.verifyLeaf(LEAF_A, proof));
        vm.expectRevert(TimeLockMerkleDropH19.InvalidProof.selector);
        drop.claim(19, LEAF_A, proof);
        _assertUnclaimed(19);
    }

    function testDuplicateClaimPreservesFirstClaimantAndTime() public {
        vm.warp(UNLOCK);
        _claim(19, alice);
        vm.warp(UNLOCK + 1);
        vm.prank(bob);
        vm.expectRevert(TimeLockMerkleDropH19.AlreadyClaimed.selector);
        drop.claim(19, LEAF_B, _proofB());
        _assertRecord(19, alice, LEAF_A, uint64(UNLOCK));
    }

    function testDuplicateErrorPrecedesInvalidProof() public {
        vm.warp(UNLOCK);
        _claim(19, alice);
        vm.expectRevert(TimeLockMerkleDropH19.AlreadyClaimed.selector);
        drop.claim(19, bytes32(0), new bytes32[](0));
    }

    function testTimeErrorsPrecedeDuplicateAndInvalidProof() public {
        vm.warp(UNLOCK);
        _claim(19, alice);
        vm.warp(EXPIRY);
        vm.expectRevert(TimeLockMerkleDropH19.DropExpired.selector);
        drop.claim(19, bytes32(0), new bytes32[](0));
        // Backward warp is test-only: also exercises precedence over existing state before unlock.
        vm.warp(UNLOCK - 1);
        vm.expectRevert(TimeLockMerkleDropH19.NotYetUnlocked.selector);
        drop.claim(19, bytes32(0), new bytes32[](0));
        _assertRecord(19, alice, LEAF_A, uint64(UNLOCK));
    }

    /// @dev Documented limitation of the briefed interface: a leaf is bound to neither an index
    ///      nor a caller, so one genuine proof records at any unused index.
    function testProofIsReusableAtDistinctIndicesByDifferentCallers() public {
        vm.warp(UNLOCK);
        _claim(0, alice);
        _claim(1, bob);
        _assertRecord(0, alice, LEAF_A, uint64(UNLOCK));
        _assertRecord(1, bob, LEAF_A, uint64(UNLOCK));
        assertTrue(drop.isClaimed(0));
        assertTrue(drop.isClaimed(1));
    }

    function testBitmapWordBoundariesAndMaximumIndex() public {
        vm.warp(UNLOCK);
        uint256[7] memory indices = [uint256(0), 1, 254, 255, 256, 511, type(uint256).max];
        for (uint256 i; i < indices.length; ++i) {
            _assertUnclaimed(indices[i]);
            _claim(indices[i], alice);
        }
        for (uint256 i; i < indices.length; ++i) {
            assertTrue(drop.isClaimed(indices[i]));
            _assertRecord(indices[i], alice, LEAF_A, uint64(UNLOCK));
        }
        _assertUnclaimed(2);
        _assertUnclaimed(253);
        _assertUnclaimed(257);
        _assertUnclaimed(510);
        _assertUnclaimed(512);
        _assertUnclaimed(type(uint256).max - 1);
    }

    function testVerifyLeafIgnoresWindowAndClaimStatus() public {
        bytes32[] memory proof = _proofA();
        assertTrue(drop.verifyLeaf(LEAF_A, proof));
        assertFalse(drop.verifyLeaf(bytes32(0), proof));
        assertFalse(drop.verifyLeaf(LEAF_B, proof));
        vm.warp(UNLOCK);
        _claim(19, alice);
        assertTrue(drop.verifyLeaf(LEAF_A, proof));
        vm.warp(EXPIRY);
        assertTrue(drop.verifyLeaf(LEAF_A, proof));
        assertFalse(drop.verifyLeaf(bytes32(0), proof));
        // verifyLeaf is the verbatim OpenZeppelin predicate; only claim() adds the empty-proof gate.
        assertTrue(production.verifyLeaf(ROOT, new bytes32[](0)));
    }

    function testClaimDoesNotPayMintOrChargeFees() public {
        vm.deal(address(drop), 3 ether);
        vm.deal(alice, 1 ether);
        vm.warp(UNLOCK);
        _claim(19, alice);
        assertEq(address(drop).balance, 3 ether);
        assertEq(alice.balance, 1 ether);
        assertEq(drop.totalSupply(), 0);
    }

    function testClaimRejectsAttachedEther() public {
        vm.deal(alice, 1 ether);
        vm.warp(UNLOCK);
        vm.prank(alice);
        (bool success,) = address(drop).call{value: 1 wei}(
            abi.encodeCall(TimeLockMerkleDropH19.claim, (19, LEAF_A, _proofA()))
        );
        assertFalse(success);
        assertEq(address(drop).balance, 0);
        _assertUnclaimed(19);
    }

    function testOptionalEthDepositEmitsReceiptBeforeAndAfterExpiry() public {
        vm.deal(alice, 2 ether);
        vm.expectEmit(true, false, false, true, address(drop));
        emit TimeLockMerkleDropH19.NativeReceived(alice, 1 ether);
        vm.prank(alice);
        (bool first,) = address(drop).call{value: 1 ether}("");
        assertTrue(first);
        vm.warp(EXPIRY);
        vm.prank(alice);
        (bool second,) = address(drop).call{value: 1 ether}("");
        assertTrue(second);
        assertEq(address(drop).balance, 2 ether);
        _assertUnclaimed(19);
    }

    function testUnknownCallWithEthRevertsWithoutTakingFunds() public {
        vm.deal(alice, 1 ether);
        vm.prank(alice);
        (bool success,) = address(drop).call{value: 1 ether}(hex"ffffffff");
        assertFalse(success);
        assertEq(alice.balance, 1 ether);
        assertEq(address(drop).balance, 0);
    }

    function testOwnerCannotSweepBeforeUnlockOrDuringWindow() public {
        vm.deal(address(drop), 2 ether);
        uint256[3] memory timestamps = [UNLOCK - 1, UNLOCK, EXPIRY - 1];
        for (uint256 i; i < timestamps.length; ++i) {
            vm.warp(timestamps[i]);
            vm.prank(OWNER);
            vm.expectRevert(TimeLockMerkleDropH19.NotYetExpired.selector);
            drop.sweepAfterExpiry(payable(bob));
            assertEq(address(drop).balance, 2 ether);
            assertEq(bob.balance, 0);
        }
    }

    function testOwnerCanSweepExactlyAtExpiryWithEvent() public {
        vm.deal(address(drop), 2 ether);
        vm.warp(EXPIRY);
        vm.expectEmit(true, false, false, true, address(drop));
        emit TimeLockMerkleDropH19.SweptAfterExpiry(bob, 2 ether);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(bob.balance, 2 ether);
        assertEq(address(drop).balance, 0);
    }

    function testOwnerCanSweepAfterExpiryToContractReceiver() public {
        AcceptingReceiver receiver = new AcceptingReceiver();
        vm.deal(address(drop), 3 ether);
        vm.warp(EXPIRY + 1);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(address(receiver)));
        assertEq(receiver.received(), 3 ether);
        assertEq(receiver.calls(), 1);
        assertEq(address(drop).balance, 0);
    }

    function testUnauthorizedCannotSweepBeforeOrAfterExpiry() public {
        vm.deal(address(drop), 2 ether);
        vm.prank(alice);
        vm.expectRevert(TimeLockMerkleDropH19.NotOwner.selector);
        drop.sweepAfterExpiry(payable(alice));
        vm.warp(EXPIRY);
        vm.prank(alice);
        vm.expectRevert(TimeLockMerkleDropH19.NotOwner.selector);
        drop.sweepAfterExpiry(payable(alice));
        assertEq(address(drop).balance, 2 ether);
    }

    function testRejectingRecipientPreservesFundsAndAllowsRetry() public {
        RejectingReceiver receiver = new RejectingReceiver();
        vm.deal(address(drop), 2 ether);
        vm.warp(EXPIRY);
        vm.recordLogs();
        vm.prank(OWNER);
        vm.expectRevert(TimeLockMerkleDropH19.SweepFailed.selector);
        drop.sweepAfterExpiry(payable(address(receiver)));
        assertEq(vm.getRecordedLogs().length, 0);
        assertEq(address(drop).balance, 2 ether);
        assertEq(address(receiver).balance, 0);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(bob.balance, 2 ether);
    }

    function testReentrantSweepHitsGuardAndOuterSweepSucceedsIfCaught() public {
        ReenteringReceiver receiver = new ReenteringReceiver(drop, false);
        vm.deal(address(drop), 2 ether);
        vm.warp(EXPIRY);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(address(receiver)));
        assertTrue(receiver.attempted());
        assertFalse(receiver.succeeded());
        assertEq(
            receiver.revertData(),
            abi.encodeWithSelector(ReentrancyGuard.ReentrancyGuardReentrantCall.selector)
        );
        assertEq(address(receiver).balance, 2 ether);
        assertEq(address(drop).balance, 0);
    }

    function testReentrantRecipientBubblingFailureRollsBackSweep() public {
        ReenteringReceiver receiver = new ReenteringReceiver(drop, true);
        vm.deal(address(drop), 2 ether);
        vm.warp(EXPIRY);
        vm.prank(OWNER);
        vm.expectRevert(TimeLockMerkleDropH19.SweepFailed.selector);
        drop.sweepAfterExpiry(payable(address(receiver)));
        assertFalse(receiver.attempted(), "receiver state must roll back");
        assertEq(address(drop).balance, 2 ether);
        assertEq(address(receiver).balance, 0);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(bob.balance, 2 ether);
    }

    function testSweepRejectsZeroAndSelfRecipients() public {
        vm.deal(address(drop), 2 ether);
        vm.warp(EXPIRY);
        vm.startPrank(OWNER);
        vm.expectRevert(TimeLockMerkleDropH19.InvalidRecipient.selector);
        drop.sweepAfterExpiry(payable(address(0)));
        vm.expectRevert(TimeLockMerkleDropH19.InvalidRecipient.selector);
        drop.sweepAfterExpiry(payable(address(drop)));
        vm.stopPrank();
        assertEq(address(drop).balance, 2 ether);
    }

    function testZeroBalanceSweepSucceedsAndEmitsZero() public {
        AcceptingReceiver receiver = new AcceptingReceiver();
        vm.warp(EXPIRY);
        vm.expectEmit(true, false, false, true, address(drop));
        emit TimeLockMerkleDropH19.SweptAfterExpiry(address(receiver), 0);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(address(receiver)));
        assertEq(receiver.received(), 0);
        assertEq(receiver.calls(), 1);
    }

    function testNewDepositsCanBeSweptAfterAnEarlierSweep() public {
        vm.deal(address(drop), 1 ether);
        vm.warp(EXPIRY);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        vm.deal(alice, 2 ether);
        vm.prank(alice);
        (bool deposited,) = address(drop).call{value: 2 ether}("");
        assertTrue(deposited);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(address(drop).balance, 0);
        assertEq(bob.balance, 3 ether);
    }

    function testClaimRecordPersistsAfterExpiryAndSweep() public {
        vm.warp(UNLOCK);
        _claim(19, alice);
        vm.deal(address(drop), 1 ether);
        vm.warp(EXPIRY);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertTrue(drop.isClaimed(19));
        _assertRecord(19, alice, LEAF_A, uint64(UNLOCK));
        assertEq(drop.totalSupply(), 0);
    }

    function testOwnerHasNoPauseRootChangeOwnershipTransferOrMintEntryPoints() public {
        bytes[5] memory calls = [
            abi.encodeWithSignature("pause()"),
            abi.encodeWithSignature("setMerkleRoot(bytes32)", bytes32(uint256(1))),
            abi.encodeWithSignature("transferOwnership(address)", alice),
            abi.encodeWithSignature("renounceOwnership()"),
            abi.encodeWithSignature("mint(address,uint256)", alice, 1)
        ];
        vm.startPrank(OWNER);
        for (uint256 i; i < calls.length; ++i) {
            (bool success,) = address(production).call(calls[i]);
            assertFalse(success);
        }
        vm.stopPrank();
        assertEq(production.owner(), OWNER);
        assertEq(production.MERKLE_ROOT(), ROOT);
        assertEq(production.totalSupply(), 0);
    }
}
