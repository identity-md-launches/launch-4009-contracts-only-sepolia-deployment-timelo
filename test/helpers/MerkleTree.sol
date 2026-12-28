// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @notice Builds sorted-pair Keccak-256 trees of any size for the tests, written without the
///         library under test. A node without a partner moves up a level unchanged.
library MerkleTree {
    function root(bytes32[] memory leaves) internal pure returns (bytes32) {
        while (leaves.length > 1) leaves = _parents(leaves);
        return leaves[0];
    }

    function proofOf(bytes32[] memory leaves, uint256 position)
        internal
        pure
        returns (bytes32[] memory proof)
    {
        bytes32[] memory path = new bytes32[](256);
        uint256 depth;
        while (leaves.length > 1) {
            uint256 sibling = position ^ 1;
            if (sibling < leaves.length) path[depth++] = leaves[sibling];
            leaves = _parents(leaves);
            position /= 2;
        }
        proof = new bytes32[](depth);
        for (uint256 i; i < depth; ++i) {
            proof[i] = path[i];
        }
    }

    function _parents(bytes32[] memory nodes) private pure returns (bytes32[] memory parents) {
        parents = new bytes32[]((nodes.length + 1) / 2);
        for (uint256 i; i < parents.length; ++i) {
            bytes32 left = nodes[2 * i];
            if (2 * i + 1 == nodes.length) {
                parents[i] = left;
                continue;
            }
            bytes32 right = nodes[2 * i + 1];
            parents[i] = uint256(left) < uint256(right)
                ? keccak256(bytes.concat(left, right))
                : keccak256(bytes.concat(right, left));
        }
    }
}
