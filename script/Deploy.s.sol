// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Script.sol";
import "../contracts/RedEnvelopeVRF.sol";

contract DeployRedEnvelope is Script {
    function run() external {
        address wrapper = vm.envOr("VRF_WRAPPER", address(0x195f15F2d49d693cE265b4fB0fdDbE15b1850Cc1));
        uint256 minTopBps = vm.envOr("MIN_TOP_BPS", uint256(1000)); // 10%
        uint32 callbackGasLimit = uint32(vm.envOr("CALLBACK_GAS_LIMIT", uint256(300_000)));
        uint16 requestConfirmations = uint16(vm.envOr("REQUEST_CONFIRMATIONS", uint256(3)));

        vm.startBroadcast();
        RedEnvelopeVRF red = new RedEnvelopeVRF(
            wrapper,
            minTopBps,
            callbackGasLimit,
            requestConfirmations
        );
        vm.stopBroadcast();

        console.log("RedEnvelopeVRF deployed at", address(red));
    }
}
