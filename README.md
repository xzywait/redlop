# 区块链红包分发（Chainlink VRF v2.5）

基于 **Chainlink VRF v2.5 Wrapper Direct Funding**（原生币支付）的链上红包合约：任意地址可充值 ETH 作为奖池，管理员录入参与者并发起抽奖，分配采用**随机权重 + 头奖保底**，每人都会触发 `Allocation` 事件（含金额与是否转账成功）。

## 功能说明

| 功能 | 说明 |
|------|------|
| **奖池充值** | 任意地址可向合约充值 ETH（`receive` / `deposit()`）。 |
| **参与者** | 管理员批量录入 `user_id -> wallet_address`；仅允许 **EOA**，合约地址会被拒绝。 |
| **抽奖** | 管理员调用 `requestDraw()`；一旦请求发起，参与者列表即封存（`drawInProgress == true`），需完成本轮分配后才允许修改。 |
| **VRF** | 使用 **v2.5 Wrapper Direct Funding**，用**原生币（ETH）**支付。 |
| **分配算法** | 权重取随机数高 128 位并平方放大；头奖至少占 `minTopBps`（如 1000 = 10%），其余按权重分配。 |
| **发放与事件** | 每位参与者都会触发 `Allocation(requestId, userId, wallet, amount, success)`；转账失败的金额留在合约中，可由管理员通过 `withdrawLeftover()` 后续处理。 |

## 项目结构

```
red-envelope-vrf/
├── contracts/
│   ├── RedEnvelopeVRF.sol      # 主合约
│   └── mocks/
│       └── MockVRFV2PlusWrapper.sol  # 测试用 Mock
├── test/
│   └── RedEnvelopeVRF.t.sol    # 测试用例
├── script/
│   ├── Deploy.s.sol            # 通用部署
│   ├── DeploySepolia.s.sol     # Sepolia 部署
│   └── DeployEthereum.s.sol    # 以太坊主网部署
├── foundry.toml
├── remappings.txt
└── README.md
```

## 依赖与编译

### 1. 安装 Foundry

```bash
curl -L https://foundry.paradigm.xyz | bash
foundryup
```

### 2. 安装依赖

```bash
cd red-envelope-vrf
forge install foundry-rs/forge-std --no-commit
forge install smartcontractkit/chainlink --no-commit
```

若 Chainlink 仓库中路径为 `contracts/src/v0.8/`，则 `remappings.txt` 保持：

```
@chainlink/contracts/=lib/chainlink/contracts/src/v0.8/
```

若你克隆的 chainlink 在 `lib/chainlink` 且结构为 `lib/chainlink/contracts/`，则 remapping 为：

```
@chainlink/contracts/=lib/chainlink/contracts/src/v0.8/
```

**方式 B：NPM**

```bash
npm install @chainlink/contracts
```

然后在 `remappings.txt` 中指向 node_modules：

```
@chainlink/contracts/=node_modules/@chainlink/contracts/src/v0.8/
```

（具体路径以你本机 `node_modules/@chainlink/contracts` 内目录为准。）

### 3. 编译

```bash
forge build
```

### 4. 运行测试

```bash
forge test
```

测试用例覆盖：任意地址充值、receive 收 ETH、仅管理员可设置参与者、仅 EOA、抽奖进行中不可改参与者、完整流程（录入 → 充值 → requestDraw → fulfill → 分配）、头奖保底比例、管理员提取剩余、清空参与者、无参与者时 requestDraw 回滚、setMinTopBps。

**验证通过后部署**：在项目目录执行 `forge test` 全部通过后，再按下一节部署到 Sepolia 或以太坊主网。

## 部署参数

部署 `RedEnvelopeVRF` 时需要传入：

- **wrapperAddress**：VRF v2.5 Wrapper 合约地址（按网络选择，见 [Supported networks](https://docs.chain.link/vrf/v2-5/supported-networks)）
- **minTopBps**：头奖保底占比（bps），例如 `1000` = 10%
- **callbackGasLimit**：VRF 回调 gas 上限（建议 ≥ 200000，视参与者数量调整）
- **requestConfirmations**：VRF 请求确认块数（通常 3）

示例（Sepolia）：Wrapper `0x195f15F2d49d693cE265b4fB0fdDbE15b1850Cc1`

## 部署到以太坊

### Sepolia 测试网

1. 复制 `.env.example` 为 `.env`，填写 `PRIVATE_KEY`、`SEPOLIA_RPC_URL`（可选 `VRF_WRAPPER`，默认已为 Sepolia）。
2. 确保合约有足够 ETH 支付 gas 及后续 VRF 费用。
3. 执行：

```bash
forge script script/DeploySepolia.s.sol --rpc-url $SEPOLIA_RPC_URL --broadcast -vvvv
```

如需在区块浏览器验证合约：

```bash
forge script script/DeploySepolia.s.sol --rpc-url $SEPOLIA_RPC_URL --broadcast --verify -vvvv
```

### 以太坊主网

1. 在 `.env` 中设置 `ETH_RPC_URL`、`PRIVATE_KEY`，以及 **VRF_WRAPPER**（主网 VRF v2.5 Wrapper 地址，见 [Chainlink Supported networks](https://docs.chain.link/vrf/v2-5/supported-networks)）。
2. 执行：

```bash
forge script script/DeployEthereum.s.sol --rpc-url $ETH_RPC_URL --broadcast -vvvv
```

验证合约（可选）：

```bash
forge script script/DeployEthereum.s.sol --rpc-url $ETH_RPC_URL --broadcast --verify -vvvv
```

部署完成后脚本会输出合约地址。

## 基本流程

1. **充值**：任何人 `send ETH` 或调用 `deposit(){ value: amount }()`。
2. **录入参与者**：管理员调用 `setParticipants(userIds[], wallets[])`，合约会校验 EOA。
3. **发起抽奖**：管理员调用 `requestDraw()`（合约会使用原生币支付 VRF）；此时 `drawInProgress = true`，参与者列表封存。
4. **VRF 回调**：链下 VRF 完成后会回调 `fulfillRandomWords`，合约按权重 + 头奖保底计算每人金额并转账，每人触发 `Allocation(..., amount, success)`；失败金额留在合约。
5. **结束**：回调结束后 `drawInProgress = false`，可再次修改参与者并发起下一轮。
6. **遗留资金**：管理员可调用 `withdrawLeftover(amount)` 提取未转出的 ETH。

## 事件

- `Deposited(from, amount)`：充值
- `ParticipantSet(userId, wallet)`：设置/覆盖参与者
- `ParticipantsCleared()`：清空参与者列表
- `DrawRequested(requestId, participantCount)`：发起抽奖
- `Allocation(requestId, userId, wallet, amount, success)`：每人分配结果（金额与是否转账成功）
- `DrawFulfilled(requestId)`：本轮分配完成
- `WithdrawLeftover(to, amount)`：管理员提取剩余 ETH

## 安全与注意

- 仅允许 EOA 作为参与者（`wallet.code.length == 0`）。
- 抽奖进行中不可修改参与者列表。
- VRF 使用官方 Wrapper Direct Funding，请勿在未审计环境下用于大额资金。
- 建议在主网使用前在测试网（如 Sepolia）充分测试并确认 Wrapper 地址与 gas 配置。

## 许可证

MIT
