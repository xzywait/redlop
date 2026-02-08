// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Script.sol";
import "../contracts/RedEnvelopeVRF.sol";

/**
 * 部署到以太坊主网
 * 使用: forge script script/DeployEthereum.s.sol --rpc-url $ETH_RPC_URL --broadcast --verify -vvvv
 * .env 需设置: PRIVATE_KEY、ETH_RPC_URL、VRF_WRAPPER（主网 VRF v2.5 Wrapper 地址，见 Chainlink 文档）
 */
contract DeployEthereum is Script {
    function run() external {
        address wrapper = vm.envAddress("VRF_WRAPPER");
        uint256 minTopBps = vm.envOr("MIN_TOP_BPS", uint256(1000));
        uint32 callbackGasLimit = uint32(vm.envOr("CALLBACK_GAS_LIMIT", uint256(400_000)));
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
        console.log("Network: Ethereum Mainnet");
    }
}
