// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TimeLockMerkleDropH19} from "../src/TimeLockMerkleDropH19.sol";
import {DropTestBase} from "./helpers/DropTestBase.sol";
import {MerkleTree} from "./helpers/MerkleTree.sol";

/// @notice What a real member sends: a leaf with a path of one or more siblings, at both ends of the
///         window, and the ways such a path can be wrong. `drop` is the built bytecode with only the
///         root word replaced (see DropTestBase).
contract MemberProofsTest is DropTestBase {
    function testIndependentTreeBuilderAgreesWithTheFixture() public view {
        bytes32[] memory leaves = new bytes32[](3);
        (leaves[0], leaves[1], leaves[2]) = (LEAF_A, LEAF_B, LEAF_C);
        assertEq(MerkleTree.root(leaves), TEST_ROOT);
        assertEq(MerkleTree.proofOf(leaves, 0), _proofA());
        assertEq(MerkleTree.proofOf(leaves, 1), _proofB());
        assertEq(MerkleTree.proofOf(leaves, 2), _proofC());
    }

    function testDepthOneProofAtUnlock() public {
        _claimAndCheck(LEAF_C, _proofC(), 1, UNLOCK);
    }

    function testDepthOneProofAtLastSecond() public {
        _claimAndCheck(LEAF_C, _proofC(), 1, EXPIRY - 1);
    }

    function testDepthTwoProofAtUnlock() public {
        _claimAndCheck(LEAF_B, _proofB(), 2, UNLOCK);
    }

    function testDepthTwoProofAtLastSecond() public {
        _claimAndCheck(LEAF_B, _proofB(), 2, EXPIRY - 1);
    }

    function testGenuineProofsAreRefusedOneSecondOutsideTheWindow() public {
        vm.warp(UNLOCK - 1);
        vm.expectRevert(TimeLockMerkleDropH19.NotYetUnlocked.selector);
        drop.claim(1, LEAF_C, _proofC());
        vm.warp(EXPIRY);
        vm.expectRevert(TimeLockMerkleDropH19.DropExpired.selector);
        drop.claim(1, LEAF_C, _proofC());
        _assertUnclaimed(1);
    }

    function testTruncatedProofIsRefused() public {
        bytes32[] memory first = new bytes32[](1);
        first[0] = LEAF_B;
        _assertRefused(LEAF_A, first);
        bytes32[] memory last = new bytes32[](1);
        last[0] = LEAF_C;
        _assertRefused(LEAF_A, last);
        _assertRefused(LEAF_A, new bytes32[](0));
        _assertRefused(LEAF_C, new bytes32[](0));
    }

    function testWrongSiblingIsRefusedAtEachDepth() public {
        bytes32[] memory proof = _proofC();
        proof[0] = LEAF_A;
        _assertRefused(LEAF_C, proof);
        proof = _proofA();
        proof[0] = LEAF_C;
        _assertRefused(LEAF_A, proof);
        proof = _proofA();
        proof[1] = LEAF_B;
        _assertRefused(LEAF_A, proof);
    }

    function testAnotherMembersProofIsRefused() public {
        _assertRefused(LEAF_A, _proofB());
        _assertRefused(LEAF_A, _proofC());
        _assertRefused(LEAF_C, _proofA());
    }

    function testExtendedProofIsRefused() public {
        bytes32[] memory proof = new bytes32[](2);
        proof[0] = NODE_AB;
        _assertRefused(LEAF_C, proof); // zero sibling appended
        proof[1] = TEST_ROOT;
        _assertRefused(LEAF_C, proof);
    }

    /// @notice Every size of tree up to 40 members: a genuine path claims, and one changed bit, one
    ///         missing sibling or one extra sibling does not.
    /// forge-config: default.fuzz.runs = 1000
    function testFuzzAnyTreeAcceptsItsMembersAndNothingAltered(
        uint256 seed,
        uint256 size,
        uint256 member,
        uint256 timestamp,
        uint8 bit
    ) public {
        size = bound(size, 2, 40);
        member = bound(member, 0, size - 1);
        timestamp = bound(timestamp, UNLOCK, EXPIRY - 1);
        bytes32[] memory leaves = new bytes32[](size);
        for (uint256 i; i < size; ++i) {
            leaves[i] = keccak256(abi.encode(seed, i));
        }
        _etchRoot(drop, TEST_ROOT, MerkleTree.root(leaves));
        bytes32 leaf = leaves[member];
        bytes32[] memory proof = MerkleTree.proofOf(leaves, member);
        bytes32 flip = bytes32(uint256(1) << bit);
        vm.warp(timestamp);

        _expectInvalid(leaf ^ flip, proof);
        uint256 at = seed % proof.length;
        proof[at] ^= flip;
        _expectInvalid(leaf, proof);
        proof[at] ^= flip;

        bytes32[] memory shorter = new bytes32[](proof.length - 1);
        bytes32[] memory longer = new bytes32[](proof.length + 1);
        for (uint256 i; i < proof.length; ++i) {
            if (i < shorter.length) shorter[i] = proof[i];
            longer[i] = proof[i];
        }
        longer[proof.length] = flip;
        _expectInvalid(leaf, shorter);
        _expectInvalid(leaf, longer);
        _assertUnclaimed(member);

        vm.prank(alice);
        drop.claim(member, leaf, proof);
        _assertRecord(member, alice, leaf, uint64(timestamp));
    }

    /// @notice The contract as built, with its real root, takes no made-up path of any length.
    function testFuzzProductionRootRefusesMadeUpPaths(uint256 index, bytes32 leaf, bytes32[] memory proof)
        public
    {
        if (proof.length > 40) {
            assembly ("memory-safe") {
                mstore(proof, 40)
            }
        }
        vm.warp(UNLOCK);
        vm.expectRevert(TimeLockMerkleDropH19.InvalidProof.selector);
        production.claim(index, leaf, proof);
        assertFalse(production.isClaimed(index));
    }

    /// @notice Claiming an index leaves every index that differs from it in one bit unclaimed.
    function testFuzzClaimNeverMarksAnIndexOneBitAway(uint256 index) public {
        vm.warp(UNLOCK);
        _claim(index, alice);
        for (uint256 bit; bit < 256; ++bit) {
            assertFalse(drop.isClaimed(index ^ (uint256(1) << bit)), "another index was marked");
        }
        assertTrue(drop.isClaimed(index));
    }

    function _claimAndCheck(bytes32 leaf, bytes32[] memory proof, uint256 depth, uint256 timestamp) private {
        assertEq(proof.length, depth, "depth");
        vm.warp(timestamp);
        assertTrue(drop.verifyLeaf(leaf, proof));
        vm.expectEmit(true, true, true, true, address(drop));
        emit TimeLockMerkleDropH19.DropClaimed(19, 300, bob, leaf, uint64(timestamp));
        vm.prank(bob);
        drop.claim(300, leaf, proof);
        assertTrue(drop.isClaimed(300));
        _assertRecord(300, bob, leaf, uint64(timestamp));

        vm.prank(alice);
        vm.expectRevert(TimeLockMerkleDropH19.AlreadyClaimed.selector);
        drop.claim(300, leaf, proof);
        _assertRecord(300, bob, leaf, uint64(timestamp));
    }

    function _assertRefused(bytes32 leaf, bytes32[] memory proof) private {
        uint256[2] memory times = [UNLOCK, EXPIRY - 1];
        for (uint256 i; i < 2; ++i) {
            vm.warp(times[i]);
            _expectInvalid(leaf, proof);
        }
        _assertUnclaimed(0);
    }

    function _expectInvalid(bytes32 leaf, bytes32[] memory proof) private {
        assertFalse(drop.verifyLeaf(leaf, proof), "verifyLeaf");
        vm.expectRevert(TimeLockMerkleDropH19.InvalidProof.selector);
        drop.claim(0, leaf, proof);
    }
}
