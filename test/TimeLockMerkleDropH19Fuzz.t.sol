// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TimeLockMerkleDropH19} from "../src/TimeLockMerkleDropH19.sol";
import {DropTestBase} from "./helpers/DropTestBase.sol";

contract TimeLockMerkleDropH19FuzzTest is DropTestBase {
    function testFuzzWindowPredicate(uint256 timestamp) public {
        vm.warp(timestamp);
        assertEq(drop.isWindowOpen(), timestamp >= UNLOCK && timestamp < EXPIRY);
        assertEq(production.isWindowOpen(), timestamp >= UNLOCK && timestamp < EXPIRY);
    }

    function testFuzzClaimStoresExactCallerIndexAndTime(uint256 index, address claimant, uint256 timestamp)
        public
    {
        vm.assume(claimant != address(0) && claimant != address(vm));
        timestamp = bound(timestamp, UNLOCK, EXPIRY - 1);
        vm.warp(timestamp);
        _assertUnclaimed(index);
        _claim(index, claimant);
        assertTrue(drop.isClaimed(index));
        _assertRecord(index, claimant, LEAF_A, uint64(timestamp));
        vm.expectRevert(TimeLockMerkleDropH19.AlreadyClaimed.selector);
        drop.claim(index, LEAF_A, _proofA());
        _assertRecord(index, claimant, LEAF_A, uint64(timestamp));
    }

    function testFuzzDistinctIndicesNeverShareClaimFlags(uint256 first, uint256 second) public {
        vm.assume(first != second);
        vm.warp(UNLOCK);
        _claim(first, alice);
        _assertUnclaimed(second);
        vm.warp(EXPIRY - 1);
        vm.prank(bob);
        drop.claim(second, LEAF_B, _proofB());
        assertTrue(drop.isClaimed(first));
        assertTrue(drop.isClaimed(second));
        _assertRecord(first, alice, LEAF_A, uint64(UNLOCK));
        _assertRecord(second, bob, LEAF_B, uint64(EXPIRY - 1));
    }

    function testFuzzBitsWithinSameWordRemainIndependent(uint248 word, uint8 bit) public {
        uint256 first = (uint256(word) << 8) | uint256(bit);
        uint256 second = first ^ 1;
        vm.warp(UNLOCK);
        _claim(first, alice);
        _assertUnclaimed(second);
        vm.prank(bob);
        drop.claim(second, LEAF_C, _proofC());
        assertTrue(drop.isClaimed(first));
        assertTrue(drop.isClaimed(second));
        _assertUnclaimed(first ^ 2);
        _assertRecord(first, alice, LEAF_A, uint64(UNLOCK));
        _assertRecord(second, bob, LEAF_C, uint64(UNLOCK));
    }

    function testFuzzUnclaimedIndexHasEmptyRecord(uint256 index) public view {
        _assertUnclaimed(index);
    }

    function testFuzzClaimBeforeUnlockAlwaysReverts(uint256 index, uint256 timestamp, bytes32 leaf) public {
        vm.warp(bound(timestamp, 0, UNLOCK - 1));
        vm.expectRevert(TimeLockMerkleDropH19.NotYetUnlocked.selector);
        drop.claim(index, leaf, _proofA());
        vm.expectRevert(TimeLockMerkleDropH19.NotYetUnlocked.selector);
        drop.claim(index, LEAF_A, _proofA());
        _assertUnclaimed(index);
    }

    function testFuzzClaimAtOrAfterExpiryAlwaysReverts(uint256 index, uint256 timestamp, bytes32 leaf)
        public
    {
        vm.warp(bound(timestamp, EXPIRY, type(uint256).max));
        vm.expectRevert(TimeLockMerkleDropH19.DropExpired.selector);
        drop.claim(index, leaf, _proofA());
        vm.expectRevert(TimeLockMerkleDropH19.DropExpired.selector);
        drop.claim(index, LEAF_A, _proofA());
        _assertUnclaimed(index);
    }

    function testFuzzInvalidLeafDoesNotChangeClaimState(uint256 index, bytes32 leaf, uint256 timestamp)
        public
    {
        vm.assume(leaf != LEAF_A);
        vm.warp(bound(timestamp, UNLOCK, EXPIRY - 1));
        assertFalse(drop.verifyLeaf(leaf, _proofA()));
        vm.expectRevert(TimeLockMerkleDropH19.InvalidProof.selector);
        drop.claim(index, leaf, _proofA());
        _assertUnclaimed(index);
    }

    /// @dev An empty proof never records a claim, whatever the leaf, including the public root
    ///      itself, on both the production bytecode and the test-tree fixture.
    function testFuzzEmptyProofNeverClaims(uint256 index, bytes32 leaf, uint256 timestamp, address caller)
        public
    {
        vm.assume(caller != address(vm));
        vm.warp(bound(timestamp, UNLOCK, EXPIRY - 1));
        bytes32[] memory empty = new bytes32[](0);

        vm.prank(caller);
        vm.expectRevert(TimeLockMerkleDropH19.InvalidProof.selector);
        production.claim(index, leaf, empty);
        vm.prank(caller);
        vm.expectRevert(TimeLockMerkleDropH19.InvalidProof.selector);
        production.claim(index, ROOT, empty);
        assertFalse(production.isClaimed(index));

        vm.prank(caller);
        vm.expectRevert(TimeLockMerkleDropH19.InvalidProof.selector);
        drop.claim(index, leaf, empty);
        vm.prank(caller);
        vm.expectRevert(TimeLockMerkleDropH19.InvalidProof.selector);
        drop.claim(index, TEST_ROOT, empty);
        _assertUnclaimed(index);
    }

    function testFuzzProofMatchesIndependentSortedHashFold(
        uint256 index,
        bytes32 leaf,
        bytes32[8] memory siblings,
        uint8 depth
    ) public {
        uint256 length = uint256(depth) % 9;
        bytes32[] memory proof = new bytes32[](length);
        bytes32 computed = leaf;
        for (uint256 i; i < length; ++i) {
            proof[i] = siblings[i];
            computed = _hashPair(computed, siblings[i]);
        }
        bool verifies = computed == TEST_ROOT;
        assertEq(drop.verifyLeaf(leaf, proof), verifies);
        vm.warp(UNLOCK);
        if (verifies && length > 0) {
            vm.prank(alice);
            drop.claim(index, leaf, proof);
            _assertRecord(index, alice, leaf, uint64(UNLOCK));
        } else {
            vm.expectRevert(TimeLockMerkleDropH19.InvalidProof.selector);
            drop.claim(index, leaf, proof);
            _assertUnclaimed(index);
        }
    }

    function testFuzzGenuineProofClaimsAtAnyIndexAndTimeInWindow(
        uint256 index,
        uint256 timestamp,
        uint8 which
    ) public {
        timestamp = bound(timestamp, UNLOCK, EXPIRY - 1);
        vm.warp(timestamp);
        bytes32 leaf;
        bytes32[] memory proof;
        if (which % 3 == 0) (leaf, proof) = (LEAF_A, _proofA());
        else if (which % 3 == 1) (leaf, proof) = (LEAF_B, _proofB());
        else (leaf, proof) = (LEAF_C, _proofC());
        vm.expectEmit(true, true, true, true, address(drop));
        emit TimeLockMerkleDropH19.DropClaimed(19, index, alice, leaf, uint64(timestamp));
        vm.prank(alice);
        drop.claim(index, leaf, proof);
        _assertRecord(index, alice, leaf, uint64(timestamp));
    }

    function testFuzzOnlyOwnerCanSweep(address caller, uint96 amount) public {
        vm.assume(caller != OWNER && caller != address(vm));
        vm.deal(address(drop), amount);
        vm.warp(EXPIRY);
        vm.prank(caller);
        vm.expectRevert(TimeLockMerkleDropH19.NotOwner.selector);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(address(drop).balance, amount);
        assertEq(bob.balance, 0);
    }

    function testFuzzOwnerCannotSweepBeforeExpiry(uint256 timestamp, uint96 amount) public {
        vm.deal(address(drop), amount);
        vm.warp(bound(timestamp, 0, EXPIRY - 1));
        vm.prank(OWNER);
        vm.expectRevert(TimeLockMerkleDropH19.NotYetExpired.selector);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(address(drop).balance, amount);
        assertEq(bob.balance, 0);
    }

    function testFuzzSweepConservesFullBalanceAfterExpiry(
        uint256 timestamp,
        uint96 amount,
        uint96 priorBalance
    ) public {
        vm.deal(address(drop), amount);
        vm.deal(bob, priorBalance);
        vm.warp(bound(timestamp, EXPIRY, type(uint256).max));
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(address(drop).balance, 0);
        assertEq(bob.balance, uint256(priorBalance) + uint256(amount));
        assertEq(drop.totalSupply(), 0);
    }
}
