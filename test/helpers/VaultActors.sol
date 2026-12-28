// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @dev Sends half of whatever it is paid straight back, from inside the payment.
contract RefundingReceiver {
    receive() external payable {
        (bool ok,) = msg.sender.call{value: msg.value / 2}("");
        require(ok, "refund failed");
    }
}

/// @dev Does enough storage work on receipt that a short gas limit runs out inside it.
contract HungryReceiver {
    uint256 public payments;
    mapping(uint256 slot => uint256 value) public notes;

    receive() external payable {
        for (uint256 i; i < 20; ++i) {
            notes[payments * 20 + i] = msg.value + 1;
        }
        ++payments;
    }
}
