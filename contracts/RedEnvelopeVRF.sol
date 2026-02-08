// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ConfirmedOwner} from "@chainlink/contracts/shared/access/ConfirmedOwner.sol";
import {VRFV2PlusWrapperConsumerBase} from "@chainlink/contracts/vrf/dev/VRFV2PlusWrapperConsumerBase.sol";
import {VRFV2PlusClient} from "@chainlink/contracts/vrf/dev/libraries/VRFV2PlusClient.sol";

/**
 * @title RedEnvelopeVRF
 * @notice 基于 Chainlink VRF v2.5 Wrapper Direct Funding（原生币支付）的区块链红包分发合约
 * @dev 任意地址可充值 ETH 作为奖池；管理员录入参与者并发起抽奖；分配采用随机权重 + 头奖保底
 */
contract RedEnvelopeVRF is VRFV2PlusWrapperConsumerBase, ConfirmedOwner {
    // --------------------------------- 常量 ---------------------------------
    uint256 public constant BPS_BASE = 10_000; // 100% = 10000 bps

    // --------------------------------- 状态 ---------------------------------
    /// @notice user_id -> wallet_address（仅 EOA）
    mapping(uint256 => address) public participants;
    /// @notice 参与抽奖的 user_id 有序列表
    uint256[] public participantIndex;
    /// @notice 当前是否处于“抽奖进行中”（参与者列表已封存）
    bool public drawInProgress;

    /// @notice 头奖保底占比（bps），例如 1000 = 10%
    uint256 public minTopBps;
    /// @notice VRF 回调 gas 上限
    uint32 public callbackGasLimit;
    /// @notice VRF 请求确认块数
    uint16 public requestConfirmations;

    /// @notice 当前轮次抽奖数据（requestDraw 时封存）
    struct PendingDraw {
        uint256[] snapshotUserIds;
        bool exists;
    }
    mapping(uint256 requestId => PendingDraw) public pendingDraws;

    // --------------------------------- 事件 ---------------------------------
    event Deposited(address indexed from, uint256 amount);
    event ParticipantSet(uint256 indexed userId, address wallet);
    event ParticipantsCleared();
    event DrawRequested(uint256 indexed requestId, uint256 participantCount);
    event Allocation(
        uint256 indexed requestId,
        uint256 indexed userId,
        address indexed wallet,
        uint256 amount,
        bool success
    );
    event DrawFulfilled(uint256 indexed requestId);
    event MinTopBpsSet(uint256 oldBps, uint256 newBps);
    event VRFConfigSet(uint32 callbackGasLimit, uint16 requestConfirmations);
    event WithdrawLeftover(address indexed to, uint256 amount);

    error OnlyEOA();
    error DrawInProgress();
    error DrawNotInProgress();
    error NoParticipants();
    error ParticipantListNotEmpty();
    error InvalidMinTopBps();
    error InvalidConfig();

    /**
     * @param _wrapperAddress VRF v2.5 Wrapper 合约地址
     * @param _minTopBps 头奖保底 bps（如 1000 = 10%）
     * @param _callbackGasLimit VRF 回调 gas 上限
     * @param _requestConfirmations VRF 请求确认块数
     */
    constructor(
        address _wrapperAddress,
        uint256 _minTopBps,
        uint32 _callbackGasLimit,
        uint16 _requestConfirmations
    ) VRFV2PlusWrapperConsumerBase(_wrapperAddress) ConfirmedOwner(msg.sender) {
        if (_minTopBps > BPS_BASE) revert InvalidMinTopBps();
        minTopBps = _minTopBps;
        callbackGasLimit = _callbackGasLimit;
        requestConfirmations = _requestConfirmations;
    }

    // --------------------------------- 充值 ---------------------------------
    receive() external payable {
        emit Deposited(msg.sender, msg.value);
    }

    /// @notice 任意地址可向合约充值 ETH 作为奖池
    function deposit() external payable {
        emit Deposited(msg.sender, msg.value);
    }

    // --------------------------------- 参与者（管理员）---------------------------------
    /// @notice 仅允许 EOA；合约地址会被拒绝
    function _requireEOA(address wallet) internal view {
        if (wallet == address(0) || wallet.code.length > 0) revert OnlyEOA();
    }

    /// @notice 批量设置参与者 user_id -> wallet_address；仅管理员；非 EOA 会 revert
    function setParticipants(uint256[] calldata userIds, address[] calldata wallets) external onlyOwner {
        if (drawInProgress) revert DrawInProgress();
        if (userIds.length != wallets.length) revert InvalidConfig();
        for (uint256 i = 0; i < userIds.length; i++) {
            _requireEOA(wallets[i]);
            if (participants[userIds[i]] == address(0)) {
                participantIndex.push(userIds[i]);
            }
            participants[userIds[i]] = wallets[i];
            emit ParticipantSet(userIds[i], wallets[i]);
        }
    }

    /// @notice 移除单个参与者（仅当未在抽奖中时允许）
    function removeParticipant(uint256 userId) external onlyOwner {
        if (drawInProgress) revert DrawInProgress();
        address w = participants[userId];
        if (w == address(0)) return;
        delete participants[userId];
        for (uint256 i = 0; i < participantIndex.length; i++) {
            if (participantIndex[i] == userId) {
                participantIndex[i] = participantIndex[participantIndex.length - 1];
                participantIndex.pop();
                break;
            }
        }
        emit ParticipantSet(userId, address(0));
    }

    /// @notice 清空参与者列表（仅在未抽奖时允许）
    function clearParticipants() external onlyOwner {
        if (drawInProgress) revert DrawInProgress();
        for (uint256 i = 0; i < participantIndex.length; i++) {
            delete participants[participantIndex[i]];
        }
        delete participantIndex;
        emit ParticipantsCleared();
    }

    // --------------------------------- 抽奖 ---------------------------------
    /// @notice 发起一轮抽奖；发起后参与者列表封存，使用原生币支付 VRF
    function requestDraw() external onlyOwner returns (uint256 requestId) {
        if (drawInProgress) revert DrawInProgress();
        if (participantIndex.length == 0) revert NoParticipants();

        drawInProgress = true;
        uint256 n = participantIndex.length;
        uint256[] memory snapshot = new uint256[](n);
        for (uint256 i = 0; i < n; i++) {
            snapshot[i] = participantIndex[i];
        }

        bytes memory extraArgs = VRFV2PlusClient._argsToBytes(
            VRFV2PlusClient.ExtraArgsV1({nativePayment: true})
        );
        uint256 reqPrice;
        (requestId, reqPrice) = requestRandomnessPayInNative(
            callbackGasLimit,
            requestConfirmations,
            uint32(n),
            extraArgs
        );

        pendingDraws[requestId] = PendingDraw({snapshotUserIds: snapshot, exists: true});
        emit DrawRequested(requestId, n);
        return requestId;
    }

    /// @notice VRF 回调：按“随机权重（哈希高位平方）+ 头奖保底”分配，每人触发 Allocation(amount, success)
    function fulfillRandomWords(uint256 requestId, uint256[] memory randomWords) internal override {
        PendingDraw storage draw = pendingDraws[requestId];
        if (!draw.exists) return;

        uint256[] memory userIds = draw.snapshotUserIds;
        uint256 n = userIds.length;
        if (n == 0 || randomWords.length != n) {
            drawInProgress = false;
            delete pendingDraws[requestId];
            return;
        }

        uint256 pool = address(this).balance;
        if (pool == 0) {
            drawInProgress = false;
            delete pendingDraws[requestId];
            emit DrawFulfilled(requestId);
            return;
        }

        // 权重：取随机数高 128 位并平方放大
        uint256[] memory weights = new uint256[](n);
        uint256 sumWeights = 0;
        for (uint256 i = 0; i < n; i++) {
            uint256 high = randomWords[i] >> 128;
            weights[i] = high * high;
            sumWeights += weights[i];
        }
        if (sumWeights == 0) sumWeights = 1;

        // 头奖：权重最大的索引
        uint256 topIndex = 0;
        for (uint256 i = 1; i < n; i++) {
            if (weights[i] > weights[topIndex]) topIndex = i;
        }

        // 分配 bps：头奖至少 minTopBps，其余按权重分 (BPS_BASE - minTopBps)
        uint256 restBps = BPS_BASE - minTopBps;
        uint256 totalAllocated = 0;
        uint256[] memory amounts = new uint256[](n);
        for (uint256 i = 0; i < n; i++) {
            uint256 bps = (weights[i] * restBps) / sumWeights;
            if (i == topIndex) bps += minTopBps;
            amounts[i] = (pool * bps) / BPS_BASE;
            totalAllocated += amounts[i];
        }
        // 舍入余量给头奖
        if (totalAllocated < pool && topIndex < n) {
            amounts[topIndex] += (pool - totalAllocated);
        }

        for (uint256 i = 0; i < n; i++) {
            address wallet = participants[userIds[i]];
            uint256 amount = amounts[i];
            if (wallet == address(0) || amount == 0) {
                emit Allocation(requestId, userIds[i], wallet, amount, false);
                continue;
            }
            (bool success,) = payable(wallet).call{value: amount}("");
            emit Allocation(requestId, userIds[i], wallet, amount, success);
        }

        delete pendingDraws[requestId];
        drawInProgress = false;
        emit DrawFulfilled(requestId);
    }

    // --------------------------------- 配置与资金 ---------------------------------
    function setMinTopBps(uint256 _minTopBps) external onlyOwner {
        if (_minTopBps > BPS_BASE) revert InvalidMinTopBps();
        uint256 old = minTopBps;
        minTopBps = _minTopBps;
        emit MinTopBpsSet(old, _minTopBps);
    }

    function setVRFConfig(uint32 _callbackGasLimit, uint16 _requestConfirmations) external onlyOwner {
        callbackGasLimit = _callbackGasLimit;
        requestConfirmations = _requestConfirmations;
        emit VRFConfigSet(_callbackGasLimit, _requestConfirmations);
    }

    /// @notice 管理员提取合约中剩余 ETH（如转账失败留下的部分）
    function withdrawLeftover(uint256 amount) external onlyOwner {
        (bool ok,) = payable(owner()).call{value: amount}("");
        if (!ok) revert();
        emit WithdrawLeftover(owner(), amount);
    }

    /// @notice 获取当前参与者数量
    function getParticipantCount() external view returns (uint256) {
        return participantIndex.length;
    }

    /// @notice 获取某次抽奖的快照（用于前端/链下校验）
    function getPendingDrawSnapshot(uint256 requestId) external view returns (uint256[] memory) {
        return pendingDraws[requestId].snapshotUserIds;
    }
}
