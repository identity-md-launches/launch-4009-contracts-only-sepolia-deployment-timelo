// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TimeLockMerkleDropH19} from "../../src/TimeLockMerkleDropH19.sol";

contract AcceptingReceiver {
    uint256 public received;
    uint256 public calls;

    receive() external payable {
        received += msg.value;
        ++calls;
    }
}

contract RejectingReceiver {
    receive() external payable {
        revert("recipient rejected ETH");
    }
}

contract ReenteringReceiver {
    TimeLockMerkleDropH19 private immutable _drop;
    bool private immutable _bubbleFailure;
    bool public attempted;
    bool public succeeded;
    bytes public revertData;

    constructor(TimeLockMerkleDropH19 drop_, bool bubbleFailure_) {
        _drop = drop_;
        _bubbleFailure = bubbleFailure_;
    }

    receive() external payable {
        attempted = true;
        (bool success, bytes memory result) =
            address(_drop).call(abi.encodeCall(TimeLockMerkleDropH19.sweepAfterExpiry, (payable(this))));
        succeeded = success;
        revertData = result;
        if (_bubbleFailure) require(success, "nested sweep failed");
    }
}

contract DropFactory {
    function deploy(bytes32 salt) external returns (TimeLockMerkleDropH19) {
        return new TimeLockMerkleDropH19{salt: salt}();
    }
}
