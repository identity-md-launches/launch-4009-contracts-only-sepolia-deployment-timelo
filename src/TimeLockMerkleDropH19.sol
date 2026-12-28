// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MerkleProof} from "@openzeppelin/contracts/utils/cryptography/MerkleProof.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @title TimeLockMerkleDropH19
/// @notice Hour 19 of the cee.wtf Secret Santa: a timed, non-token Merkle claim registry.
/// @dev Leaves are opaque: neither index nor msg.sender is bound to the leaf by this contract.
///      `verifyLeaf` is the plain OpenZeppelin predicate, which accepts MERKLE_ROOT with an empty
///      proof; `claim` additionally refuses an empty proof so that pair records nothing.
contract TimeLockMerkleDropH19 is ReentrancyGuard {
    uint8 public constant DROP_HOUR = 19;
    uint256 public constant UNLOCK_AT = 1798718400;
    uint256 public constant EXPIRES_AT = 1798804800;
    bytes32 public constant MERKLE_ROOT = 0xcad2bce2dc22c75f0f2826b5ef74bf889235bd0dc80ffcb5a6d47b265bc85bd9;

    // The launch's supplied owner; independent of the factory, deployer and transaction origin.
    address private constant _OWNER = 0x293a101C65A367263141E0F354f1c6fCD190CEf3;

    struct ClaimRecord {
        address claimant;
        uint64 claimedAt;
        bytes32 leaf;
    }

    // Each word holds 256 index flags; the address and timestamp share a record storage slot.
    mapping(uint256 word => uint256 flags) private _claimedBitmap;
    mapping(uint256 index => ClaimRecord record) private _claimRecords;

    error NotYetUnlocked();
    error DropExpired();
    error AlreadyClaimed();
    error InvalidProof();
    error NotOwner();
    error NotYetExpired();
    error InvalidRecipient();
    error SweepFailed();

    event DropClaimed(
        uint8 indexed dropHour,
        uint256 indexed index,
        address indexed claimant,
        bytes32 leaf,
        uint64 claimedAt
    );
    event NativeReceived(address indexed sender, uint256 amount);
    event SweptAfterExpiry(address indexed to, uint256 amount);

    /// @dev Zero arguments, zero deployment value, no external calls or timestamp preconditions.
    constructor() {}

    /// @notice Accepts optional native ETH; deposits confer no claim or withdrawal entitlement.
    receive() external payable {
        emit NativeReceived(msg.sender, msg.value);
    }

    /// @notice Metadata only. This contract does not implement a token standard.
    function symbol() external pure returns (string memory) {
        return "TLMD19";
    }

    function totalSupply() external pure returns (uint256) {
        return 0;
    }

    /// @notice Fixed authority for the post-expiry native ETH sweep only.
    function owner() public pure returns (address) {
        return _OWNER;
    }

    function isWindowOpen() external view returns (bool) {
        return block.timestamp >= UNLOCK_AT && block.timestamp < EXPIRES_AT;
    }

    function isClaimed(uint256 index) public view returns (bool) {
        return (_claimedBitmap[index >> 8] & (uint256(1) << (index & 255))) != 0;
    }

    /// @notice Returns (address(0), bytes32(0), 0) for an unclaimed index.
    function claimRecord(uint256 index)
        external
        view
        returns (address claimant, bytes32 leaf, uint64 claimedAt)
    {
        ClaimRecord storage record = _claimRecords[index];
        return (record.claimant, record.leaf, record.claimedAt);
    }

    /// @notice Proof validity is independent of time and claim status.
    function verifyLeaf(bytes32 leaf, bytes32[] calldata proof) external pure returns (bool) {
        return MerkleProof.verify(proof, MERKLE_ROOT, leaf);
    }

    /// @notice Records the first successful claim for an index during [UNLOCK_AT, EXPIRES_AT).
    /// @dev Checks intentionally preserve the specified time / duplicate / proof error precedence.
    ///      An empty proof is rejected: with no siblings OpenZeppelin reduces to `leaf == MERKLE_ROOT`,
    ///      and the root is public, so that pair proves no membership. Any tree with two or more
    ///      leaves gives every leaf a non-empty proof, so no genuine member is affected.
    ///      No external calls, payments, token transfers, or fees occur here.
    function claim(uint256 index, bytes32 leaf, bytes32[] calldata proof) external {
        if (block.timestamp < UNLOCK_AT) revert NotYetUnlocked();
        if (block.timestamp >= EXPIRES_AT) revert DropExpired();
        if (isClaimed(index)) revert AlreadyClaimed();
        if (proof.length == 0 || !MerkleProof.verify(proof, MERKLE_ROOT, leaf)) revert InvalidProof();

        _claimedBitmap[index >> 8] |= uint256(1) << (index & 255);
        // Successful claims are strictly below EXPIRES_AT, which fits in uint64.
        uint64 claimedAt = uint64(block.timestamp);
        _claimRecords[index] = ClaimRecord({claimant: msg.sender, claimedAt: claimedAt, leaf: leaf});

        emit DropClaimed(DROP_HOUR, index, msg.sender, leaf, claimedAt);
    }

    /// @notice Sends the complete optional native ETH balance to the owner's chosen recipient.
    /// @dev Available from EXPIRES_AT onward, including for deposits received after earlier sweeps.
    ///      Reverts atomically on failed delivery. An empty balance is a successful zero-value sweep.
    function sweepAfterExpiry(address payable to) external nonReentrant {
        if (msg.sender != _OWNER) revert NotOwner();
        if (block.timestamp < EXPIRES_AT) revert NotYetExpired();
        if (to == address(0) || to == address(this)) revert InvalidRecipient();

        uint256 amount = address(this).balance;
        (bool success,) = to.call{value: amount}("");
        if (!success) revert SweepFailed();

        emit SweptAfterExpiry(to, amount);
    }
}
