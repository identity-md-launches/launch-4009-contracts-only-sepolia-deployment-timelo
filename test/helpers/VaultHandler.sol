// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {TimeLockMerkleDropH19} from "../../src/TimeLockMerkleDropH19.sol";
import {AcceptingReceiver, RejectingReceiver, ReenteringReceiver} from "./Receivers.sol";
import {RefundingReceiver} from "./VaultActors.sol";

/// @notice Drives the vault for the invariant campaign and keeps a model of what it should hold.
/// @dev Forge ignores a revert inside a handler unless told otherwise, so an unexpected outcome is
///      recorded in `violation` instead of asserted here, and an invariant requires it to be empty.
contract VaultHandler is Test {
    struct Claim {
        address claimant;
        bytes32 leaf;
        uint64 claimedAt;
    }

    uint256 private constant UNLOCK = 1798718400;
    uint256 private constant EXPIRY = 1798804800;
    address private constant OWNER = 0x293a101C65A367263141E0F354f1c6fCD190CEf3;

    TimeLockMerkleDropH19 public immutable drop;
    bytes32 private immutable _root;
    bytes32[] private _leaves;
    bytes32[][] private _proofs;

    address[3] public actors;
    address payable[7] public recipients;

    // The model.
    uint256 public clock = UNLOCK - 1 hours;
    uint256 public moneyIn;
    uint256 public moneyOut;
    uint256 public refunded;
    mapping(uint256 index => Claim) private _claims;
    mapping(uint256 index => bool) private _tracked;
    uint256[] private _indices;
    string public violation;

    // What the campaign reached.
    uint256 public claimsMade;
    uint256 public claimsRefused;
    uint256 public sweepsMade;
    uint256 public sweepsRefused;

    modifier atClock() {
        vm.warp(clock);
        _;
    }

    constructor(
        TimeLockMerkleDropH19 drop_,
        bytes32 root_,
        bytes32[] memory leaves_,
        bytes32[][] memory proofs_
    ) {
        drop = drop_;
        _root = root_;
        for (uint256 i; i < leaves_.length; ++i) {
            _leaves.push(leaves_[i]);
            _proofs.push(proofs_[i]);
        }
        actors = [makeAddr("actor one"), makeAddr("actor two"), makeAddr("actor three")];
        recipients = [
            payable(makeAddr("sink")),
            payable(address(new AcceptingReceiver())),
            payable(address(new ReenteringReceiver(drop_, false))),
            payable(address(new RefundingReceiver())),
            payable(address(new RejectingReceiver())),
            payable(address(0)),
            payable(address(drop_))
        ];
    }

    // ---------------------------------------------------------------- actions

    /// @dev Time only moves forward; three of eight steps land on a boundary if it is still ahead.
    function advance(uint256 seed) external {
        uint256 kind = seed % 8;
        uint256 boundary = kind == 0 ? UNLOCK : kind == 1 ? EXPIRY - 1 : kind == 2 ? EXPIRY : 0;
        clock = boundary > clock ? boundary : clock + bound(seed >> 3, 0, 2 hours);
    }

    function claimGenuine(uint256 who, uint256 where, uint256 which) external atClock {
        which %= _leaves.length;
        _attemptClaim(actors[who % 3], _index(where), _leaves[which], _proofs[which], true);
    }

    function claimForged(uint256 who, uint256 where, uint256 which, uint256 how, bytes32 noise)
        external
        atClock
    {
        which %= _leaves.length;
        bytes32 leaf = _leaves[which];
        bytes32[] memory proof = _proofs[which];
        uint256 mask = uint256(noise) | 1;
        how %= 5;
        if (how == 0) {
            leaf ^= bytes32(mask);
        } else if (how == 1) {
            proof[uint256(noise) % proof.length] ^= bytes32(mask);
        } else if (how == 2) {
            // Drop the last sibling.
            assembly ("memory-safe") {
                mstore(proof, sub(mload(proof), 1))
            }
        } else if (how == 3) {
            (leaf, proof) = (_root, new bytes32[](0));
        } else {
            bytes32[] memory longer = new bytes32[](proof.length + 1);
            for (uint256 i; i < proof.length; ++i) {
                longer[i] = proof[i];
            }
            longer[proof.length] = noise;
            proof = longer;
        }
        _attemptClaim(actors[who % 3], _index(where), leaf, proof, false);
    }

    function claimWithEther(uint256 who, uint256 where, uint256 amount) external atClock {
        address actor = actors[who % 3];
        amount = bound(amount, 1, 10 ether);
        vm.deal(actor, amount);
        vm.prank(actor);
        (bool ok,) = address(drop).call{value: amount}(
            abi.encodeCall(TimeLockMerkleDropH19.claim, (_index(where), _leaves[0], _proofs[0]))
        );
        _check(!ok, "claim took ether");
    }

    function deposit(uint256 who, uint256 amount) external atClock {
        address actor = actors[who % 3];
        amount = bound(amount, 0, 100 ether);
        vm.deal(actor, amount);
        vm.prank(actor);
        (bool ok,) = address(drop).call{value: amount}("");
        _check(ok, "deposit refused");
        moneyIn += amount;
    }

    /// @dev Ether that arrives without calling the vault, as a block reward does.
    function forceEther(uint256 amount) external atClock {
        amount = bound(amount, 0, 100 ether);
        vm.deal(address(drop), address(drop).balance + amount);
        moneyIn += amount;
    }

    function sweep(uint256 who, uint256 where) external atClock {
        address caller = who % 4 == 0 ? actors[(who >> 2) % 3] : OWNER;
        where %= recipients.length;
        address payable to = recipients[where];

        bytes4 expected;
        if (caller != OWNER) expected = TimeLockMerkleDropH19.NotOwner.selector;
        else if (clock < EXPIRY) expected = TimeLockMerkleDropH19.NotYetExpired.selector;
        else if (where > 4) expected = TimeLockMerkleDropH19.InvalidRecipient.selector;
        else if (where == 4) expected = TimeLockMerkleDropH19.SweepFailed.selector;

        uint256 held = address(drop).balance;
        uint256 before = to.balance;
        vm.prank(caller);
        (bool ok, bytes memory result) =
            address(drop).call(abi.encodeCall(TimeLockMerkleDropH19.sweepAfterExpiry, (to)));
        _checkOutcome(ok, result, expected, "sweep");
        if (!ok) {
            ++sweepsRefused;
            _check(address(drop).balance == held && to.balance == before, "refused sweep moved ether");
            return;
        }
        ++sweepsMade;
        uint256 back = where == 3 ? held / 2 : 0;
        moneyOut += held;
        moneyIn += back;
        refunded += back;
        _check(to.balance == before + held - back, "recipient not paid in full");
    }

    // ------------------------------------------------------------------ views

    function trackedCount() external view returns (uint256) {
        return _indices.length;
    }

    function tracked(uint256 i) external view returns (uint256 index, Claim memory expected) {
        index = _indices[i];
        expected = _claims[index];
    }

    /// @dev Ether held by everyone the vault can pay.
    function paidOut() external view returns (uint256 total) {
        for (uint256 i; i < 5; ++i) {
            total += recipients[i].balance;
        }
    }

    // ---------------------------------------------------------------- helpers

    function _attemptClaim(address actor, uint256 index, bytes32 leaf, bytes32[] memory proof, bool genuine)
        private
    {
        bytes4 expected;
        if (clock < UNLOCK) {
            expected = TimeLockMerkleDropH19.NotYetUnlocked.selector;
        } else if (clock >= EXPIRY) {
            expected = TimeLockMerkleDropH19.DropExpired.selector;
        } else if (_claims[index].claimant != address(0)) {
            expected = TimeLockMerkleDropH19.AlreadyClaimed.selector;
        } else if (!genuine) {
            expected = TimeLockMerkleDropH19.InvalidProof.selector;
        }

        vm.prank(actor);
        (bool ok, bytes memory result) =
            address(drop).call(abi.encodeCall(TimeLockMerkleDropH19.claim, (index, leaf, proof)));
        _checkOutcome(ok, result, expected, "claim");
        if (expected == bytes4(0)) {
            _claims[index] = Claim(actor, leaf, uint64(clock));
            ++claimsMade;
        } else {
            ++claimsRefused;
        }
    }

    /// @dev Half the time an index at a bitmap word or half-word edge, so duplicates and neighbours happen.
    function _index(uint256 seed) private returns (uint256 index) {
        uint256[8] memory edges = [uint256(0), 1, 127, 128, 255, 256, 383, type(uint256).max];
        index = seed % 2 == 0 ? edges[(seed >> 1) % 8] : seed >> 1;
        if (!_tracked[index]) {
            _tracked[index] = true;
            _indices.push(index);
        }
    }

    function _checkOutcome(bool ok, bytes memory result, bytes4 expected, string memory what) private {
        if (expected == bytes4(0)) {
            _check(ok, string.concat(what, " refused but should pass"));
        } else {
            _check(!ok, string.concat(what, " passed but should be refused"));
            _check(ok || (result.length == 4 && bytes4(result) == expected), string.concat(what, " error"));
        }
    }

    function _check(bool holds, string memory reason) private {
        if (!holds && bytes(violation).length == 0) violation = reason;
    }
}
