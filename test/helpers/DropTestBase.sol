// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {TimeLockMerkleDropH19} from "../../src/TimeLockMerkleDropH19.sol";

/// @notice Shared fixture. `production` is the contract exactly as built. `drop` is the same
///         runtime bytecode with only the 32-byte MERKLE_ROOT literal swapped for the root of a
///         three-leaf test tree, so successful claims can be exercised with genuine non-empty
///         proofs. No logic is mocked and no production constant changes in `src/`.
abstract contract DropTestBase is Test {
    uint256 internal constant UNLOCK = 1798718400;
    uint256 internal constant EXPIRY = 1798804800;
    bytes32 internal constant ROOT = 0xcad2bce2dc22c75f0f2826b5ef74bf889235bd0dc80ffcb5a6d47b265bc85bd9;
    address internal constant OWNER = 0x293a101C65A367263141E0F354f1c6fCD190CEf3;

    // Test dataset: three opaque leaves hashed as OpenZeppelin does (sorted Keccak-256 pairs).
    bytes32 internal constant LEAF_A = keccak256("hour 19 test leaf a");
    bytes32 internal constant LEAF_B = keccak256("hour 19 test leaf b");
    bytes32 internal constant LEAF_C = keccak256("hour 19 test leaf c");
    bytes32 internal NODE_AB;
    bytes32 internal TEST_ROOT;

    TimeLockMerkleDropH19 internal production;
    TimeLockMerkleDropH19 internal drop;
    address internal alice;
    address internal bob;

    function setUp() public virtual {
        vm.warp(UNLOCK - 1);
        NODE_AB = _hashPair(LEAF_A, LEAF_B);
        TEST_ROOT = _hashPair(NODE_AB, LEAF_C);
        production = new TimeLockMerkleDropH19();
        drop = new TimeLockMerkleDropH19();
        _etchRoot(drop, ROOT, TEST_ROOT);
        alice = makeAddr("alice");
        bob = makeAddr("bob");
    }

    function _hashPair(bytes32 a, bytes32 b) internal pure returns (bytes32) {
        return a < b ? keccak256(abi.encode(a, b)) : keccak256(abi.encode(b, a));
    }

    function _proofA() internal pure returns (bytes32[] memory proof) {
        proof = new bytes32[](2);
        proof[0] = LEAF_B;
        proof[1] = LEAF_C;
    }

    function _proofB() internal pure returns (bytes32[] memory proof) {
        proof = new bytes32[](2);
        proof[0] = LEAF_A;
        proof[1] = LEAF_C;
    }

    function _proofC() internal view returns (bytes32[] memory proof) {
        proof = new bytes32[](1);
        proof[0] = NODE_AB;
    }

    /// @dev Replaces every occurrence of `from` in the target's runtime code with `to` and etches
    ///      the result back at the same address. Returns the number of words replaced.
    function _etchRoot(TimeLockMerkleDropH19 target, bytes32 from, bytes32 to)
        internal
        returns (uint256 replaced)
    {
        bytes memory code = address(target).code;
        for (uint256 i; i + 32 <= code.length; ++i) {
            bytes32 word;
            assembly ("memory-safe") {
                word := mload(add(add(code, 32), i))
            }
            if (word == from) {
                assembly ("memory-safe") {
                    mstore(add(add(code, 32), i), to)
                }
                ++replaced;
                i += 31;
            }
        }
        require(replaced > 0, "root literal not found in runtime");
        vm.etch(address(target), code);
        assertEq(target.MERKLE_ROOT(), to, "etched root");
    }

    /// @dev Claims `index` with leaf A and its genuine two-sibling proof against the test tree.
    function _claim(uint256 index, address claimant) internal {
        vm.prank(claimant);
        drop.claim(index, LEAF_A, _proofA());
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
