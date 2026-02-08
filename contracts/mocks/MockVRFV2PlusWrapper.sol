// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title MockVRFV2PlusWrapper
 * @notice 测试用：模拟 VRF v2.5 Wrapper，支持立即回调 rawFulfillRandomWords
 */
contract MockVRFV2PlusWrapper {
    uint256 private s_requestId;
    mapping(uint256 => address) private s_consumerByRequestId;

    function link() external pure returns (address) {
        return address(1);
    }

    function calculateRequestPriceNative(uint32 /* callbackGasLimit */, uint32 /* numWords */)
        external
        pure
        returns (uint256)
    {
        return 0;
    }

    function requestRandomWordsInNative(
        uint32 /* _callbackGasLimit */,
        uint16 /* _requestConfirmations */,
        uint32 /* _numWords */,
        bytes calldata /* extraArgs */
    ) external payable returns (uint256) {
        s_requestId++;
        s_consumerByRequestId[s_requestId] = msg.sender;
        return s_requestId;
    }

    function lastRequestId() external view returns (uint256) {
        return s_requestId;
    }

    /// @notice 测试用：模拟 VRF 回调，由测试合约调用
    function fulfill(uint256 requestId, uint256[] calldata randomWords) external {
        address consumer = s_consumerByRequestId[requestId];
        require(consumer != address(0), "no request");
        (bool ok,) = consumer.call(
            abi.encodeWithSignature("rawFulfillRandomWords(uint256,uint256[])", requestId, randomWords)
        );
        require(ok, "fulfill failed");
    }
}
