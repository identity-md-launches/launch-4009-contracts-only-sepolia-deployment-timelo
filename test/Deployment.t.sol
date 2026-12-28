// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TimeLockMerkleDropH19} from "../src/TimeLockMerkleDropH19.sol";
import {DropTestBase} from "./helpers/DropTestBase.sol";
import {DropFactory} from "./helpers/Receivers.sol";

contract DeploymentTest is DropTestBase {
    function testZeroArgumentConstructorAtAllTimeBoundaries() public {
        uint256[6] memory timestamps = [uint256(0), UNLOCK - 1, UNLOCK, EXPIRY - 1, EXPIRY, type(uint256).max];
        for (uint256 i; i < timestamps.length; ++i) {
            vm.warp(timestamps[i]);
            TimeLockMerkleDropH19 deployed = new TimeLockMerkleDropH19();
            assertEq(deployed.owner(), OWNER);
            assertEq(deployed.MERKLE_ROOT(), ROOT);
            assertEq(address(deployed).balance, 0);
            assertFalse(deployed.isClaimed(19));
        }
    }

    function testFactoryCreate2DeploymentHasFixedOwnerAndDeterministicAddress() public {
        DropFactory factory = new DropFactory();
        bytes32 salt = keccak256("Hour 19 local deployment test");
        bytes32 initCodeHash = keccak256(type(TimeLockMerkleDropH19).creationCode);
        address predicted =
            address(uint160(uint256(keccak256(abi.encodePacked(hex"ff", factory, salt, initCodeHash)))));
        vm.warp(EXPIRY + 1);
        vm.prank(alice, bob);
        TimeLockMerkleDropH19 deployed = factory.deploy(salt);
        assertEq(address(deployed), predicted);
        assertEq(deployed.owner(), OWNER);
        assertNotEq(deployed.owner(), address(factory));
        assertNotEq(deployed.owner(), alice);
        assertNotEq(deployed.owner(), bob);
        vm.deal(address(deployed), 1 ether);
        vm.prank(address(factory));
        vm.expectRevert(TimeLockMerkleDropH19.NotOwner.selector);
        deployed.sweepAfterExpiry(payable(bob));
        vm.prank(OWNER);
        deployed.sweepAfterExpiry(payable(bob));
        assertEq(bob.balance, 1 ether);
    }

    function testDeploymentCodeFitsLaunchLimits() public view {
        assertGt(address(production).code.length, 0);
        assertLe(address(production).code.length, 24_576);
        assertLe(type(TimeLockMerkleDropH19).creationCode.length, 49_152);
    }

    function testFuzzConstructorIsIndependentOfTimestampAndCaller(uint256 timestamp, address deployer)
        public
    {
        vm.warp(timestamp);
        vm.prank(deployer);
        TimeLockMerkleDropH19 deployed = new TimeLockMerkleDropH19();
        assertEq(deployed.owner(), OWNER);
        assertEq(deployed.UNLOCK_AT(), UNLOCK);
        assertEq(deployed.EXPIRES_AT(), EXPIRY);
        assertEq(deployed.MERKLE_ROOT(), ROOT);
    }
}
