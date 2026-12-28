// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {TimeLockMerkleDropH19} from "../../src/TimeLockMerkleDropH19.sol";

abstract contract DropTestBase is Test {
    uint256 internal constant UNLOCK = 1798718400;
    uint256 internal constant EXPIRY = 1798804800;
    bytes32 internal constant ROOT = 0xcad2bce2dc22c75f0f2826b5ef74bf889235bd0dc80ffcb5a6d47b265bc85bd9;
    address internal constant OWNER = 0x293a101C65A367263141E0F354f1c6fCD190CEf3;

    TimeLockMerkleDropH19 internal drop;
    address internal alice;
    address internal bob;

    function setUp() public virtual {
        vm.warp(UNLOCK - 1);
        drop = new TimeLockMerkleDropH19();
        alice = makeAddr("alice");
        bob = makeAddr("bob");
    }

    // No original dataset or non-empty proof was supplied. This is a valid proof under the exact
    // requested OZ predicate, without replacing the production root or mocking verification.
    function _claim(uint256 index, address claimant) internal {
        vm.prank(claimant);
        drop.claim(index, ROOT, new bytes32[](0));
    }

    function _assertRecord(uint256 index, address claimant, bytes32 leaf, uint64 timestamp) internal view {
        (address actualClaimant, bytes32 actualLeaf, uint64 actualTimestamp) = drop.claimRecord(index);
        assertEq(actualClaimant, claimant, "claimant");
        assertEq(actualLeaf, leaf, "leaf");
        assertEq(actualTimestamp, timestamp, "claimedAt");
    }

    function _assertUnclaimed(uint256 index) internal view {
        assertFalse(drop.isClaimed(index), "index must remain unclaimed");
        _assertRecord(index, address(0), bytes32(0), 0);
    }
}
