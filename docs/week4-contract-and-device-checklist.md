# 第 4 周契约回归与真机验收

## 两版对照

依据上游 [1.4.322 参数目录](https://github.com/stablyai/orca/blob/v1.4.322/src/shared/rpc-contract/rpc-params-catalog.generated.ts) 和 [1.4.323 参数目录](https://github.com/stablyai/orca/blob/v1.4.323/src/shared/rpc-contract/rpc-params-catalog.generated.ts)。下表区分主机能提供的内容和手机实际收到的字段。自动化测试使用脱敏合成数据与本地模拟桌面端，真机数据全部待测。

| 项目 | 1.4.322 | 1.4.323 | 手机处理 |
|---|---|---|---|
| 参数目录 | 1,373 项 | 新增 16 项，共 1,389 项 | 第 4 周方案基线两版各命中 169 个方法名，静态交集不能证明权限或执行结果 |
| 后台任务 | [基础结构](https://github.com/stablyai/orca/blob/v1.4.322/src/shared/agent-session/background-tasks/agent-session-background-task-wire.ts) 有 tasks、settledTasks、可选 children 和 incomplete | [新结构](https://github.com/stablyai/orca/blob/v1.4.323/src/shared/agent-session/background-tasks/agent-session-background-task-wire.ts) 另有 finishedRuns、lastSendAt 与工作流阶段、代理 | 只接受 kind=workflow，按 id、invocationId、generation 去重。状态未知、名单缺失或遭裁剪时保守显示，不推断成功 |
| 能力协商 | 无 child-views 时仍可能有旧任务行 | 只有 child-views 时主机可剥除阶段、已结束记录和最近发送时间 | 只增加 `agent-session.background-task-child-views.v1` 和 `agent-session.background-task-finished-runs.v1`。未声明 stop 或 row-stop，主机可能过滤不可停止行，甚至返回 null |
| 排队发送 | 严格接收 envelope 和 messageId | [新增可选 expectedBodyFingerprint](https://github.com/stablyai/orca/blob/v1.4.323/src/shared/rpc-contract/structured-agent-session/structured-agent-session-core-params.ts) | queuedMessageSend 维持旧形态，不借用编辑草稿的指纹。envelope 的 payloadFingerprint 保留 |
| 工作区、任务、自动化、已读 | 已有仓库列表、事项、自动化元数据和已读接口 | 工作区空白校验细化，自动化消息可带 sharesTurn | 保留原始标识。查看摘要不触发任何已读、任务或自动化操作 |

摘要只用 `agentSession.history` 的尾页与 `agentSession.subscribe`。快照顶层优先，缺失回看当页，两处都缺则清空。增量先校验日志代次、游标与 fence，缺字段保留，null 清空。即使正文为空也处理名单。上翻、预览和旧连接无权覆盖，断线清除。只读面板不读代理全文、不轮询、不缓存摘要。

[手机投影规则](https://github.com/stablyai/orca/blob/v1.4.323/src/main/runtime/rpc/methods/structured-sessions/history/structured-agent-session-background-task-capability.ts)允许只下发每阶段最多 5 个非失败代理及失败项，整包还可裁剪。分母采用可信的已派发数，不能当作最终计划数。旧轮次以 settledAt 与 lastSendAt 对照，仍可查看。缺少结果、unverifiable、取消与失败分开显示。

## 323 新增且客户端未命中的三个方法

| 方法 | 用途与本次边界 |
|---|---|
| [agentSession.workflowAgentTranscript](https://github.com/stablyai/orca/blob/v1.4.323/src/main/runtime/rpc/methods/structured-sessions/history/structured-agent-session-workflow-agent-transcript.ts) | 读取单个 Claude 子代理的转录，受工作区和共享限制，不能列出阶段。摘要不请求全文 |
| [orchestration.sessionActiveRuns](https://github.com/stablyai/orca/blob/v1.4.323/src/main/runtime/rpc/methods/orchestration/access/orchestration-method-access.ts) | 返回协调者活动运行 ID 和 cliCommand，受本地及共享限制。没有成员和阶段结果，不调用、不执行命令 |
| [bots.items.chatOpenTarget](https://github.com/stablyai/orca/blob/v1.4.323/src/shared/rpc-contract/bots-items-params.ts) | 为事项解析目标会话，可能指向新的主对话。与已读确认无关，保留原导航 |

## 待授权的真机清单

每组记录桌面版本、客户端提交、设备形态、窗口 vp、主题、语言、字号、连接方式、轮次、预期、实得和脱敏证据。未获授权前不安装、调试或操作设备进程。

- [ ] **两版与权限**　322、323 各测 LAN 和 Relay。复核无声明、仅 child-views、两项读取能力、不可停止过滤、非 Claude、无数据、拒绝、过期游标、同轮修订、新一轮发送与换机。记录实际字段有无。无数据时保留正文和输入，展开、空名单及纯状态更新不触发已读或其他写入。
- [ ] **多形态窗口**　手机横竖屏、折叠屏内外屏和半折、平板分屏、电脑窗口与全屏。跨宽 719/720、1039/1040 和短边 479/480 vp，检查折痕、系统栏、焦点、滚动和输入区。
- [ ] **大字与输入**　中英、深浅、默认至最大字号、长标题和长错误。读屏、触控、Tab、回车、返回、中文选词、粘贴、Shift+Enter。详情能滚动、关闭，草稿保持，不误发。
- [ ] **切网**　按主机和方向分组，Wi-Fi 与蜂窝互切各至少 30 轮，另测断网、弱网、仅 LAN、仅 Relay。30 秒窗口内按成功 elapsedMs 排序，取第 ceil(0.50n)、ceil(0.95n) 个，无样本留空。填 n＝__，P50/P95＝__ / __ ms，失败率＝失败 /（成功＋失败），取消＝__，首次业务响应＝__ ms，桌面测试编号重复数＝__，自动重发应为 0。
- [ ] **HAP 字节**　使用无敏感内容的测试件，分别从事项和聊天另存、分享，核对原件、重新打开的副本和接收端实读副本的字节数与 SHA-256，能导出时逐字节比较。覆盖 0、1、192 KiB 和 50 MiB 边界及相邻值、取消、断网、无空间，失败不得报成功。无需安装测试件。
- [ ] **进程回收**　根页、普通会话、Bot 主聊和侧聊、群聊均测热返回及冷启。检查 4 小时有效期、1 秒决策、连续两次不稳停止恢复、稳定 5 秒后清尝试。通知、配对链接或用户主动导航优先，目标已删或主机更换安全回退，不重复入栈、重发或凭预览消点。
