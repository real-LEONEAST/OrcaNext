# 上游协议巡检报告（2026-12-11）

## 巡检基线

- 上游：`stablyai/orca` 发布版 `v1.4.304`，提交 `4bc25c26e6925c18d440acee96522eb1917e4468`（2026-12-10）。
- 对比起点：上次完整审计提交 `8fc0b6ee2fe5ee559959a41541b233b6ff7e32db`（2026-12-04）。
- 本仓库：`7222d71`（2026-12-06）。
- 范围：配对与 E2EE、OrcaNext 已使用的 RPC 参数、客户端能力位。只出清单，不改代码。

**结论：本轮没有发现会让现有功能立刻失效的破坏性变更。** 近期只有两处小改动值得排期（补一个 Needs You 能力位、给终端订阅加一个可选参数）；这两项已在 2026-12-11 完成并通过构建，设备钥注册是独立工程，其余是可选增强和新功能。

## 1. 配对与 E2EE

对比了 17 个协议文件，变化集中在 3 个文件：移动端 2 个，共享层 1 个。

| 文件 | 变化 | 对 OrcaNext 的影响 |
| --- | --- | --- |
| `mobile/src/pairing/mobile-device-key-registration.ts` | 已配对的设备钥会话可以刷新设备名称；新增 `pairing.device-label-refresh.v1` 能力位 | 无。OrcaNext 目前不做设备钥注册，继续用配对 token 鉴权 |
| `mobile/src/pairing/mobile-host-device-key-migration.ts` | 同样围绕设备名称刷新和重连去重 | 无，同上 |

共享协议文件 `pairing-ticket-exchange`、`mobile-relay-pairing-offer`、`mobile-relay-pairing-recovery`、Relay 协议、E2EE v2 契约、帧格式、密钥调度、降级策略**都没有变化**。

唯一变化在 `paired-e2ee-client-handshake.ts`，但全部是可选字段：

- v2 鉴权可以额外携带 `teammateView`，用于“共享 Bot / 团队共享”场景。
- 设备钥鉴权新增同步签名入口 `signProof`，是移动端性能优化。
- 新增可选 `precomputeSharedSecret()`。

不携带这些字段时，鉴权帧与旧版一致，**现有配对和加密链路不需要改**。只有将来做“共享 Bot / 他人工作区”时才需要接 `teammateView`。

## 2. RPC 参数

参数目录（`rpc-params-catalog.generated.ts`）净增 39 个方法：新增 44 个、移除 5 个，另有 3 个只是参数类型调整。移除的 `agentSession.switchProvider` 和 4 个 `pairedServerAsks.*` 旧方法，OrcaNext 都没有使用。

对 OrcaNext 已使用方法的参数定义做了重点核对，**没有发现必填字段变化或字段改名**。只有可选字段增加：

| 方法 | 新增内容 | 是否需要改 |
| --- | --- | --- |
| `session.tabs.list` / `session.tabs.subscribe` | 可选 `person`，用于查看共享 Agent 的他人标签页 | 暂不需要；做团队共享时再接 |
| `agentSession.respondToApproval` | 可选 `feedback`，拒绝时附带文字说明 | 可选增强，UI 支持“拒绝并说明”时再加 |
| `agentSession.respondToQuestion` | 答案可带附件 `attachments`；`other` 改为可选 | 可选增强，做“回答带文件”时再接 |
| `terminal.subscribe` | 可选 `intent: 'user'`，用户主动打开终端时清除桌面的 Restore 占用 | 建议接，见清单 P1-2 |
| `agentSession.send` | 仅注释变化，参数结构未变 | 不需要 |
| `agentSessionAttachment.uploadStart/Append/Commit` | 参数未变，新增可选的流水线上传能力位 | 暂不需要 |
| 工作区、Bot、账号、浏览器、通知 | 只有新增可选字段或新方法 | 不影响现有解析 |

新方法主要集中在：GitLab MR、Discord / Telegram 连接器、项目密钥、Task Folder、Bot 团队共享、共享 Bot 手机授权、`agentSession.readVisualImage`、`rewindCheckpoint`、附件流式上传等。它们属于新功能，不是兼容性修复。

## 3. 客户端能力位

官方移动端当前会一次性声明约 45 项能力；巡检时 OrcaNext 声明 9 项，本轮补到 10 项：

```
agent-session.structured.v1
agent-session.structured.claude.v1
agent-session.structured.registered-agents.v1
agent-session.current-requests.v1
agent-session.turn-item.v1
agent-session.structured.client-launch-mode.v1
bots.item-waiting.v1
agent-session.queued-image-cards.v1
agent-session.commands-on-request.v1
bots.persistent-needs-you.v1
```

**不能照抄官方清单。** 能力位的意思是“我会处理这种数据”，声明了却没实现，主机可能发来客户端画不出来的事件，出现空白或状态卡住。只应声明 OrcaNext 真正实现的项。

本轮补了这一项（已实现）：

- `bots.persistent-needs-you.v1`

原因：主机的 `bots.list` 在客户端未声明该能力时会退回旧版 Needs You 计数（`bots-list-facts.ts` 的 `needsLegacyBotCounts`），计数的时间窗口和准确性较差。OrcaNext 已经能展示 Needs You 数量，补上后数据更完整，风险低。

其余官方能力位对应 OrcaNext 尚未实现的功能，例如压缩帧、分段回复、Agent 启动 v2、结构化会话 hold、模型思考档位发现、后台任务行、技能安装、AI Vault、标签页权威清单等，**先不要声明**。

## 4. 需要改的清单

### P0：兼容性阻断

无。

### P1：建议近期处理

| 编号 | 事项 | 具体改动 | 状态 |
| --- | --- | --- | --- |
| P1-1 | 补 Needs You 能力位 | 在 `HostSession.announceOn` 的能力列表加入 `bots.persistent-needs-you.v1` | 已完成 |
| P1-2 | 终端主动打开时清除桌面 Restore | 用户点开/切换终端时，`terminal.subscribe` 参数增加 `intent: 'user'` | 已完成 |
| P1-3 | 设备钥注册与设备名刷新 | 接 `pairing.registerDeviceKey`，并按 `pairing.device-key.v1` / `pairing.device-label-refresh.v1` 协商 | 部分完成：设备名已上报并真机验证（2026-12-15），鉴权仍用 token，设备钥鉴权待排期 |

### 落地记录（2026-12-11）

- P1-1：`BotRpc.ets` 新增能力常量，`HostSession.ets` 加入声明列表；`tests/integration.test.mjs` 的能力断言同步更新。
- P1-2：`RuntimeRpc.ets` 的文本与二进制两条终端订阅路径都支持 `intent: 'user'`；`TerminalPane.ets` 只在用户打开或切换终端后的第一次订阅发送，重连不重复发送。
- 验证：`devecocli check arkts` 无错误；`devecocli build` 构建成功；协议测试 167 项全部通过；模拟器安装并启动成功（Smoke PASS，空首页正常显示）。
- 待办：两项主机行为仍需在真实 Orca 桌面配对后复验。

### P2：随功能一起做

| 编号 | 事项 | 触发条件 |
| --- | --- | --- |
| P2-1 | 拒绝审批时附带文字 | 做“拒绝并说明”交互时，给 `respondToApproval` 加 `feedback` |
| P2-2 | 回答提问时带附件 | 做“回答附带文件”时，给 `respondToQuestion` 加 `attachments` |
| P2-3 | 附件流水线上传 | 做附件上传提速时，声明 `agent-session.attachment-pipelined-upload.v1` 并改用 `uploadStream` 或连续 append |
| P2-4 | 消息回退时恢复文件 | 做 rewind 时，声明 `agent-session.rewind-files.v1` 并使用 `rewindCheckpoint` |
| P2-5 | 大图分块回读 | 做工具图片预览时，接 `agentSession.readVisualImage` |
| P2-6 | 共享 Agent / 团队共享 | 做共享 Bot 时，接 `teammateView`、`session.tabs.*` 的 `person`，以及 `botShare.*` / `sharedBots.phone.*` |
| P2-7 | GitLab、Discord、Telegram、项目密钥、Task Folder | 按产品优先级排期，不属于本轮兼容工作 |

## 5. 明确不要做的事

以下能力位在对应功能真正实现并验证前，不要加入声明列表：

- `transport.compressed-frames.v1`：OrcaNext 没有压缩帧解码。
- `rpc.staged-reply.v1`：没有分段回复组装。
- `agent.launch.v2` 及其子能力：OrcaNext 走 `agentSession.create`，不走 `agent.launch`。
- `agent-session.structured.hold.v1`：没有会话 hold/release 生命周期。
- `agent-session.model-catalog.model-efforts.v1`：没有思考档位模型目录。
- `agent-session.send-skills.v1`、`agent-session.send-options.v1`：发送路径没有这些字段。
- `agent-session.background-task-*`：没有后台任务行视图。
- `session-tabs.authoritative-inventory.v1`、`split-group-placement.v1` 等：没有对应 UI。
- `terminal.quick-command-*`：没有快捷命令同步。
- `mobile.relay-host-rows-changed-event.v1`：没有处理该事件。
- `aiVault.*`、`settings.agent-*`、`worktree.visibility-*`、`repo.search.*`：没有对应实现或未验证。

## 6. 复核方法

- 按两个提交分别下载协议文件与参数定义，逐文件比对哈希和 diff。
- 用参数目录的增删行统计新增/移除方法。
- 对能力位用上游源码检索确认主机的门控行为，例如 `bots-list-facts.ts` 的 Needs You 回退逻辑、`automations.ts` 的 owner fencing 回退逻辑。
- 本轮没有执行真实主机联调；模拟器已完成安装、启动和空首页验证，P1-1、P1-2 的主机行为需要与真实 Orca 桌面配对后复验。
