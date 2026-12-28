// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Vm} from "forge-std/Vm.sol";
import {TimeLockMerkleDropH19} from "../src/TimeLockMerkleDropH19.sol";
import {DropTestBase} from "./helpers/DropTestBase.sol";
import {AcceptingReceiver, ReenteringReceiver} from "./helpers/Receivers.sol";
import {HungryReceiver, RefundingReceiver} from "./helpers/VaultActors.sol";
import {WalletGas} from "./helpers/WalletGas.sol";

/// @notice `sweepAfterExpiry` catches a failed call, so it must do all its work or revert at any gas.
contract VaultGasTest is DropTestBase, WalletGas {
    function setUp() public override {
        super.setUp();
        vm.deal(address(drop), 7 ether);
    }

    function testSweepToAnAccountAtWalletGas() public {
        vm.warp(EXPIRY);
        assertSameAtWalletGas(OWNER, address(drop), _sweepTo(bob));
    }

    function testSweepToAContractAtWalletGas() public {
        address receiver = address(new AcceptingReceiver());
        vm.warp(EXPIRY);
        assertSameAtWalletGas(OWNER, address(drop), _sweepTo(receiver));
    }

    function testSweepToAnExpensiveContractAtWalletGas() public {
        address receiver = address(new HungryReceiver());
        vm.warp(EXPIRY);
        assertSameAtWalletGas(OWNER, address(drop), _sweepTo(receiver));
    }

    function testSweepToARefundingContractAtWalletGas() public {
        address receiver = address(new RefundingReceiver());
        vm.warp(EXPIRY);
        assertSameAtWalletGas(OWNER, address(drop), _sweepTo(receiver));
    }

    function testClaimAndDepositAtWalletGas() public {
        vm.warp(UNLOCK);
        assertSameAtWalletGas(
            alice, address(drop), abi.encodeCall(TimeLockMerkleDropH19.claim, (19, LEAF_A, _proofA()))
        );
        vm.deal(alice, 1 ether);
        assertSameAtWalletGas(alice, address(drop), 1 ether, "");
    }

    /// @notice At any gas limit a sweep either delivers everything or changes nothing.
    /// forge-config: default.fuzz.runs = 1000
    function testFuzzSweepIsAllOrNothingAtAnyGas(uint256 gasLimit) public {
        HungryReceiver receiver = new HungryReceiver();
        vm.warp(EXPIRY);
        gasLimit = bound(gasLimit, 0, 800_000);
        vm.prank(OWNER);
        (bool ok,) = address(drop).call{gas: gasLimit}(_sweepTo(address(receiver)));
        assertEq(address(receiver).balance, ok ? 7 ether : 0);
        assertEq(address(drop).balance, ok ? 0 : 7 ether);
        assertEq(receiver.payments(), ok ? 1 : 0);
    }

    /// @notice At any gas limit a claim is either recorded whole or not at all.
    /// forge-config: default.fuzz.runs = 1000
    function testFuzzClaimIsAllOrNothingAtAnyGas(uint256 gasLimit) public {
        vm.warp(UNLOCK);
        gasLimit = bound(gasLimit, 0, 150_000);
        vm.prank(alice);
        (bool ok,) = address(drop).call{gas: gasLimit}(
            abi.encodeCall(TimeLockMerkleDropH19.claim, (19, LEAF_A, _proofA()))
        );
        if (ok) {
            assertTrue(drop.isClaimed(19));
            _assertRecord(19, alice, LEAF_A, uint64(UNLOCK));
        } else {
            _assertUnclaimed(19);
        }
    }

    /// @notice Even the owner cannot re-enter: the owner address is given code that sweeps again when
    ///         paid, so authorization passes and only the guard is left to refuse it.
    function testOwnerContractCannotReenterSweep() public {
        vm.etch(OWNER, address(new ReenteringReceiver(drop, false)).code);
        vm.warp(EXPIRY);
        vm.recordLogs();
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(OWNER));

        ReenteringReceiver owner = ReenteringReceiver(payable(OWNER));
        assertTrue(owner.attempted());
        assertFalse(owner.succeeded());
        assertEq(
            owner.revertData(), abi.encodeWithSelector(ReentrancyGuard.ReentrancyGuardReentrantCall.selector)
        );
        assertEq(OWNER.balance, 7 ether);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 1, "one sweep");
        assertEq(logs[0].topics[0], TimeLockMerkleDropH19.SweptAfterExpiry.selector);
        assertEq(abi.decode(logs[0].data, (uint256)), 7 ether);
    }

    /// @notice Ether sent back during a sweep stays in the vault and a later sweep collects it.
    function testEtherReturnedDuringASweepIsNotLost() public {
        RefundingReceiver receiver = new RefundingReceiver();
        vm.warp(EXPIRY);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(address(receiver)));
        assertEq(address(drop).balance, 3.5 ether);
        vm.prank(OWNER);
        drop.sweepAfterExpiry(payable(bob));
        assertEq(bob.balance, 3.5 ether);
        assertEq(address(drop).balance, 0);
    }

    function _sweepTo(address to) private pure returns (bytes memory) {
        return abi.encodeCall(TimeLockMerkleDropH19.sweepAfterExpiry, (payable(to)));
    }
}
