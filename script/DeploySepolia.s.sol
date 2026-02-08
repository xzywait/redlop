// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Script.sol";
import "../contracts/RedEnvelopeVRF.sol";

/**
 * 部署到 Sepolia 测试网
 * 使用: forge script script/DeploySepolia.s.sol --rpc-url $SEPOLIA_RPC_URL --broadcast --verify -vvvv
 * 需在 .env 中设置 PRIVATE_KEY、SEPOLIA_RPC_URL、VRF_WRAPPER（可选，默认 Sepolia Wrapper）
 */
contract DeploySepolia is Script {
    address constant SEPOLIA_WRAPPER = 0x195f15F2d49d693cE265b4fB0fdDbE15b1850Cc1;

    function run() external {
        address wrapper = vm.envOr("VRF_WRAPPER", SEPOLIA_WRAPPER);
        uint256 minTopBps = vm.envOr("MIN_TOP_BPS", uint256(1000));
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

        console.log("RedEnvelopeVRF deployed at:", address(red));
        console.log("Network: Sepolia");
    }
}
