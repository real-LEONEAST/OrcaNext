# 官方移动版与 OrcaNext 源码差异审计

> **统一参照**：上游 `stablyai/orca` 发布版 `v1.4.304`（提交 `4bc25c26e6925c18d440acee96522eb1917e4468`，2026-12-10）；本仓库 `7222d71`（2026-12-06）。README、[协议清单](protocol-checklist.md) 与本清单都以此为准。
>
> 第 1–5 节是 **2026-12-04** 的历史审计快照，源码链接固定到 `8fc0b6ee2fe5ee559959a41541b233b6ff7e32db` 以便复现；其中 537 / 26 / 511 等数字只代表当时口径，不是当前进度。

可直接跳到 [当前对齐情况](#当前对齐情况)、[历史 RPC 清单](#2-桌面运行时-rpc-差集)、[功能对照](#3-逐模块功能对比)、[页面交互](#4-各级页面的组件和交互) 或 [原分批计划](#5-分批补齐建议)。

## 当前对齐情况

本表按当前源码核查，只列模块级结论；逐项细节与官方源码链接见第 3 节。后续排期、上游对齐策略与验收节奏见 [后续开发路线图](roadmap-2026q4.md)。

| 模块 | 已有能力 | 仍缺或待复验 |
| --- | --- | --- |
| 首页、配对与连接 | 空首页扫码或粘贴配对；LAN、Relay、「自动/仅局域网/仅中转」；多主机切换、连接诊断、配对中断恢复；首页显示主机、Bot 和活跃对话。[首页][r-home] · [活动与提醒][r-feed] | 主机改名/编辑、代理服务器目录与远程执行目标；跨电脑「需要我处理」汇总和应用角标；两台真实电脑的活动同步仍待复验。 |
| Agent 会话 | 建会话、审批与提问、停止/继续、模型与权限模式、消息队列增删改排序、发送回执、会话改名、历史浏览、附件上传与回读。[会话页][r-session] · [审批与会话接口][r-rpc] | 旧消息回退重写、重启后接着跑、模型目录与思考档位、工具图片回读、MCP/技能面板、会话删除；成功续接仍待正式 Agent 真机复验。 |
| 工作区、文件与 Git/PR | 从已有仓库建工作区、休眠、置顶、标记读状态；文件浏览与预览；Git 状态、差异和历史；GitHub PR 检查。[工作区列表][r-trees] · [文件与 Git 工具][r-tools] | 文件编辑保存与系统分享；Git 暂存、提交、推送和切分支；PR 评论与合并、GitLab MR；项目接入与克隆、删除与归档/恢复。 |
| Bot 与自动化 | Bot 对话、搜索、会话树；可写 Bot 会话；Items 列表、详情、留言、状态和延后；群聊成员、线程、附件与审批；自动化列表、创建、编辑、立即运行和删除。[Bot 对话][r-bots] · [群聊][r-groups] · [自动化][r-automation] | Bot 管理（身份、权限、连接器、共享、记忆、Webhook）；官方连接器工单页；跨电脑群成员增删。 |
| 终端与用量 | 新建、重命名和关闭终端；尺寸同步；宽窗双终端；账号额度只读。[终端][r-terminal] · [用量][r-usage] | ANSI 颜色、光标定位和全屏 TUI；多终端并排/叠放；可编辑快捷键；账号登录与切换。 |
| 远程浏览器与系统推送 | 桌面 Orca 内置浏览器的画面与输入；可选的华为推送适配，默认关闭；在线通知与重连补取；应用内系统通知、点击定位会话与应用角标。[浏览器联调](remote-browser-check.md) · [华为推送接入](harmony-push.md) | 官方中转上的浏览器画面、Push Kit 真机链路、后台/冷启动通知点击与双主机角标仍待实测。 |
| 宽屏、折叠与输入 | 响应式分栏、可拖分隔线、折痕与安全区避让、部分焦点与悬停。[界面设计](ui-top-down-redesign.md) | 跨折痕双侧布局、会话内分屏、键鼠组合键与场景右键、列表拖拽重排。 |

## 1. 历史审计基线与总体对齐度（2026-12-04）

以下内容是历史快照，用于保留审计方法和逐方法证据；当前进度以开头的[当前对齐情况](#当前对齐情况)为准。

**审计基线中的 OrcaNext 能配对电脑、浏览工作区、接续已有 Agent 对话，并收发终端文字。** 当时手机端尚缺创建会话、审批和提问答复、停止生成及系统提醒。官方移动端在本次基线有 **537 个有调用路径的桌面运行时 RPC**。当时 OrcaNext 的业务封装和配对服务直接使用 **23 个**，连接层另使用 **3 个**，合计 **26 个已接入、511 个待接入**。同名方法的接入情况与功能完成度分别核查。

- 官方基线为 `stablyai/orca` 的 `8fc0b6ee2fe5ee559959a41541b233b6ff7e32db`，提交时间 **2026-12-04 12:41:42 UTC（北京时间 20:41:42）**。App Store、Google Play 和 APK 各发行渠道的功能开关、原生模块版本及发布时间可能不同。[提交](https://github.com/stablyai/orca/commit/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db) · [移动端 README][o-mobile]
- OrcaNext 基线为 `1be3d2f568ea419927ff5c0083f1f664d9d91964`，提交时间 **2026-12-04 19:07:00 +08:00**。原审计以该提交为起点，核对范围是源码入口、调用链和报告索引。[OrcaNext 基线提交](https://github.com/real-LEONEAST/OrcaNext/commit/1be3d2f568ea419927ff5c0083f1f664d9d91964)
- iOS 和 Android APK 共用 `mobile/` 的 React Native、Expo 和 Expo Router 代码。配对、应用设置、推送、主页外壳等走原生 React Native。主机页、会话、文件、代码审查、自动化等由原生路由进入 `MobileWebShellScreen`，桌面提供带版本与路由清单的页面资源。内嵌 WebView 路由解析到 `.web.tsx`，继续用 React Native Web 组件，经页面桥将 RPC 转发给同一个已配对运行时。文件选择、录音、剪贴板等由原生桥处理。平台专用 Expo 模块位于 `mobile/modules/`。[应用配置][o-conf] · [原生会话路由][o-session-native] · [Web 会话路由][o-session] · [Shell][o-shell] · [页面清单][o-routes] · [桥接请求][o-bridge]
- 共享代码主要在 `src/shared/`，包括 RPC 参数、Agent 会话状态、侧栏数据、文件、Git 与终端协议。桌面服务实现在 `src/main/runtime/rpc/`。方法可能走执行主机、已配对桌面或桌面默认执行目标。将所有请求发给当前选中的电脑会丢失 SSH 或远程服务器上下文。OrcaNext 当前采用原生 ArkTS/ArkUI，应用层与 LAN、Relay 通道已分离。[RPC 参数目录][o-catalog] · [移动端路由表][o-routing] · [OrcaClientService][n-service]

| 模块 | 对齐度 | 已有能力与主要差距 |
| --- | --- | --- |
| 首页与一级分区 | 部分实现 | 首页已有最近工作区与主机，另有 Bot 页面。官方还有跨电脑 Agent 任务、通知与任务入口、Usage、Automations。 |
| 配对、多电脑与连接 | 部分实现 | 扫码、粘贴、配对深链、LAN、Relay、凭证存储、主机切换及单机诊断已实现。还缺改名与编辑、最新设备身份和恢复路径、服务器代理目录等。 |
| 仓库与工作区 | 部分实现 | 可读列表、搜索、按仓库折叠和按状态筛选。还缺创建、删除、休眠、置顶、读状态回写、桌面侧栏视图与 Git/PR/文件页面。官方归档有单独的能力边界，见 §3。 |
| Agent 会话与聊天 | 部分实现 | 已有会话的历史和实时更新、发送、模型/权限模式、附件上传、本地听写、基础 Markdown / Diff。还缺创建、待处理卡片、停止、队列、回退重发、命令、文件引用与富工具卡。 |
| Bot 与群聊 | 部分实现 | 可选电脑与 Bot 并读已有对话。Bot 主动发消息、建对话、管理、群聊和 Items 均有缺口。 |
| 终端 | 部分实现 | 可读写现有终端并追尾，提供固定常用键。还缺新建、重命名、关闭、ANSI 终端网格、真实尺寸同步、并排或叠放及可编辑快捷键。 |
| 通知与系统集成 | 部分实现 | 前台重连、配对深链、一些文本剪贴板操作已实现。推送、错过通知补取、角标、业务深链、附件分享仍缺。 |
| Usage、Automations、浏览器 | 未移植 | 三个功能入口均缺。应用设置有主题、诊断等基础功能，因此设置本身属于部分实现。 |
| 宽屏、折叠与桌面输入 | 部分实现 | 已有响应式分栏、拖动分隔线、折痕和标题栏避让。还缺内容跨折痕双侧布局、会话内分屏、键盘组合键及场景右键。 |

### 已对齐的基础功能

配对码识别与扫码/粘贴入口、多主机选择、主机仓库与工作区只读列表、已有结构化会话历史与消息收发、已有终端基本文本收发，都可以沿该版本的 OrcaNext 入口追到运行代码。表里的「部分实现」衡量的是整个模块。[OrcaClientService][n-service] · [RuntimeRpc][n-rpc] · [Index][n-index]

## 2. 桌面运行时 RPC 差集

**统计口径**为方法名去重，覆盖 iOS/Android 原生路由、当前公开给手机的 Web Shell 页面路由和可到达的共享模块。用 TypeScript 语法解析查找 `defineRpcOperation` 等方法定义、直接请求和流式订阅，再追踪导入常量、运行时选择的方法、释放订阅映射和资源分段请求。以 `rpc-params-catalog.generated.ts`、移动端服务器路由及方法注册辅助辨认，另用 `mobile/rpc-foundation/goldens/` 中的 **88 个已录到的方法名**交叉核对，均可对应到结果。平台导入图用来找可达模块，方法纳入仍以各处实际请求为准。统计包括更新、诊断、登录、旧主机回退、可选能力及同一方法的取消端，实际手机是否出现入口取决于主机版本、开关、Agent 和权限。[上游参数目录][o-catalog] · [Web Shell 路由声明][o-routes] · [移动端路由表][o-routing] · [流释放映射][o-unsub] · [录制样本目录][o-gold]

本节按第 1 节的两份源码快照统计。标为「待接入」的方法中，部分已在后续版本接入。

**需要区分的边界**

- 桌面 CLI 或服务器独有的方法和移动端翻译键不计入。例如 `terminal.split`、`terminal.resizeForClient`、`worktree.archive` / `worktree.restore`、`bots.chats.open`、`files.readDocPreview`、`files.saveBegin` / `files.saveCommit`。手机终端分栏来自展示布局，尺寸经 `terminal.updateViewport`。手机 Bot 打开聊天走 `bots.chat.open`，普通文件分块上传复用 `files.saveChunk` / `files.saveAbort`。
- `native.clipboard.*`、`native.media.*`、`native.audio.*`、`native.speech.act`、`native.file.share`、`native.document.view` 等是页面调用手机系统的桥方法。配对和 E2EE 帧、Relay 信令、二进制终端输出、服务器推送事件帧、系统推送服务、HTTP 注册和下载另按相应协议或平台能力比对。聊天设置键、Git 操作参数、视口行列等同一个 RPC 下的不同参数只计一次。[手机桥方法][o-verbs] · [Web Shell 主机桥][o-bridge]
- `mobileWeb.bundle.*` 确实由官方手机向运行时请求，因此计入。它们负责官方页面版本与资源下发，ArkUI 移植各项业务时可直接实现界面。服务器注册表也有一些列在共享常量里的方法，只有看到手机执行路径才计入。

| 集合 | 数量 | 方法或口径 |
| --- | ---: | --- |
| 官方实际调用 | 537 | 原生与 Web Shell 合并去重。 |
| OrcaNext 业务封装与配对服务 | 23 | `status.get`、`repo.list`、`worktree.list`、`bots.list`、`bots.chats`、`session.tabs.list/subscribe/unsubscribe`、`terminal.read/subscribe/unsubscribe/send`、`agentSession.history/options/setOption/subscribe/unsubscribe/send`、`agentSessionAttachment.uploadStart/uploadAppend/uploadCommit/uploadAbort`、`pairing.exchangeTicket`。 |
| OrcaNext 连接层额外调用 | 3 | `runtime.clientCapabilities.update`（`HostSession`）和 `pairing.provisionRelay`、`pairing.getEndpoints`（`RelaySession`）。 |
| 官方与 OrcaNext 交集 | 26 | 上述 23 + 3 个均可在官方调用链中找到。 |
| 官方有、OrcaNext 待接入 | 511 | 按方法一行列在下方。同名已接入的参数、状态和交互差距见 §3。 |

OrcaNext 证据见 [RuntimeRpc 业务方法][n-rpc]、[OrcaClientService 配对流程][n-service]、[HostSession 能力上报][n-host-session]、[RelaySession 端点与凭证][n-relay]。

### 逐方法差集

每行是一个可追到官方客户端请求的桌面 RPC。最后一列链接到本次上游 SHA 的客户端定义、常量或实际调用点。操作在 UI 中的组织方式见 §3。


#### 主机账户与用量（14 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `accounts.antigravityList` | 列出主机上已保存的 Antigravity 账户 | [mobile/src/accounts/provider-account-operations.ts:40](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/accounts/provider-account-operations.ts#L40) |
| `accounts.antigravitySelect` | 切换 Antigravity 使用的账户 | [mobile/src/accounts/provider-account-operations.ts:50](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/accounts/provider-account-operations.ts#L50) |
| `accounts.consumeCodexResetCredit` | 领取 Codex 用量重置额度 | [mobile/src/accounts/usage/codex-reset-credit-consume-operations.ts:10](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/accounts/usage/codex-reset-credit-consume-operations.ts#L10) |
| `accounts.hostSignInCancel` | 取消正在进行的主机账户登录 | [mobile/src/accounts/sign-in/host-account-sign-in-operations.ts:65](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/accounts/sign-in/host-account-sign-in-operations.ts#L65) |
| `accounts.hostSignInStart` | 发起主机上的账户登录 | [mobile/src/accounts/sign-in/host-account-sign-in-operations.ts:62](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/accounts/sign-in/host-account-sign-in-operations.ts#L62) |
| `accounts.hostSignInSubmitCode` | 把授权页给出的验证码交给主机 | [mobile/src/accounts/sign-in/host-account-sign-in-operations.ts:64](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/accounts/sign-in/host-account-sign-in-operations.ts#L64) |
| `accounts.hostSignInWait` | 等待主机账户登录完成 | [mobile/src/accounts/sign-in/host-account-sign-in-operations.ts:63](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/accounts/sign-in/host-account-sign-in-operations.ts#L63) |
| `accounts.list` | 读取账户列表、用量和刷新状态 | [mobile/src/accounts/sign-in/use-chat-account-sign-in.tsx:18](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/accounts/sign-in/use-chat-account-sign-in.tsx#L18) |
| `accounts.selectClaude` | 选择 Claude 使用的账户 | [mobile/src/accounts/MobileAccountsScreen.tsx:181](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/accounts/MobileAccountsScreen.tsx#L181) |
| `accounts.selectCodex` | 选择 Codex 默认账户 | [mobile/src/accounts/MobileAccountsScreen.tsx:184](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/accounts/MobileAccountsScreen.tsx#L184) |
| `accounts.selectCodexForTarget` | 为指定运行目标选择 Codex 账户 | [mobile/src/accounts/MobileAccountsScreen.tsx:183](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/accounts/MobileAccountsScreen.tsx#L183) |
| `accounts.selectData` | 切换在账户界面选中的数据账户 | [mobile/src/accounts/provider-account-operations.ts:30](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/accounts/provider-account-operations.ts#L30) |
| `accounts.subscribe` | 订阅账户及用量变化 | [mobile/src/accounts/accounts-snapshot-stream.ts:87](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/accounts/accounts-snapshot-stream.ts#L87) |
| `accounts.unsubscribe` | 关闭账户更新订阅 | [mobile/src/transport/rpc/rpc-client-server-subscription.ts:7](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/transport/rpc/rpc-client-server-subscription.ts#L7) |

#### Agent 启动（2 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `agent.launch` | 在指定工作区启动 Agent | [mobile/src/new-workspace/creation/mobile-workspace-create-operations.ts:34](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/new-workspace/creation/mobile-workspace-create-operations.ts#L34) |
| `agent.launchReplay` | 查询或重放一次启动的结果以恢复丢失的回执 | [mobile/src/new-workspace/creation/mobile-workspace-create-operations.ts:44](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/new-workspace/creation/mobile-workspace-create-operations.ts#L44) |

#### Agent 活动（2 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `agentActivity.clear` | 清理已结束的 Agent 活动记录 | [mobile/src/agents/use-agent-activity-writes.ts:25](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/agents/use-agent-activity-writes.ts#L25) |
| `agentActivity.setRead` | 同步 Agent 活动的已读或未读 | [mobile/src/agents/use-agent-activity-writes.ts:16](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/agents/use-agent-activity-writes.ts#L16) |

#### 主机 Agent CLI 更新（2 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `agentCliUpdate.check` | 检查主机上 Agent CLI 是否可更新 | [mobile/src/host-screen/identity/updates/agent-cli-update-operations.ts:70](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/identity/updates/agent-cli-update-operations.ts#L70) |
| `agentCliUpdate.run` | 在主机上执行 Agent CLI 更新 | [mobile/src/host-screen/identity/updates/agent-cli-update-operations.ts:80](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/identity/updates/agent-cli-update-operations.ts#L80) |

#### 结构化会话（35 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `agentSession.accountUsage` | 读当前 Agent 会话的账户用量 | [mobile/src/session/native-chat/usage/use-mobile-structured-account-usage.ts:38](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/usage/use-mobile-structured-account-usage.ts#L38) |
| `agentSession.agents` | 读取主机上注册的 Agent 类型 | [mobile/src/session/native-chat/agent-session/use-mobile-registered-agent.ts:16](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/agent-session/use-mobile-registered-agent.ts#L16) |
| `agentSession.cancel` | 停止当前生成 | [mobile/src/session/native-chat/agent-session/mobile-structured-agent-session-cancel.ts:91](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/agent-session/mobile-structured-agent-session-cancel.ts#L91) |
| `agentSession.cancelUsageLimitContinue` | 撤销等待额度恢复后自动继续的安排 | [mobile/src/session/native-chat/status/use-mobile-native-chat-usage-limit.ts:173](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/status/use-mobile-native-chat-usage-limit.ts#L173) |
| `agentSession.commands` | 读取斜杠命令候选 | [mobile/src/session/native-chat/composer/commands/use-mobile-structured-session-commands.ts:43](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/composer/commands/use-mobile-structured-session-commands.ts#L43) |
| `agentSession.continueInterrupted` | 继续被中断的会话 | [mobile/src/session/native-chat/composer/delivery/use-mobile-structured-interrupted-continue.ts:82](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/composer/delivery/use-mobile-structured-interrupted-continue.ts#L82) |
| `agentSession.conversationCommand` | 执行清空上下文、压缩上下文等会话命令 | [mobile/src/session/native-chat/composer/commands/mobile-structured-composer-command.ts:116](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/composer/commands/mobile-structured-composer-command.ts#L116) |
| `agentSession.create` | 新建结构化 Agent 会话 | [mobile/src/session/native-chat/agent-session/mobile-structured-create-operations.ts:20](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/agent-session/mobile-structured-create-operations.ts#L20) |
| `agentSession.createSupport` | 查询能否启动该 Agent 及可选启动方式 | [mobile/src/session/native-chat/agent-session/mobile-structured-create-operations.ts:9](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/agent-session/mobile-structured-create-operations.ts#L9) |
| `agentSession.currentRequests` | 取回当前待处理的审批和问题 | [mobile/src/bots/items/waiting-chat-current-request.ts:62](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/items/waiting-chat-current-request.ts#L62) |
| `agentSession.delete` | 删除已存在的会话 | [mobile/src/bots/MobileBotChatDelete.tsx:44](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/MobileBotChatDelete.tsx#L44) |
| `agentSession.hold` | 暂控会话输入，为后续操作保留一致的会话状态 | [mobile/src/session/native-chat/agent-session/use-mobile-structured-agent-state.ts:179](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/agent-session/use-mobile-structured-agent-state.ts#L179) |
| `agentSession.item` | 按 ID 补读一条消息或工具记录 | [mobile/src/session/native-chat/transcript/projection/mobile-native-chat-item-read.ts:20](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/projection/mobile-native-chat-item-read.ts#L20) |
| `agentSession.mcp` | 读取或操作本会话的 MCP 面板内容 | [mobile/src/session/native-chat/mcp/use-mobile-structured-mcp-panel.ts:113](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/mcp/use-mobile-structured-mcp-panel.ts#L113) |
| `agentSession.modelCatalog` | 获取新建会话可选模型及档位 | [mobile/src/bots/use-bot-model-choices.ts:50](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/use-bot-model-choices.ts#L50) |
| `agentSession.queuedMessageDelete` | 删除一条待发消息 | [mobile/src/session/native-chat/input/queued-messages/use-mobile-structured-queued-message-controls.ts:196](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/queued-messages/use-mobile-structured-queued-message-controls.ts#L196) |
| `agentSession.queuedMessageEditHold` | 取得队列内编辑权，避免另一端同时更新这条消息 | [mobile/src/session/native-chat/input/queued-messages/mobile-queued-message-edit-lease.ts:25](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/queued-messages/mobile-queued-message-edit-lease.ts#L25) |
| `agentSession.queuedMessageMove` | 调整待发消息顺序 | [mobile/src/session/native-chat/input/queued-messages/use-mobile-queued-message-composer-actions.ts:54](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/queued-messages/use-mobile-queued-message-composer-actions.ts#L54) |
| `agentSession.queuedMessageSend` | 立即送出某条队列消息 | [mobile/src/session/native-chat/input/queued-messages/use-mobile-structured-queued-message-controls.ts:179](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/queued-messages/use-mobile-structured-queued-message-controls.ts#L179) |
| `agentSession.queuedMessageUpdate` | 保存排队消息的修改 | [mobile/src/session/native-chat/input/queued-messages/use-mobile-structured-queued-edit.ts:203](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/queued-messages/use-mobile-structured-queued-edit.ts#L203) |
| `agentSession.queuedMessagesResume` | 恢复暂停的发送队列 | [mobile/src/session/native-chat/input/queued-messages/use-mobile-structured-queued-message-controls.ts:287](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/queued-messages/use-mobile-structured-queued-message-controls.ts#L287) |
| `agentSession.queuedMessagesSendAll` | 集中发送队列中的消息 | [mobile/src/session/native-chat/agent-session/use-mobile-structured-agent-mutation.ts:124](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/agent-session/use-mobile-structured-agent-mutation.ts#L124) |
| `agentSession.readVisual` | 打开工具产生的图片等可视结果 | [mobile/src/session/native-chat/visual/mobile-native-chat-visual-read.ts:45](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/visual/mobile-native-chat-visual-read.ts#L45) |
| `agentSession.release` | 释放本端持有的会话控制 | [mobile/src/session/native-chat/agent-session/use-mobile-structured-agent-state.ts:220](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/agent-session/use-mobile-structured-agent-state.ts#L220) |
| `agentSession.rename` | 重命名会话 | [mobile/src/session/tabs/use-mobile-session-close-actions.ts:49](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/tabs/use-mobile-session-close-actions.ts#L49) |
| `agentSession.respondToApproval` | 审批或拒绝 Agent 的权限请求 | [mobile/src/session/native-chat/input/prompts/use-mobile-structured-prompt-responses.ts:60](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/prompts/use-mobile-structured-prompt-responses.ts#L60) |
| `agentSession.respondToQuestion` | 回答 Agent 提问中的选择项和文字 | [mobile/src/session/native-chat/input/prompts/use-mobile-structured-prompt-responses.ts:81](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/prompts/use-mobile-structured-prompt-responses.ts#L81) |
| `agentSession.restartContinue` | 重启并接着跑当前对话 | [mobile/src/agent-history/use-agent-history-restart-offer.ts:33](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/agent-history/use-agent-history-restart-offer.ts#L33) |
| `agentSession.restartResumable` | 检查本会话能否重启并恢复 | [mobile/src/agent-history/use-agent-history-restart-offer.ts:22](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/agent-history/use-agent-history-restart-offer.ts#L22) |
| `agentSession.reveal` | 定位并打开已有 Agent 会话 | [mobile/src/session/native-chat/agent-session/mobile-structured-session-open-rpc.ts:39](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/agent-session/mobile-structured-session-open-rpc.ts#L39) |
| `agentSession.rewind` | 回退到指定消息，取回草稿再编辑和发送 | [mobile/src/session/native-chat/agent-session/use-mobile-structured-agent-rewind.ts:84](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/agent-session/use-mobile-structured-agent-rewind.ts#L84) |
| `agentSession.sendRecorded` | 确认前一次发送是否已经被主机记录，避免重复发送 | [mobile/src/session/native-chat/composer/delivery/mobile-structured-send-recorded-read.ts:14](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/composer/delivery/mobile-structured-send-recorded-read.ts#L14) |
| `agentSession.skipAsyncQuestions` | 跳过一条可异步回答的 Agent 提问 | [mobile/src/session/native-chat/agent-session/use-mobile-structured-async-questions.ts:62](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/agent-session/use-mobile-structured-async-questions.ts#L62) |
| `agentSession.subscribeStatus` | 收到会话运行状态变化 | [mobile/src/session/native-chat/agent-session/mobile-structured-session-status-feed.ts:114](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/agent-session/mobile-structured-session-status-feed.ts#L114) |
| `agentSession.threadGoal` | 查看或调整对话目标 | [mobile/src/session/native-chat/input/tasks/use-mobile-structured-thread-goal.ts:121](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/tasks/use-mobile-structured-thread-goal.ts#L121) |

#### 会话附件（2 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `agentSessionAttachment.read` | 读取历史附件或图片内容 | [mobile/src/session/native-chat/visual/mobile-native-chat-image-preview.ts:23](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/visual/mobile-native-chat-image-preview.ts#L23) |
| `agentSessionAttachment.readTextChunk` | 分块读取文字附件 | [mobile/src/files/attachments/mobile-chat-attachment-read.ts:19](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/attachments/mobile-chat-attachment-read.ts#L19) |

#### 历史与恢复（3 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `aiVault.listSessions` | 列出工作区以往的 Agent 会话 | [mobile/src/agent-history/mobile-agent-history-operations.ts:46](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/agent-history/mobile-agent-history-operations.ts#L46) |
| `aiVault.prepareSessionHandoffPrompt` | 为交接生成一份包含前情的提示词 | [mobile/src/agent-history/mobile-agent-history-operations.ts:100](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/agent-history/mobile-agent-history-operations.ts#L100) |
| `aiVault.prepareSessionResume` | 为原 Agent 履历生成可恢复的会话启动材料 | [mobile/src/agent-history/mobile-ai-vault-resume-operations.ts:9](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/agent-history/mobile-ai-vault-resume-operations.ts#L9) |

#### 自动化（7 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `automation.create` | 新建自动化规则 | [mobile/src/automations/automation-operations.ts:35](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/automations/automation-operations.ts#L35) |
| `automation.delete` | 删除自动化 | [mobile/src/automations/automation-operations.ts:53](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/automations/automation-operations.ts#L53) |
| `automation.list` | 查看规则列表 | [mobile/src/automations/automation-operations.ts:17](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/automations/automation-operations.ts#L17) |
| `automation.runNow` | 立即执行一次自动化 | [mobile/src/automations/automation-operations.ts:62](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/automations/automation-operations.ts#L62) |
| `automation.runs` | 查看各次运行和结果 | [mobile/src/automations/automation-operations.ts:71](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/automations/automation-operations.ts#L71) |
| `automation.show` | 读取单条规则及配置 | [mobile/src/automations/automation-operations.ts:26](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/automations/automation-operations.ts#L26) |
| `automation.update` | 编辑启停状态、日程或规则内容 | [mobile/src/automations/automation-operations.ts:44](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/automations/automation-operations.ts#L44) |

#### Bot、群聊、任务项与工具（107 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `bots.access.decide` | 审批或拒绝来自外部的 Bot 使用请求 | [mobile/src/bots/bot-access-request-operations.ts:32](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-access-request-operations.ts#L32) |
| `bots.access.list` | 列出 Bot 的待处理访问请求 | [mobile/src/bots/bot-access-request-operations.ts:16](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-access-request-operations.ts#L16) |
| `bots.access.redeem` | 用收到的邀请或授权链接兑现 Bot 访问 | [mobile/src/bots/bot-access-request-redeem.ts:19](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-access-request-redeem.ts#L19) |
| `bots.activity` | 读取 Bot 活动动态 | [mobile/src/bots/bot-sheet-operations.ts:108](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-sheet-operations.ts#L108) |
| `bots.agentChoices` | 列出创建或配置 Bot 可选的 Agent | [mobile/src/bots/new-bot-host-reads.ts:16](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/new-bot-host-reads.ts#L16) |
| `bots.avatar.read` | 读取 Bot 的头像 | [mobile/src/bots/host-bots-operations.ts:167](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/host-bots-operations.ts#L167) |
| `bots.avatar.upload` | 上传或替换 Bot 头像 | [mobile/src/bots/bot-sheet-operations.ts:29](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-sheet-operations.ts#L29) |
| `bots.chat.open` | 打开或创建指定 Bot 的对话 | [mobile/src/bots/host-bots-read.ts:141](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/host-bots-read.ts#L141) |
| `bots.chat.reset` | 重置 Bot 对话 | [mobile/src/bots/bot-sheet-operations.ts:83](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-sheet-operations.ts#L83) |
| `bots.chatTree` | 加载 Bot 的会话树 | [mobile/src/bots/use-phone-bot-chat-tree.ts:33](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/use-phone-bot-chat-tree.ts#L33) |
| `bots.chats.own` | 读取客户端有权管理的 Bot 对话 | [mobile/src/bots/host-bots-operations.ts:195](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/host-bots-operations.ts#L195) |
| `bots.chats.search` | 搜索 Bot 对话内容和相关记录 | [mobile/src/bots/use-phone-bot-chat-tree.ts:23](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/use-phone-bot-chat-tree.ts#L23) |
| `bots.composio.add` | 给 Bot 添加 Composio 集成 | [mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts:113](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts#L113) |
| `bots.composio.app` | 查看某个 Composio 应用详情 | [mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts:70](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts#L70) |
| `bots.composio.apps` | 浏览可连接的 Composio 应用 | [mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts:53](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts#L53) |
| `bots.composio.cancelConnect` | 取消 Composio 连接过程 | [mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts:133](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts#L133) |
| `bots.composio.connect` | 启动 Composio 应用授权 | [mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts:102](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts#L102) |
| `bots.composio.connections` | 列出已连接的 Composio 账号 | [mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts:26](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts#L26) |
| `bots.composio.declineKey` | 拒绝或跳过配置 Composio 密钥的提示 | [mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts:91](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts#L91) |
| `bots.composio.disconnect` | 解绑 Composio 连接 | [mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts:123](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts#L123) |
| `bots.composio.eventsByHand` | 走手工方式设置 Composio 事件 | [mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts:171](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts#L171) |
| `bots.composio.eventsStatus` | 查看 Composio 事件接入状态 | [mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts:150](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts#L150) |
| `bots.composio.setKey` | 配置 Composio 密钥 | [mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts:81](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts#L81) |
| `bots.composio.setUpEvents` | 设置 Composio 事件自动接入 | [mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts:160](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts#L160) |
| `bots.composio.status` | 读取 Composio 集成状态 | [mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts:12](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/bot-cards/mobile-composio-operations.ts#L12) |
| `bots.connect.cancel` | 取消 Bot 的外部账户授权流程 | [mobile/src/bots/connectors/bot-connector-account-operations.ts:67](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-connector-account-operations.ts#L67) |
| `bots.connect.redeem` | 兑换外部账户连接结果 | [mobile/src/bots/connectors/bot-connector-account-operations.ts:70](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-connector-account-operations.ts#L70) |
| `bots.connect.start` | 开始连接 Bot 所用的外部账户 | [mobile/src/bots/connectors/bot-connector-account-operations.ts:55](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-connector-account-operations.ts#L55) |
| `bots.connect.wait` | 等待外部账户连接完成 | [mobile/src/bots/connectors/bot-connector-account-operations.ts:60](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-connector-account-operations.ts#L60) |
| `bots.create` | 创建 Bot 并保存初始身份和配置 | [mobile/src/bots/bot-sheet-operations.ts:51](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-sheet-operations.ts#L51) |
| `bots.delete` | 删除 Bot | [mobile/src/bots/bot-sheet-operations.ts:40](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-sheet-operations.ts#L40) |
| `bots.github.setDefaultBot` | 将指定 Bot 设为 GitHub 的默认 Bot | [mobile/src/bots/connectors/bot-connector-account-operations.ts:78](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-connector-account-operations.ts#L78) |
| `bots.github.state` | 查看当前 Bot 的 GitHub 连接状态 | [mobile/src/bots/connectors/bot-connector-people-operations.ts:43](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-connector-people-operations.ts#L43) |
| `bots.github.unlink` | 解绑 Bot 的 GitHub 连接 | [mobile/src/bots/connectors/bot-connector-account-operations.ts:81](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-connector-account-operations.ts#L81) |
| `bots.github.users` | 获取可授权或选择的 GitHub 用户 | [mobile/src/bots/connectors/bot-connector-people-operations.ts:52](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-connector-people-operations.ts#L52) |
| `bots.googleSetup.answer` | 回答 Google 设置向导的问题 | [mobile/src/session/native-chat/transcript/bot-cards/mobile-bot-card-operations.ts:97](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/bot-cards/mobile-bot-card-operations.ts#L97) |
| `bots.googleSetup.read` | 读取 Google 设置向导进度 | [mobile/src/session/native-chat/transcript/bot-cards/mobile-bot-card-operations.ts:75](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/bot-cards/mobile-bot-card-operations.ts#L75) |
| `bots.googleSetup.start` | 启动 Google 设置向导 | [mobile/src/bots/connectors/bot-connector-account-operations.ts:87](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-connector-account-operations.ts#L87) |
| `bots.groups.create` | 创建有多个 Bot 的群聊 | [mobile/src/bots/bot-group-operations.ts:34](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-group-operations.ts#L34) |
| `bots.groups.delete` | 删除群聊 | [mobile/src/bots/bot-group-operations.ts:99](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-group-operations.ts#L99) |
| `bots.groups.list` | 列出群聊 | [mobile/src/bots/bot-group-operations.ts:9](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-group-operations.ts#L9) |
| `bots.groups.newThread` | 在群里开始新话题 | [mobile/src/bots/bot-group-operations.ts:77](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-group-operations.ts#L77) |
| `bots.groups.read` | 读取群聊记录及成员活动 | [mobile/src/bots/bot-group-operations.ts:18](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-group-operations.ts#L18) |
| `bots.groups.reorder` | 调整群聊顺序 | [mobile/src/bots/bot-group-operations.ts:90](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-group-operations.ts#L90) |
| `bots.groups.send` | 发送群消息并让群内 Bot 处理 | [mobile/src/bots/bot-group-operations.ts:52](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-group-operations.ts#L52) |
| `bots.groups.stop` | 停止群聊当前运行 | [mobile/src/bots/bot-group-operations.ts:61](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-group-operations.ts#L61) |
| `bots.groups.update` | 修改群名或成员等设置 | [mobile/src/bots/bot-group-operations.ts:43](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-group-operations.ts#L43) |
| `bots.import.sources` | 列出可导入的 Bot 来源 | [mobile/src/bots/bot-import-host-reads.ts:20](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-import-host-reads.ts#L20) |
| `bots.items.owner.comment` | 给 Bot 任务项留言或回答任务里的问题 | [mobile/src/bots/items/bot-item-operations.ts:58](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/items/bot-item-operations.ts#L58) |
| `bots.items.owner.list` | 列出 Bot 的任务项和计数 | [mobile/src/bots/items/bot-item-operations.ts:28](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/items/bot-item-operations.ts#L28) |
| `bots.items.owner.opened` | 同步任务列表的查看位置以更新未读 | [mobile/src/bots/items/bot-item-operations.ts:48](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/items/bot-item-operations.ts#L48) |
| `bots.items.owner.show` | 打开单个任务项及来往记录 | [mobile/src/bots/items/bot-item-operations.ts:38](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/items/bot-item-operations.ts#L38) |
| `bots.items.owner.snooze` | 将任务延后显示或撤销延后 | [mobile/src/bots/items/bot-item-operations.ts:78](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/items/bot-item-operations.ts#L78) |
| `bots.items.owner.status` | 批量改任务状态，例如完成、等待或取消 | [mobile/src/bots/items/bot-item-operations.ts:68](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/items/bot-item-operations.ts#L68) |
| `bots.kickoff.retry` | 重试启动 Bot 的首次任务 | [mobile/src/bots/bot-sheet-operations.ts:72](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-sheet-operations.ts#L72) |
| `bots.linear.members` | 列出可授权的 Linear 成员 | [mobile/src/bots/connectors/bot-connector-people-operations.ts:49](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-connector-people-operations.ts#L49) |
| `bots.linear.setDefaultBot` | 设定 Linear 的默认 Bot | [mobile/src/bots/connectors/bot-connector-account-operations.ts:74](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-connector-account-operations.ts#L74) |
| `bots.linear.state` | 查看 Bot 的 Linear 连接和设置 | [mobile/src/bots/connectors/bot-connector-people-operations.ts:42](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-connector-people-operations.ts#L42) |
| `bots.linear.unlink` | 解除 Linear 绑定 | [mobile/src/bots/connectors/bot-connector-account-operations.ts:82](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-connector-account-operations.ts#L82) |
| `bots.lookAround.lookNow` | 让 Bot 现在检查配置关注的项目 | [mobile/src/bots/bot-up-next-operations.ts:29](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-up-next-operations.ts#L29) |
| `bots.memory.edit` | 编辑 Bot 的一条记忆 | [mobile/src/bots/soul-memory/bot-memory-operations.ts:12](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/soul-memory/bot-memory-operations.ts#L12) |
| `bots.memory.forget` | 让 Bot 忘掉一条记忆 | [mobile/src/bots/soul-memory/bot-memory-operations.ts:38](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/soul-memory/bot-memory-operations.ts#L38) |
| `bots.memory.history` | 查看 Bot 的记忆变更记录 | [mobile/src/bots/soul-memory/bot-memory-operations.ts:48](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/soul-memory/bot-memory-operations.ts#L48) |
| `bots.memory.undo` | 撤销一次记忆改动 | [mobile/src/bots/soul-memory/bot-memory-operations.ts:63](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/soul-memory/bot-memory-operations.ts#L63) |
| `bots.offer.answer` | 回答 Bot 提出的处理方案或接手提议 | [mobile/src/session/native-chat/transcript/bot-cards/mobile-bot-card-operations.ts:86](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/bot-cards/mobile-bot-card-operations.ts#L86) |
| `bots.request.outcome` | 查 Bot 请求的处理结果 | [mobile/src/session/native-chat/transcript/bot-cards/mobile-bot-card-operations.ts:21](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/bot-cards/mobile-bot-card-operations.ts#L21) |
| `bots.roster` | 读取主机的 Bot 名册及适用的状态 | [mobile/src/bots/bot-group-operations.ts:110](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-group-operations.ts#L110) |
| `bots.sendRunAgain` | 重新运行 Bot 的一次请求 | [mobile/src/bots/bot-sheet-operations.ts:94](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-sheet-operations.ts#L94) |
| `bots.session.start` | 启动一个 Bot 会话 | [mobile/src/bots/bot-sheet-operations.ts:61](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-sheet-operations.ts#L61) |
| `bots.share.prepare` | 准备可分享的 Bot 发布内容 | [mobile/src/bots/sharing/bot-share-operations.ts:104](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/sharing/bot-share-operations.ts#L104) |
| `bots.share.publish` | 发布 Bot 分享链接 | [mobile/src/bots/sharing/bot-share-operations.ts:154](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/sharing/bot-share-operations.ts#L154) |
| `bots.share.review` | 预览从分享链接收到的 Bot 配置 | [mobile/src/bots/sharing/bot-share-receive-operations.ts:72](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/sharing/bot-share-receive-operations.ts#L72) |
| `bots.share.status` | 查看共享链接是否启用 | [mobile/src/bots/sharing/bot-share-operations.ts:177](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/sharing/bot-share-operations.ts#L177) |
| `bots.share.stop` | 关闭 Bot 分享链接 | [mobile/src/bots/sharing/bot-share-operations.ts:187](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/sharing/bot-share-operations.ts#L187) |
| `bots.share.view` | 查看收到的 Bot 分享概要 | [mobile/src/bots/sharing/bot-share-operations.ts:128](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/sharing/bot-share-operations.ts#L128) |
| `bots.skillProjects.scan` | 扫描 Bot 技能可用的项目 | [mobile/src/bots/skills/bot-skills-operations.ts:33](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/skills/bot-skills-operations.ts#L33) |
| `bots.slack.members` | 列出有权向 Bot 提问的 Slack 成员 | [mobile/src/bots/connectors/bot-connector-people-operations.ts:45](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-connector-people-operations.ts#L45) |
| `bots.slack.remove` | 移除 Bot 与 Slack 的绑定 | [mobile/src/bots/connectors/bot-slack-operations.ts:77](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-slack-operations.ts#L77) |
| `bots.slack.saveGrant` | 保存 Slack 授权规则 | [mobile/src/bots/connectors/bot-slack-operations.ts:74](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-slack-operations.ts#L74) |
| `bots.slack.setPostAs` | 选择 Bot 在 Slack 里的发言身份 | [mobile/src/bots/connectors/bot-slack-operations.ts:80](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-slack-operations.ts#L80) |
| `bots.slack.setUpApp` | 开始配置 Bot 的 Slack 应用 | [mobile/src/bots/connectors/bot-slack-operations.ts:75](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-slack-operations.ts#L75) |
| `bots.slack.state` | 读取 Slack 连接状态 | [mobile/src/bots/connectors/bot-slack-operations.ts:39](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-slack-operations.ts#L39) |
| `bots.suggestions.dismiss` | 忽略 Bot 的一条建议 | [mobile/src/bots/bot-up-next-operations.ts:19](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-up-next-operations.ts#L19) |
| `bots.suggestions.start` | 按建议让 Bot 开始执行 | [mobile/src/bots/bot-up-next-operations.ts:9](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-up-next-operations.ts#L9) |
| `bots.takeOver` | 将已有工作区交给某个 Bot 接手 | [mobile/src/host-screen/workspace-actions/hand-to-bot-operations.ts:33](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/workspace-actions/hand-to-bot-operations.ts#L33) |
| `bots.tidyUp.get` | 查看 Bot 清理旧聊天的规则和结果 | [mobile/src/bots/bot-tidy-up-operations.ts:10](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-tidy-up-operations.ts#L10) |
| `bots.tidyUp.now` | 立即运行一次 Bot 聊天整理 | [mobile/src/bots/bot-tidy-up-operations.ts:20](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-tidy-up-operations.ts#L20) |
| `bots.tidyUp.undo` | 撤销刚才的整理操作 | [mobile/src/bots/bot-tidy-up-operations.ts:30](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-tidy-up-operations.ts#L30) |
| `bots.tools.add` | 添加一个 Bot 工具 | [mobile/src/bots/tools/bot-tool-operations.ts:91](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/tools/bot-tool-operations.ts#L91) |
| `bots.tools.cancelProblems` | 取消本次 Bot 工具问题检查 | [mobile/src/bots/tools/bot-tool-operations.ts:81](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/tools/bot-tool-operations.ts#L81) |
| `bots.tools.connect` | 连接 Bot 工具服务 | [mobile/src/bots/tools/bot-tool-operations.ts:268](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/tools/bot-tool-operations.ts#L268) |
| `bots.tools.context` | 获取 Bot 工具页的工作上下文 | [mobile/src/bots/tools/bot-tool-operations.ts:133](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/tools/bot-tool-operations.ts#L133) |
| `bots.tools.details` | 查看某个 Bot 工具的详细配置 | [mobile/src/bots/tools/bot-tool-operations.ts:122](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/tools/bot-tool-operations.ts#L122) |
| `bots.tools.finishSignIn` | 完成 Bot 工具登录并确认结果 | [mobile/src/bots/tools/bot-tool-operations.ts:281](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/tools/bot-tool-operations.ts#L281) |
| `bots.tools.list` | 查看 Bot 可用工具列表 | [mobile/src/bots/tools/bot-tool-operations.ts:31](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/tools/bot-tool-operations.ts#L31) |
| `bots.tools.problems` | 检查 Bot 工具是否配置有问题 | [mobile/src/bots/tools/bot-tool-operations.ts:49](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/tools/bot-tool-operations.ts#L49) |
| `bots.tools.remove` | 移除 Bot 工具 | [mobile/src/bots/tools/bot-tool-operations.ts:160](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/tools/bot-tool-operations.ts#L160) |
| `bots.tools.setHostMcpServers` | 选择 Bot 可以使用的主机 MCP 服务 | [mobile/src/bots/tools/bot-tool-operations.ts:71](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/tools/bot-tool-operations.ts#L71) |
| `bots.tools.signIn.cancel` | 取消 Bot 工具登录 | [mobile/src/bots/tools/bot-tool-operations.ts:230](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/tools/bot-tool-operations.ts#L230) |
| `bots.tools.signIn.finish` | 提交 Bot 工具的一次登录尝试 | [mobile/src/bots/tools/bot-tool-operations.ts:225](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/tools/bot-tool-operations.ts#L225) |
| `bots.tools.signIn.start` | 发起一次 Bot 工具登录 | [mobile/src/bots/tools/bot-tool-operations.ts:223](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/tools/bot-tool-operations.ts#L223) |
| `bots.tools.signIn.wait` | 等待 Bot 工具登录的结果 | [mobile/src/bots/tools/bot-tool-operations.ts:224](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/tools/bot-tool-operations.ts#L224) |
| `bots.tools.signInStatus` | 查看 Bot 工具当前登录状态 | [mobile/src/bots/tools/bot-tool-operations.ts:291](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/tools/bot-tool-operations.ts#L291) |
| `bots.tools.update` | 修改 Bot 工具设置 | [mobile/src/bots/tools/bot-tool-operations.ts:150](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/tools/bot-tool-operations.ts#L150) |
| `bots.upNext.seen` | 把待关注的 Bot 内容标为已看 | [mobile/src/bots/bot-up-next-operations.ts:39](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-up-next-operations.ts#L39) |
| `bots.upNext.unseen` | 把待关注的 Bot 内容重新标为未看 | [mobile/src/bots/host-bots-operations.ts:178](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/host-bots-operations.ts#L178) |
| `bots.update` | 保存 Bot 的名称、身份或其他设置 | [mobile/src/bots/bot-sheet-operations.ts:19](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-sheet-operations.ts#L19) |

#### 主机浏览器（21 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `browser.back` | 后退到上一页 | [mobile/src/browser/page-interaction/mobile-browser-command-operations.ts:45](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/browser/page-interaction/mobile-browser-command-operations.ts#L45) |
| `browser.certificate.proceed` | 在主机浏览器里确认继续访问该证书异常页面 | [mobile/src/browser/page-interaction/mobile-browser-command-operations.ts:76](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/browser/page-interaction/mobile-browser-command-operations.ts#L76) |
| `browser.dialogAccept` | 确认网页弹窗并可提交输入 | [mobile/src/browser/page-interaction/mobile-browser-command-operations.ts:61](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/browser/page-interaction/mobile-browser-command-operations.ts#L61) |
| `browser.dialogDismiss` | 关闭或拒绝网页弹窗 | [mobile/src/browser/page-interaction/mobile-browser-command-operations.ts:65](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/browser/page-interaction/mobile-browser-command-operations.ts#L65) |
| `browser.forward` | 前进到下一页 | [mobile/src/browser/page-interaction/mobile-browser-command-operations.ts:46](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/browser/page-interaction/mobile-browser-command-operations.ts#L46) |
| `browser.goto` | 让主机浏览器访问输入的地址 | [mobile/src/browser/page-interaction/mobile-browser-command-operations.ts:42](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/browser/page-interaction/mobile-browser-command-operations.ts#L42) |
| `browser.keyboardInsertText` | 向主机网页输入文本 | [mobile/src/browser/page-interaction/mobile-browser-command-operations.ts:56](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/browser/page-interaction/mobile-browser-command-operations.ts#L56) |
| `browser.keypress` | 在网页发送按键或组合键 | [mobile/src/browser/page-interaction/mobile-browser-command-operations.ts:58](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/browser/page-interaction/mobile-browser-command-operations.ts#L58) |
| `browser.mouseClick` | 向网页坐标发送单次点击 | [mobile/src/browser/page-interaction/mobile-browser-command-operations.ts:49](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/browser/page-interaction/mobile-browser-command-operations.ts#L49) |
| `browser.mouseDown` | 通知主机鼠标按下 | [mobile/src/browser/page-interaction/mobile-browser-command-operations.ts:51](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/browser/page-interaction/mobile-browser-command-operations.ts#L51) |
| `browser.mouseMove` | 把鼠标移动到对应网页位置 | [mobile/src/browser/page-interaction/mobile-browser-command-operations.ts:50](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/browser/page-interaction/mobile-browser-command-operations.ts#L50) |
| `browser.mouseUp` | 通知主机鼠标抬起，完成点击或拖动 | [mobile/src/browser/page-interaction/mobile-browser-command-operations.ts:52](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/browser/page-interaction/mobile-browser-command-operations.ts#L52) |
| `browser.mouseWheel` | 滚动主机网页 | [mobile/src/browser/page-interaction/mobile-browser-command-operations.ts:53](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/browser/page-interaction/mobile-browser-command-operations.ts#L53) |
| `browser.pagePromptAnswer` | 回答主机网页权限、登录或外部应用提示 | [mobile/src/browser/page-interaction/mobile-browser-command-operations.ts:70](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/browser/page-interaction/mobile-browser-command-operations.ts#L70) |
| `browser.profileList` | 列出主机浏览器可选的用户配置 | [mobile/src/browser/tab-navigation/mobile-session-browser-operations.ts:22](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/browser/tab-navigation/mobile-session-browser-operations.ts#L22) |
| `browser.reload` | 刷新当前网页 | [mobile/src/browser/page-interaction/mobile-browser-command-operations.ts:47](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/browser/page-interaction/mobile-browser-command-operations.ts#L47) |
| `browser.screencast` | 订阅主机当前页面画面和状态 | [mobile/src/browser/screencast/use-mobile-browser-stream.ts:232](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/browser/screencast/use-mobile-browser-stream.ts#L232) |
| `browser.screencast.ack` | 确认已收到画面帧，让主机控制发送速度 | [mobile/src/browser/screencast/browser-screencast-ack-scheduler.ts:37](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/browser/screencast/browser-screencast-ack-scheduler.ts#L37) |
| `browser.screencast.unsubscribe` | 退出网页时释放画面订阅 | [mobile/src/transport/rpc/rpc-client-stream-registry.ts:205](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/transport/rpc/rpc-client-stream-registry.ts#L205) |
| `browser.stop` | 停止当前网页加载 | [mobile/src/browser/page-interaction/mobile-browser-command-operations.ts:48](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/browser/page-interaction/mobile-browser-command-operations.ts#L48) |
| `browser.tabCreate` | 新建一个由主机打开的网页标签 | [mobile/src/browser/tab-navigation/mobile-session-browser-operations.ts:11](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/browser/tab-navigation/mobile-session-browser-operations.ts#L11) |

#### 给终端粘贴图片（5 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `clipboard.abortImageUpload` | 取消给主机终端粘贴图片的上传 | [mobile/src/files/attachments/mobile-clipboard-image-operations.ts:56](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/attachments/mobile-clipboard-image-operations.ts#L56) |
| `clipboard.appendImageUploadChunk` | 分块送出剪贴板图片 | [mobile/src/files/attachments/mobile-clipboard-image-operations.ts:25](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/attachments/mobile-clipboard-image-operations.ts#L25) |
| `clipboard.commitImageUpload` | 完成图片上传，取得主机临时路径 | [mobile/src/files/attachments/mobile-clipboard-image-operations.ts:35](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/attachments/mobile-clipboard-image-operations.ts#L35) |
| `clipboard.saveImageAsTempFile` | 旧协议或小图一次性保存为主机临时文件 | [mobile/src/files/attachments/mobile-clipboard-image-operations.ts:45](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/attachments/mobile-clipboard-image-operations.ts#L45) |
| `clipboard.startImageUpload` | 开始将剪贴板图片上传到主机 | [mobile/src/files/attachments/mobile-clipboard-image-operations.ts:15](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/attachments/mobile-clipboard-image-operations.ts#L15) |

#### 连接器镜像（3 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `connector.slackMirror.post` | 处理 Bot 向 Slack 镜像线程发帖后的重试或清理 | [mobile/src/session/native-chat/slack-mirror/mobile-slack-mirror-operations.ts:87](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/slack-mirror/mobile-slack-mirror-operations.ts#L87) |
| `connector.slackMirror.set` | 为某个 Bot 对话配置 Slack 线程镜像 | [mobile/src/session/native-chat/slack-mirror/mobile-slack-mirror-operations.ts:77](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/slack-mirror/mobile-slack-mirror-operations.ts#L77) |
| `connector.slackMirror.status` | 查看会话的 Slack 镜像状态 | [mobile/src/session/native-chat/slack-mirror/mobile-slack-mirror-operations.ts:97](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/slack-mirror/mobile-slack-mirror-operations.ts#L97) |

#### 工作区文件（27 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `files.browseServerDir` | 浏览主机可选的目录 | [mobile/src/host-folders/host-directory-read.ts:10](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-folders/host-directory-read.ts#L10) |
| `files.copy` | 复制主机工作区内的文件 | [mobile/src/files/explorer/mobile-file-explorer-mutation-operations.ts:40](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/explorer/mobile-file-explorer-mutation-operations.ts#L40) |
| `files.createDir` | 新建目录 | [mobile/src/files/explorer/mobile-file-explorer-mutation-operations.ts:20](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/explorer/mobile-file-explorer-mutation-operations.ts#L20) |
| `files.createFile` | 新建空文件 | [mobile/src/files/explorer/mobile-file-explorer-mutation-operations.ts:10](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/explorer/mobile-file-explorer-mutation-operations.ts#L10) |
| `files.delete` | 删除选中的文件或目录 | [mobile/src/files/explorer/mobile-file-explorer-mutation-operations.ts:50](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/explorer/mobile-file-explorer-mutation-operations.ts#L50) |
| `files.list` | 列出工作区文件候选 | [mobile/src/files/explorer/mobile-file-explorer-operations.ts:47](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/explorer/mobile-file-explorer-operations.ts#L47) |
| `files.open` | 打开文件标签并可定位行 | [mobile/src/files/session-documents/mobile-file-tap-operations.ts:9](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/session-documents/mobile-file-tap-operations.ts#L9) |
| `files.openDiff` | 打开该文件的差异视图标签 | [mobile/src/files/session-documents/mobile-source-file-open-operations.ts:11](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/session-documents/mobile-source-file-open-operations.ts#L11) |
| `files.pathsExist` | 验证待引用的主机路径是否存在 | [mobile/src/files/explorer/mobile-file-explorer-mutation-operations.ts:61](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/explorer/mobile-file-explorer-mutation-operations.ts#L61) |
| `files.read` | 读取可预览的文件内容 | [mobile/src/files/preview/mobile-file-preview-operations.ts:16](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/preview/mobile-file-preview-operations.ts#L16) |
| `files.readChatImage` | 读取聊天提及或附带的图片 | [mobile/src/session/native-chat/visual/mobile-native-chat-image-preview.ts:33](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/visual/mobile-native-chat-image-preview.ts#L33) |
| `files.readChunk` | 分块取回大文件数据 | [mobile/src/files/media/mobile-file-media-download.ts:33](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/media/mobile-file-media-download.ts#L33) |
| `files.readDir` | 列出某个目录下的内容 | [mobile/src/files/explorer/mobile-file-explorer-operations.ts:25](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/explorer/mobile-file-explorer-operations.ts#L25) |
| `files.readPreview` | 读取文件预览的数据与类型 | [mobile/src/files/preview/mobile-file-preview-operations.ts:26](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/preview/mobile-file-preview-operations.ts#L26) |
| `files.readTerminalArtifact` | 读取终端产物 | [mobile/src/files/preview/mobile-file-preview-operations.ts:36](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/preview/mobile-file-preview-operations.ts#L36) |
| `files.readTerminalArtifactPreview` | 获取终端产物的预览 | [mobile/src/files/preview/mobile-file-preview-operations.ts:46](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/preview/mobile-file-preview-operations.ts#L46) |
| `files.rename` | 重命名或移动文件 | [mobile/src/files/explorer/mobile-file-explorer-mutation-operations.ts:30](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/explorer/mobile-file-explorer-mutation-operations.ts#L30) |
| `files.resolveTerminalPath` | 解析终端输出中的链接或相对路径 | [mobile/src/files/preview/mobile-file-preview-operations.ts:78](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/preview/mobile-file-preview-operations.ts#L78) |
| `files.saveAbort` | 取消正在上传的文件并回收暂存 | [mobile/src/files/explorer/mobile-file-explorer-upload.ts:62](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/explorer/mobile-file-explorer-upload.ts#L62) |
| `files.saveChunk` | 追加一块待保存或上传的文件内容 | [mobile/src/files/explorer/mobile-file-explorer-upload.ts:41](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/explorer/mobile-file-explorer-upload.ts#L41) |
| `files.search` | 搜索工作区文件内容 | [mobile/src/files/explorer/file-content-search-operations.ts:35](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/explorer/file-content-search-operations.ts#L35) |
| `files.searchPaths` | 按名称或路径查找文件候选 | [mobile/src/files/explorer/native-chat-file-search-operations.ts:9](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/explorer/native-chat-file-search-operations.ts#L9) |
| `files.stat` | 查询文件类型大小等属性 | [mobile/src/files/explorer/mobile-file-explorer-mutation-operations.ts:75](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/explorer/mobile-file-explorer-mutation-operations.ts#L75) |
| `files.uploadBegin` | 在目标目录开启分块上传 | [mobile/src/files/explorer/mobile-file-explorer-upload.ts:31](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/explorer/mobile-file-explorer-upload.ts#L31) |
| `files.uploadCommit` | 提交上传并把内容落到目标文件 | [mobile/src/files/explorer/mobile-file-explorer-upload.ts:51](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/explorer/mobile-file-explorer-upload.ts#L51) |
| `files.writeIfUnchanged` | 仅在文件版本未变时保存编辑 | [mobile/src/files/preview/mobile-file-preview-operations.ts:67](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/preview/mobile-file-preview-operations.ts#L67) |
| `files.writeTerminalArtifact` | 保存终端产物的编辑 | [mobile/src/files/preview/mobile-file-preview-operations.ts:56](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/preview/mobile-file-preview-operations.ts#L56) |

#### 文件夹工作区（3 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `folderWorkspace.create` | 新建直接指向文件夹的工作区 | [mobile/src/new-workspace/creation/group-workspace-create.ts:18](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/new-workspace/creation/group-workspace-create.ts#L18) |
| `folderWorkspace.delete` | 移除文件夹工作区 | [mobile/src/host-screen/host-screen-operations.ts:136](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/host-screen-operations.ts#L136) |
| `folderWorkspace.list` | 查看主机上的文件夹工作区 | [mobile/src/agent-history/mobile-agent-history-operations.ts:69](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/agent-history/mobile-agent-history-operations.ts#L69) |

#### Git（33 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `git.abortMerge` | 终止正在进行的合并 | [mobile/src/source-control/conflicts/use-mobile-conflict-runners.ts:43](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/conflicts/use-mobile-conflict-runners.ts#L43) |
| `git.abortRebase` | 终止正在进行的变基 | [mobile/src/source-control/conflicts/use-mobile-conflict-runners.ts:43](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/conflicts/use-mobile-conflict-runners.ts#L43) |
| `git.atRiskLocalFiles` | 检查切分支等动作可能影响的本地文件 | [mobile/src/host-screen/workspace-actions/workspace-delete-loss.ts:22](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/workspace-actions/workspace-delete-loss.ts#L22) |
| `git.branchCompare` | 读取两条分支的文件变化摘要 | [mobile/src/source-control/git/mobile-git-read-operations.ts:64](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/git/mobile-git-read-operations.ts#L64) |
| `git.branchDiff` | 查看指定文件在两条分支间的差异 | [mobile/src/source-control/review/diff-loading/mobile-diff-review-operations.ts:79](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/diff-loading/mobile-diff-review-operations.ts#L79) |
| `git.bulkStage` | 批量暂存改动 | [mobile/src/source-control/git/mobile-git-mutation-operations.ts:58](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/git/mobile-git-mutation-operations.ts#L58) |
| `git.bulkUnstage` | 批量取消暂存 | [mobile/src/source-control/review/diff-actions/mobile-diff-review-git-operations.ts:21](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/diff-actions/mobile-diff-review-git-operations.ts#L21) |
| `git.cancelGenerateCommitMessage` | 取消生成提交说明 | [mobile/src/source-control/git/mobile-git-mutation-operations.ts:124](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/git/mobile-git-mutation-operations.ts#L124) |
| `git.cancelGeneratePullRequestFields` | 取消生成 PR 标题或正文 | [mobile/src/source-control/git/mobile-git-mutation-operations.ts:188](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/git/mobile-git-mutation-operations.ts#L188) |
| `git.checkIgnored` | 检查文件是否被 Git 忽略 | [mobile/src/files/explorer/use-mobile-file-explorer-decorations.ts:43](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/explorer/use-mobile-file-explorer-decorations.ts#L43) |
| `git.checkout` | 切换分支 | [mobile/src/source-control/workflows/use-mobile-source-control-runners.ts:285](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/workflows/use-mobile-source-control-runners.ts#L285) |
| `git.commit` | 提交已暂存改动 | [mobile/src/source-control/git/mobile-git-mutation-operations.ts:25](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/git/mobile-git-mutation-operations.ts#L25) |
| `git.commitCompare` | 读取某次提交的改动文件索引 | [mobile/src/source-control/git/mobile-git-read-operations.ts:54](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/git/mobile-git-read-operations.ts#L54) |
| `git.commitDiff` | 读取指定提交里的单文件差异 | [mobile/src/source-control/review/diff-loading/mobile-diff-review-operations.ts:89](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/diff-loading/mobile-diff-review-operations.ts#L89) |
| `git.completeMerge` | 完成冲突已解决的合并 | [mobile/src/source-control/conflicts/use-mobile-conflict-runners.ts:70](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/conflicts/use-mobile-conflict-runners.ts#L70) |
| `git.diff` | 打开当前改动的单文件差异 | [mobile/src/files/session-documents/mobile-file-tab-doc-operations.ts:21](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/session-documents/mobile-file-tab-doc-operations.ts#L21) |
| `git.discard` | 丢弃选定文件的本地改动 | [mobile/src/source-control/review/diff-actions/mobile-diff-review-git-operations.ts:22](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/diff-actions/mobile-diff-review-git-operations.ts#L22) |
| `git.discoverCommitMessageModels` | 查可用于生成提交文案的模型 | [mobile/src/session/native-chat/input/session-options/use-mobile-native-chat-model-discovery.ts:33](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/session-options/use-mobile-native-chat-model-discovery.ts#L33) |
| `git.fastForward` | 快进分支 | [mobile/src/source-control/git/mobile-git-mutation-operations.ts:48](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/git/mobile-git-mutation-operations.ts#L48) |
| `git.fetch` | 抓取远端分支更新 | [mobile/src/source-control/workflows/use-mobile-source-control-action-sheet.ts:65](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/workflows/use-mobile-source-control-action-sheet.ts#L65) |
| `git.generateCommitMessage` | 生成提交说明草稿 | [mobile/src/source-control/git/mobile-git-mutation-operations.ts:114](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/git/mobile-git-mutation-operations.ts#L114) |
| `git.generatePullRequestFields` | 生成 PR 标题和描述草稿 | [mobile/src/source-control/git/mobile-git-mutation-operations.ts:178](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/git/mobile-git-mutation-operations.ts#L178) |
| `git.history` | 查看提交记录 | [mobile/src/source-control/git/mobile-git-read-operations.ts:44](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/git/mobile-git-read-operations.ts#L44) |
| `git.localBranches` | 列出本地分支 | [mobile/src/source-control/workflows/use-mobile-source-control-runners.ts:238](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/workflows/use-mobile-source-control-runners.ts#L238) |
| `git.pull` | 拉取远端改动 | [mobile/src/source-control/workflows/mobile-source-control-primary-action.ts:280](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/workflows/mobile-source-control-primary-action.ts#L280) |
| `git.push` | 推送本地提交 | [mobile/src/source-control/git/mobile-git-mutation-operations.ts:38](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/git/mobile-git-mutation-operations.ts#L38) |
| `git.rebaseFromBase` | 把当前分支变基到选定基线 | [mobile/src/source-control/workflows/use-mobile-source-control-action-sheet-runners.ts:80](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/workflows/use-mobile-source-control-action-sheet-runners.ts#L80) |
| `git.remoteCommitUrl` | 生成提交在代码托管站的链接 | [mobile/src/source-control/git/mobile-git-read-operations.ts:75](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/git/mobile-git-read-operations.ts#L75) |
| `git.resolveConflict` | 选择冲突解决方案 | [mobile/src/source-control/conflicts/use-mobile-conflict-runners.ts:58](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/conflicts/use-mobile-conflict-runners.ts#L58) |
| `git.stage` | 暂存单个文件 | [mobile/src/source-control/review/diff-actions/mobile-diff-review-git-operations.ts:19](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/diff-actions/mobile-diff-review-git-operations.ts#L19) |
| `git.status` | 读取工作区 Git 状态和改动列表 | [mobile/src/source-control/git/mobile-git-read-operations.ts:17](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/git/mobile-git-read-operations.ts#L17) |
| `git.unstage` | 取消暂存单个文件 | [mobile/src/source-control/review/diff-actions/mobile-diff-review-git-operations.ts:20](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/diff-actions/mobile-diff-review-git-operations.ts#L20) |
| `git.upstreamStatus` | 读取上游跟踪关系与领先落后状态 | [mobile/src/source-control/git/use-mobile-git-requests.ts:82](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/git/use-mobile-git-requests.ts#L82) |

#### GitHub、PR 与 Projects（47 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `github.addIssueComment` | 给 GitHub Issue 添加评论 | [mobile/src/tasks/item-detail/mobile-task-item-comment-operations.ts:16](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-comment-operations.ts#L16) |
| `github.addPRReviewComment` | 在 PR 的代码行旁发表评论 | [mobile/src/tasks/item-detail/mobile-task-item-comment-operations.ts:26](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-comment-operations.ts#L26) |
| `github.addPRReviewCommentReply` | 回复已有 PR 审查评论 | [mobile/src/tasks/item-detail/mobile-task-item-comment-operations.ts:36](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-comment-operations.ts#L36) |
| `github.countWorkItems` | 统计 GitHub 任务总数供列表筛选 | [mobile/src/tasks/task-list/mobile-task-list-operations.ts:39](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/task-list/mobile-task-list-operations.ts#L39) |
| `github.createIssue` | 新建 GitHub Issue | [mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts:21](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts#L21) |
| `github.listAssignableUsers` | 列出可分配的 GitHub 用户 | [mobile/src/source-control/review/github-operations/github-pr-read-operations.ts:89](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/github-operations/github-pr-read-operations.ts#L89) |
| `github.listLabels` | 列出仓库标签 | [mobile/src/tasks/item-detail/mobile-task-item-detail-operations.ts:59](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-detail-operations.ts#L59) |
| `github.listWorkItems` | 读取仓库的 Issue 或 PR 列表 | [mobile/src/tasks/providers/mobile-task-source-search-operations.ts:17](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/providers/mobile-task-source-search-operations.ts#L17) |
| `github.markPRDraft` | 将 PR 改回草稿 | [mobile/src/source-control/review/github-operations/github-pr-mutation-operations.ts:57](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/github-operations/github-pr-mutation-operations.ts#L57) |
| `github.markPRReadyForReview` | 将草稿 PR 标为可评审 | [mobile/src/source-control/review/github-operations/github-pr-mutation-operations.ts:52](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/github-operations/github-pr-mutation-operations.ts#L52) |
| `github.mergePR` | 合并 PR | [mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts:171](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts#L171) |
| `github.prCheckDetails` | 打开某项检查的详情 | [mobile/src/source-control/review/github-operations/github-pr-read-operations.ts:79](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/github-operations/github-pr-read-operations.ts#L79) |
| `github.prChecks` | 查看 PR 的检查状态 | [mobile/src/source-control/review/github-operations/github-pr-read-operations.ts:69](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/github-operations/github-pr-read-operations.ts#L69) |
| `github.prComments` | 读取 PR 评论和审查线程 | [mobile/src/source-control/review/github-operations/github-pr-read-operations.ts:100](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/github-operations/github-pr-read-operations.ts#L100) |
| `github.prFileContents` | 读取 PR 文件用于差异查看 | [mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts:151](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts#L151) |
| `github.prForBranch` | 找当前分支关联的 PR | [mobile/src/source-control/review/github-operations/github-pr-read-operations.ts:49](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/github-operations/github-pr-read-operations.ts#L49) |
| `github.project.addIssueCommentBySlug` | 给 GitHub Project 中的 Issue 添加评论 | [mobile/src/tasks/project-board/mobile-task-project-board-operations.ts:155](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/project-board/mobile-task-project-board-operations.ts#L155) |
| `github.project.clearItemField` | 清空看板某项的字段 | [mobile/src/tasks/project-board/mobile-task-project-board-operations.ts:145](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/project-board/mobile-task-project-board-operations.ts#L145) |
| `github.project.deleteIssueCommentBySlug` | 删除看板 Issue 的评论 | [mobile/src/tasks/project-board/mobile-task-project-board-operations.ts:175](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/project-board/mobile-task-project-board-operations.ts#L175) |
| `github.project.listAccessible` | 列出可访问的 GitHub Projects | [mobile/src/tasks/project-board/mobile-task-project-board-operations.ts:24](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/project-board/mobile-task-project-board-operations.ts#L24) |
| `github.project.listAssignableUsersBySlug` | 列出可给看板 Issue 分配的用户 | [mobile/src/tasks/project-board/mobile-task-project-board-operations.ts:84](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/project-board/mobile-task-project-board-operations.ts#L84) |
| `github.project.listIssueTypesBySlug` | 列出看板可用的 Issue 类型 | [mobile/src/tasks/project-board/mobile-task-project-board-operations.ts:94](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/project-board/mobile-task-project-board-operations.ts#L94) |
| `github.project.listLabelsBySlug` | 列出看板可用的标签 | [mobile/src/tasks/project-board/mobile-task-project-board-operations.ts:74](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/project-board/mobile-task-project-board-operations.ts#L74) |
| `github.project.listViews` | 列出看板视图 | [mobile/src/tasks/project-board/mobile-task-project-board-operations.ts:34](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/project-board/mobile-task-project-board-operations.ts#L34) |
| `github.project.resolveRef` | 把看板地址解析成可查询的标识 | [mobile/src/tasks/project-board/mobile-task-project-board-operations.ts:54](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/project-board/mobile-task-project-board-operations.ts#L54) |
| `github.project.updateIssueBySlug` | 修改看板中的 Issue | [mobile/src/tasks/project-board/mobile-task-project-board-operations.ts:105](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/project-board/mobile-task-project-board-operations.ts#L105) |
| `github.project.updateIssueCommentBySlug` | 编辑看板 Issue 的评论 | [mobile/src/tasks/project-board/mobile-task-project-board-operations.ts:165](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/project-board/mobile-task-project-board-operations.ts#L165) |
| `github.project.updateIssueTypeBySlug` | 修改看板 Issue 类型 | [mobile/src/tasks/project-board/mobile-task-project-board-operations.ts:125](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/project-board/mobile-task-project-board-operations.ts#L125) |
| `github.project.updateItemField` | 写入看板状态或其他自定义字段 | [mobile/src/tasks/project-board/mobile-task-project-board-operations.ts:135](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/project-board/mobile-task-project-board-operations.ts#L135) |
| `github.project.updatePullRequestBySlug` | 修改看板中的 PR | [mobile/src/tasks/project-board/mobile-task-project-board-operations.ts:115](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/project-board/mobile-task-project-board-operations.ts#L115) |
| `github.project.viewTable` | 加载按视图筛选的看板表格 | [mobile/src/tasks/project-board/mobile-task-project-board-operations.ts:44](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/project-board/mobile-task-project-board-operations.ts#L44) |
| `github.project.workItemDetailsBySlug` | 打开看板中的 Issue 或 PR 详情 | [mobile/src/tasks/project-board/mobile-task-project-board-operations.ts:64](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/project-board/mobile-task-project-board-operations.ts#L64) |
| `github.removePRReviewers` | 移除 PR 审查人 | [mobile/src/source-control/review/github-operations/github-pr-mutation-operations.ts:67](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/github-operations/github-pr-mutation-operations.ts#L67) |
| `github.repoIssueSource` | 识别仓库的 Issues 来源 | [mobile/src/session/native-chat/links/use-mobile-native-chat-markdown-links.ts:186](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/links/use-mobile-native-chat-markdown-links.ts#L186) |
| `github.repoSlug` | 解析 GitHub 仓库的 owner/repo | [mobile/src/source-control/review/github-operations/github-pr-read-operations.ts:22](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/github-operations/github-pr-read-operations.ts#L22) |
| `github.requestPRReviewers` | 邀请 PR 审查人 | [mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts:121](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts#L121) |
| `github.rerunPRChecks` | 重跑 PR 检查 | [mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts:141](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts#L141) |
| `github.resolveReviewThread` | 解决或重新打开 PR 审查线程 | [mobile/src/source-control/review/github-operations/github-pr-mutation-operations.ts:114](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/github-operations/github-pr-mutation-operations.ts#L114) |
| `github.setPRAutoMerge` | 启用或取消自动合并 | [mobile/src/source-control/review/github-operations/github-pr-mutation-operations.ts:42](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/github-operations/github-pr-mutation-operations.ts#L42) |
| `github.setPRFileViewed` | 标记 PR 文件已查看或撤销 | [mobile/src/source-control/review/github-operations/github-pr-mutation-operations.ts:125](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/github-operations/github-pr-mutation-operations.ts#L125) |
| `github.updateIssue` | 编辑 Issue 的标题、状态等 | [mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts:51](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts#L51) |
| `github.updatePR` | 更新 PR 的可编辑字段 | [mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts:61](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts#L61) |
| `github.updatePRState` | 关闭或重新打开 PR | [mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts:71](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts#L71) |
| `github.updatePRTitle` | 单独修改 PR 标题 | [mobile/src/source-control/review/github-operations/github-pr-mutation-operations.ts:104](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/github-operations/github-pr-mutation-operations.ts#L104) |
| `github.workItem` | 读取当前仓库工作项摘要 | [mobile/src/tasks/providers/mobile-task-source-search-operations.ts:71](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/providers/mobile-task-source-search-operations.ts#L71) |
| `github.workItemByOwnerRepo` | 按属主和仓库读取指定工作项 | [mobile/src/tasks/providers/mobile-task-source-search-operations.ts:92](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/providers/mobile-task-source-search-operations.ts#L92) |
| `github.workItemDetails` | 加载 GitHub Issue 或 PR 的详细信息 | [mobile/src/source-control/review/github-operations/github-pr-read-operations.ts:59](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/github-operations/github-pr-read-operations.ts#L59) |

#### GitLab 与 MR（11 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `gitlab.addIssueComment` | 给 GitLab Issue 添加评论 | [mobile/src/tasks/item-detail/mobile-task-item-comment-operations.ts:46](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-comment-operations.ts#L46) |
| `gitlab.addMRComment` | 给合并请求添加评论 | [mobile/src/tasks/item-detail/mobile-task-item-comment-operations.ts:56](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-comment-operations.ts#L56) |
| `gitlab.createIssue` | 新建 GitLab Issue | [mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts:31](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts#L31) |
| `gitlab.listWorkItems` | 列出 GitLab 项目的 Issue 和合并请求 | [mobile/src/tasks/providers/mobile-task-source-search-operations.ts:27](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/providers/mobile-task-source-search-operations.ts#L27) |
| `gitlab.mergeMR` | 合并 GitLab MR | [mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts:181](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts#L181) |
| `gitlab.todos` | 读取 GitLab 待办事项 | [mobile/src/tasks/task-list/mobile-task-list-operations.ts:49](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/task-list/mobile-task-list-operations.ts#L49) |
| `gitlab.updateIssue` | 编辑 GitLab Issue | [mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts:81](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts#L81) |
| `gitlab.updateMR` | 修改 GitLab MR 字段 | [mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts:91](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts#L91) |
| `gitlab.updateMRState` | 关闭或重开 GitLab MR | [mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts:101](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts#L101) |
| `gitlab.workItemByPath` | 按 GitLab 项目路径读取指定工作项 | [mobile/src/tasks/providers/mobile-task-source-search-operations.ts:102](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/providers/mobile-task-source-search-operations.ts#L102) |
| `gitlab.workItemDetails` | 读取 GitLab 工作项详情 | [mobile/src/tasks/item-detail/mobile-task-item-detail-operations.ts:27](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-detail-operations.ts#L27) |

#### Google 账户（10 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `google.bot.set` | 为某个 Bot 指定 Google 账户 | [mobile/src/bots/connectors/bot-connector-account-operations.ts:84](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-connector-account-operations.ts#L84) |
| `google.client.export` | 导出用于迁移的 Google 客户端配置 | [mobile/src/bots/connectors/bot-connector-account-operations.ts:94](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-connector-account-operations.ts#L94) |
| `google.client.import` | 导入 Google OAuth 客户端配置 | [mobile/src/bots/connectors/bot-connector-account-operations.ts:90](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-connector-account-operations.ts#L90) |
| `google.default.set` | 设置默认 Google 账户 | [mobile/src/bots/connectors/bot-connector-account-operations.ts:97](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-connector-account-operations.ts#L97) |
| `google.disconnect` | 解除 Google 账户连接 | [mobile/src/bots/connectors/bot-connector-account-operations.ts:98](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-connector-account-operations.ts#L98) |
| `google.finishSignIn` | 确认并完成 Google 授权 | [mobile/src/bots/connectors/bot-connector-account-operations.ts:114](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-connector-account-operations.ts#L114) |
| `google.signIn.cancel` | 取消 Google 登录尝试 | [mobile/src/bots/connectors/bot-connector-account-operations.ts:112](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-connector-account-operations.ts#L112) |
| `google.signIn.start` | 开始 Google 登录 | [mobile/src/bots/connectors/bot-connector-account-operations.ts:110](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-connector-account-operations.ts#L110) |
| `google.signIn.wait` | 等待 Google 授权结果 | [mobile/src/bots/connectors/bot-connector-account-operations.ts:111](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/connectors/bot-connector-account-operations.ts#L111) |
| `google.status` | 读取主机的 Google 连接状态 | [mobile/src/session/native-chat/transcript/bot-cards/mobile-bot-card-operations.ts:109](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/bot-cards/mobile-bot-card-operations.ts#L109) |

#### 主机平台（1 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `host.platform` | 获取主机系统类型以选择对应路径、键位与操作 | [mobile/src/host-screen/host-screen-operations.ts:39](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/host-screen-operations.ts#L39) |

#### 托管评审（3 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `hostedReview.create` | 为当前分支创建对应托管平台的 PR 或 MR | [mobile/src/source-control/review/creation/mobile-hosted-review-operations.ts:45](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/creation/mobile-hosted-review-operations.ts#L45) |
| `hostedReview.forBranch` | 查看当前分支已有的 PR 或 MR | [mobile/src/source-control/review/github-operations/github-pr-read-operations.ts:32](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/github-operations/github-pr-read-operations.ts#L32) |
| `hostedReview.getCreationEligibility` | 检查当前分支能否提交托管评审 | [mobile/src/source-control/review/creation/mobile-hosted-review-operations.ts:34](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/creation/mobile-hosted-review-operations.ts#L34) |

#### Jira 工单（6 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `jira.connect` | 连接 Jira | [mobile/src/tasks/providers/jira/mobile-jira-operations.ts:18](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/providers/jira/mobile-jira-operations.ts#L18) |
| `jira.getIssue` | 打开 Jira 工单 | [mobile/src/tasks/providers/jira/mobile-jira-operations.ts:72](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/providers/jira/mobile-jira-operations.ts#L72) |
| `jira.issueComments` | 读 Jira 工单评论 | [mobile/src/tasks/providers/jira/mobile-jira-operations.ts:82](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/providers/jira/mobile-jira-operations.ts#L82) |
| `jira.listIssues` | 加载 Jira 工单列表 | [mobile/src/tasks/providers/jira/mobile-jira-operations.ts:52](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/providers/jira/mobile-jira-operations.ts#L52) |
| `jira.searchIssues` | 搜索 Jira 工单 | [mobile/src/tasks/providers/jira/mobile-jira-operations.ts:62](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/providers/jira/mobile-jira-operations.ts#L62) |
| `jira.status` | 检查 Jira 连接配置 | [mobile/src/tasks/providers/jira/mobile-jira-operations.ts:30](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/providers/jira/mobile-jira-operations.ts#L30) |

#### Linear 工单（12 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `linear.addIssueComment` | 给 Linear 工单添加评论 | [mobile/src/tasks/item-detail/mobile-task-item-comment-operations.ts:66](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-comment-operations.ts#L66) |
| `linear.connect` | 连接 Linear 账户 | [mobile/src/tasks/task-list/mobile-task-list-operations.ts:60](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/task-list/mobile-task-list-operations.ts#L60) |
| `linear.createIssue` | 新建 Linear 工单 | [mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts:41](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts#L41) |
| `linear.getIssue` | 打开 Linear 工单详情 | [mobile/src/tasks/item-detail/mobile-task-item-detail-operations.ts:38](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-detail-operations.ts#L38) |
| `linear.issueComments` | 读取 Linear 评论 | [mobile/src/tasks/item-detail/mobile-task-item-detail-operations.ts:49](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-detail-operations.ts#L49) |
| `linear.listIssues` | 加载 Linear 工单列表 | [mobile/src/tasks/providers/mobile-task-source-search-operations.ts:50](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/providers/mobile-task-source-search-operations.ts#L50) |
| `linear.listTeams` | 列出 Linear 团队 | [mobile/src/tasks/item-detail/mobile-task-item-detail-operations.ts:91](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-detail-operations.ts#L91) |
| `linear.searchIssues` | 搜索 Linear 工单 | [mobile/src/tasks/providers/mobile-task-source-search-operations.ts:40](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/providers/mobile-task-source-search-operations.ts#L40) |
| `linear.selectWorkspace` | 选择当前 Linear 工作区 | [mobile/src/tasks/screen-state/mobile-task-runtime-operations.ts:82](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/screen-state/mobile-task-runtime-operations.ts#L82) |
| `linear.status` | 查看 Linear 连接信息 | [mobile/src/tasks/screen-state/mobile-task-runtime-operations.ts:49](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/screen-state/mobile-task-runtime-operations.ts#L49) |
| `linear.teamStates` | 读取团队可用的工单状态 | [mobile/src/tasks/item-detail/mobile-task-item-detail-operations.ts:80](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-detail-operations.ts#L80) |
| `linear.updateIssue` | 更新 Linear 工单字段或状态 | [mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts:111](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/item-detail/mobile-task-item-state-operations.ts#L111) |

#### 远程服务器更新（2 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `managedServer.status` | 查看托管服务器当前版本与更新状态 | [mobile/src/host-screen/identity/updates/host-managed-server-operations.ts:54](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/identity/updates/host-managed-server-operations.ts#L54) |
| `managedServer.update` | 更新托管的远程 Orca 服务 | [mobile/src/host-screen/identity/updates/host-managed-server-operations.ts:64](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/identity/updates/host-managed-server-operations.ts#L64) |

#### 工作区笔记（2 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `markdown.readTab` | 读取笔记标签的 Markdown 正文 | [mobile/src/files/session-documents/mobile-markdown-tab-operations.ts:22](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/session-documents/mobile-markdown-tab-operations.ts#L22) |
| `markdown.saveTab` | 保存笔记标签修改 | [mobile/src/files/session-documents/mobile-markdown-tab-operations.ts:32](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/session-documents/mobile-markdown-tab-operations.ts#L32) |

#### MCP 服务（22 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `mcpServers.add` | 添加自定义 MCP 服务 | [mobile/src/mcp-servers/mcp-server-operations.ts:96](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mcp-servers/mcp-server-operations.ts#L96) |
| `mcpServers.agentFiles.allow` | 授权使用 Agent 配置文件里的 MCP 服务 | [mobile/src/mcp-servers/mcp-server-operations.ts:142](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mcp-servers/mcp-server-operations.ts#L142) |
| `mcpServers.cancelProblems` | 撤销排查 MCP 服务的问题检查 | [mobile/src/mcp-servers/mcp-server-operations.ts:162](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mcp-servers/mcp-server-operations.ts#L162) |
| `mcpServers.copy` | 复制一项 MCP 配置 | [mobile/src/mcp-servers/mcp-server-operations.ts:186](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mcp-servers/mcp-server-operations.ts#L186) |
| `mcpServers.details` | 查看单个 MCP 服务详情 | [mobile/src/mcp-servers/mcp-server-operations.ts:124](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mcp-servers/mcp-server-operations.ts#L124) |
| `mcpServers.discover` | 发现主机和 Agent 配置里可纳管的服务 | [mobile/src/mcp-servers/mcp-server-operations.ts:182](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mcp-servers/mcp-server-operations.ts#L182) |
| `mcpServers.list` | 读取 MCP 服务列表 | [mobile/src/mcp-servers/mcp-server-operations.ts:91](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mcp-servers/mcp-server-operations.ts#L91) |
| `mcpServers.move` | 在配置作用域之间移动 MCP 服务 | [mobile/src/mcp-servers/mcp-server-operations.ts:185](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mcp-servers/mcp-server-operations.ts#L185) |
| `mcpServers.previewPaste` | 预览粘贴的 MCP 配置再决定导入 | [mobile/src/mcp-servers/mcp-server-operations.ts:105](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mcp-servers/mcp-server-operations.ts#L105) |
| `mcpServers.problems` | 列出 MCP 服务的连接或配置问题 | [mobile/src/mcp-servers/mcp-server-operations.ts:147](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mcp-servers/mcp-server-operations.ts#L147) |
| `mcpServers.remove` | 移除 MCP 服务 | [mobile/src/mcp-servers/mcp-server-operations.ts:120](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mcp-servers/mcp-server-operations.ts#L120) |
| `mcpServers.sessions.restart` | 重启相关会话使 MCP 配置生效 | [mobile/src/mcp-servers/mcp-server-operations.ts:200](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mcp-servers/mcp-server-operations.ts#L200) |
| `mcpServers.sessions.stale` | 查看哪些会话还在用旧的 MCP 配置 | [mobile/src/mcp-servers/mcp-server-operations.ts:189](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mcp-servers/mcp-server-operations.ts#L189) |
| `mcpServers.setAgentEnabled` | 选择某个 Agent 是否启用此 MCP 服务 | [mobile/src/mcp-servers/mcp-server-operations.ts:129](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mcp-servers/mcp-server-operations.ts#L129) |
| `mcpServers.setSharedProcess` | 切换 MCP 是否由会话共享进程 | [mobile/src/mcp-servers/mcp-server-operations.ts:137](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mcp-servers/mcp-server-operations.ts#L137) |
| `mcpServers.setWorkspaces` | 限定 MCP 服务在哪些工作区生效 | [mobile/src/mcp-servers/mcp-server-operations.ts:133](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mcp-servers/mcp-server-operations.ts#L133) |
| `mcpServers.signIn.cancel` | 取消 MCP 登录 | [mobile/src/mcp-servers/mcp-server-operations.ts:237](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mcp-servers/mcp-server-operations.ts#L237) |
| `mcpServers.signIn.finish` | 完成 MCP 登录 | [mobile/src/mcp-servers/mcp-server-operations.ts:235](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mcp-servers/mcp-server-operations.ts#L235) |
| `mcpServers.signIn.start` | 开始 MCP 登录 | [mobile/src/mcp-servers/mcp-server-operations.ts:233](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mcp-servers/mcp-server-operations.ts#L233) |
| `mcpServers.signIn.wait` | 等待 MCP 登录 | [mobile/src/mcp-servers/mcp-server-operations.ts:234](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mcp-servers/mcp-server-operations.ts#L234) |
| `mcpServers.signOut` | 注销 MCP 服务的账户 | [mobile/src/mcp-servers/mcp-server-operations.ts:140](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mcp-servers/mcp-server-operations.ts#L140) |
| `mcpServers.update` | 编辑 MCP 服务配置 | [mobile/src/mcp-servers/mcp-server-operations.ts:127](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mcp-servers/mcp-server-operations.ts#L127) |

#### 跨主机目录（3 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `mobileRelay.hosts.list` | 列出经桌面转发可达的远程主机 | [mobile/src/worktree/execution-hosts/server-workspace-operations.ts:48](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/worktree/execution-hosts/server-workspace-operations.ts#L48) |
| `mobileRelay.hosts.worktrees` | 读取这些远程主机的工作区条目 | [mobile/src/worktree/execution-hosts/server-workspace-operations.ts:67](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/worktree/execution-hosts/server-workspace-operations.ts#L67) |
| `mobileRelay.projectSections` | 读取跨主机项目区段和列表组织方式 | [mobile/src/worktree/project-sections/project-sections-operations.ts:19](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/worktree/project-sections/project-sections-operations.ts#L19) |

#### Web Shell 页面分发（5 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `mobileWeb.bundle.brotliRange` | 读取 Brotli 压缩的页面资源分段 | [mobile/src/transport/web-bundle/mobile-web-bundle-operations.ts:50](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/transport/web-bundle/mobile-web-bundle-operations.ts#L50) |
| `mobileWeb.bundle.chunk` | 用逐块方式读取页面资源 | [mobile/src/transport/web-bundle/mobile-web-bundle-operations.ts:32](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/transport/web-bundle/mobile-web-bundle-operations.ts#L32) |
| `mobileWeb.bundle.localeCatalog` | 读取移动页面的本地化文本资源 | [mobile/src/i18n/page-locale-catalog-source.ts:42](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/i18n/page-locale-catalog-source.ts#L42) |
| `mobileWeb.bundle.manifest` | 读取桌面提供的移动页面版本、路由与资源清单 | [mobile/src/transport/web-bundle/mobile-web-bundle-operations.ts:24](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/transport/web-bundle/mobile-web-bundle-operations.ts#L24) |
| `mobileWeb.bundle.range` | 按字节范围读取移动页面资源 | [mobile/src/transport/web-bundle/mobile-web-bundle-operations.ts:41](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/transport/web-bundle/mobile-web-bundle-operations.ts#L41) |

#### 从 PTY 识别的聊天（3 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `nativeChat.readSession` | 读取从终端 Agent 输出识别出的聊天状态 | [mobile/src/session/native-chat/agent-session/mobile-native-chat-page-read-operations.ts:9](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/agent-session/mobile-native-chat-page-read-operations.ts#L9) |
| `nativeChat.subscribe` | 订阅从终端提取的聊天事件 | [mobile/src/session/native-chat/conversation/use-mobile-native-chat-session.ts:165](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/conversation/use-mobile-native-chat-session.ts#L165) |
| `nativeChat.unsubscribe` | 退出时关闭终端聊天事件订阅 | [mobile/src/transport/rpc/rpc-client-terminal-subscription.ts:77](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/transport/rpc/rpc-client-terminal-subscription.ts#L77) |

#### 通知（6 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `notifications.getMissedSince` | 补查离线期间的通知，用于恢复后核对并清理过期提示 | [mobile/src/notifications/dismissal/push-dismissal-operations.ts:9](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/notifications/dismissal/push-dismissal-operations.ts#L9) |
| `notifications.registerPush` | 将手机推送标识登记到主机 | [mobile/src/notifications/push-registration/mobile-push-registration-operations.ts:19](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/notifications/push-registration/mobile-push-registration-operations.ts#L19) |
| `notifications.subscribe` | 在应用在线时接收桌面通知流 | [mobile/src/notifications/mobile-notifications.ts:104](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/notifications/mobile-notifications.ts#L104) |
| `notifications.testPush` | 要求主机发一条测试推送 | [mobile/src/notifications/push-registration/mobile-push-delivery-test-operations.ts:9](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/notifications/push-registration/mobile-push-delivery-test-operations.ts#L9) |
| `notifications.unregisterPush` | 取消当前手机的推送登记 | [mobile/src/notifications/push-registration/mobile-push-registration-operations.ts:29](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/notifications/push-registration/mobile-push-registration-operations.ts#L29) |
| `notifications.unsubscribe` | 退出时关闭桌面通知流 | [mobile/src/transport/rpc/rpc-client-server-subscription.ts:6](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/transport/rpc/rpc-client-server-subscription.ts#L6) |

#### Orca 账户（4 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `orcaAccount.signIn.cancel` | 取消登录 Orca 账户 | [mobile/src/bots/sharing/use-host-orca-sign-in.ts:44](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/sharing/use-host-orca-sign-in.ts#L44) |
| `orcaAccount.signIn.start` | 从手机发起主机上的 Orca 账户登录 | [mobile/src/bots/sharing/use-host-orca-sign-in.ts:39](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/sharing/use-host-orca-sign-in.ts#L39) |
| `orcaAccount.signIn.wait` | 等待主机 Orca 账户授权完成 | [mobile/src/bots/sharing/use-host-orca-sign-in.ts:40](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/sharing/use-host-orca-sign-in.ts#L40) |
| `orcaAccount.status` | 查看主机 Orca 账户登录状态 | [mobile/src/bots/new-bot-host-reads.ts:93](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/new-bot-host-reads.ts#L93) |

#### 会话委派与工作代理（10 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `orchestration.approvalAnswer` | 处理委派任务中的工作代理审批 | [mobile/src/session/native-chat/input/prompts/use-mobile-worker-approvals.ts:55](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/prompts/use-mobile-worker-approvals.ts#L55) |
| `orchestration.partyLocation` | 查询委派协作发生在哪台主机或哪个会话 | [mobile/src/session/native-chat/agent-session/mobile-structured-session-open-rpc.ts:34](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/agent-session/mobile-structured-session-open-rpc.ts#L34) |
| `orchestration.partyOpen` | 打开委派协作会话 | [mobile/src/session/native-chat/agent-session/mobile-structured-session-open-rpc.ts:37](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/agent-session/mobile-structured-session-open-rpc.ts#L37) |
| `orchestration.sessionWorkers` | 查看本会话启动的工作代理 | [mobile/src/session/native-chat/agent-session/mobile-structured-session-open-rpc.ts:69](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/agent-session/mobile-structured-session-open-rpc.ts#L69) |
| `orchestration.workerApprovalsSubscribe` | 接收工作代理的待审批请求 | [mobile/src/session/native-chat/input/prompts/use-mobile-worker-approvals.ts:110](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/prompts/use-mobile-worker-approvals.ts#L110) |
| `orchestration.workerApprovalsUnsubscribe` | 关闭工作代理审批订阅 | [mobile/src/transport/rpc/rpc-client-terminal-subscription.ts:69](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/transport/rpc/rpc-client-terminal-subscription.ts#L69) |
| `orchestration.workerAutoClose` | 设置工作代理完成后是否自动关闭 | [mobile/src/session/tabs/mobile-worker-auto-close.ts:39](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/tabs/mobile-worker-auto-close.ts#L39) |
| `orchestration.workerDockRead` | 读取工作代理列表及当前状态 | [mobile/src/session/native-chat/input/tasks/use-mobile-worker-dock.ts:25](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/tasks/use-mobile-worker-dock.ts#L25) |
| `orchestration.workerDockSubscribe` | 订阅工作代理列表和状态变化 | [mobile/src/session/native-chat/input/tasks/use-mobile-worker-dock.ts:75](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/tasks/use-mobile-worker-dock.ts#L75) |
| `orchestration.workerKeepOpen` | 保留某个工作代理会话以便继续查看 | [mobile/src/session/tabs/mobile-worker-auto-close.ts:49](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/tabs/mobile-worker-auto-close.ts#L49) |

#### 配对服务器请求（4 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `pairedServerAsks.allowances` | 列出允许配对服务器提出哪些请求 | [mobile/src/bots/MobileBotPairedServers.tsx:26](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/MobileBotPairedServers.tsx#L26) |
| `pairedServerAsks.decide` | 对配对服务器提出的请求作出决定 | [mobile/src/session/native-chat/input/prompts/use-mobile-paired-server-asks.ts:51](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/prompts/use-mobile-paired-server-asks.ts#L51) |
| `pairedServerAsks.disallow` | 取消此前给配对服务器的允许项 | [mobile/src/bots/MobileBotPairedServers.tsx:39](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/MobileBotPairedServers.tsx#L39) |
| `pairedServerAsks.list` | 查询配对服务器待处理的问题或请求 | [mobile/src/session/native-chat/input/prompts/use-mobile-paired-server-asks.ts:41](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/prompts/use-mobile-paired-server-asks.ts#L41) |

#### 设备配对（3 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `pairing.delegatedMobileDevice.createOffer` | 为受桌面管理的远程服务器生成手机直配邀请 | [mobile/src/host-screen/workspace-actions/server-own-pairing.ts:18](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/workspace-actions/server-own-pairing.ts#L18) |
| `pairing.getDirectEndpoints` | 读取当前可用的直连候选地址 | [mobile/src/transport/connection/host-direct-endpoint-follower.ts:26](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/transport/connection/host-direct-endpoint-follower.ts#L26) |
| `pairing.registerDeviceKey` | 登记手机设备的认证公钥 | [mobile/src/pairing/mobile-device-key-registration.ts:60](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/pairing/mobile-device-key-registration.ts#L60) |

#### 启动前检查（4 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `preflight.check` | 检查工作区或 Agent 启动所需的主机条件 | [mobile/src/tasks/screen-state/mobile-task-runtime-operations.ts:39](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/screen-state/mobile-task-runtime-operations.ts#L39) |
| `preflight.detectAgents` | 检测主机安装了哪些 Agent | [mobile/src/new-workspace/creation/mobile-workspace-source-operations.ts:47](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/new-workspace/creation/mobile-workspace-source-operations.ts#L47) |
| `preflight.detectRemoteAgents` | 检测远程执行目标可用哪些 Agent | [mobile/src/new-workspace/creation/mobile-workspace-source-operations.ts:37](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/new-workspace/creation/mobile-workspace-source-operations.ts#L37) |
| `preflight.refreshAgents` | 刷新主机的 Agent 能力检测结果 | [mobile/src/session/agent-launch/mobile-agent-detection-operations.ts:19](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/agent-launch/mobile-agent-detection-operations.ts#L19) |

#### 项目（1 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `project.list` | 列出主机配置的项目 | [mobile/src/automations/automation-operations.ts:90](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/automations/automation-operations.ts#L90) |

#### 项目分组（1 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `projectGroup.list` | 读取跨仓库项目的分组 | [mobile/src/agent-history/mobile-agent-history-operations.ts:79](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/agent-history/mobile-agent-history-operations.ts#L79) |

#### 项目执行目标（1 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `projectHostSetup.list` | 读取项目可用的执行主机和配置摘要 | [mobile/src/agent-history/mobile-agent-history-operations.ts:36](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/agent-history/mobile-agent-history-operations.ts#L36) |

#### 仓库（13 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `repo.add` | 把主机上已有仓库添加到 Orca | [mobile/src/project-admission/project-admission-operations.ts:26](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/project-admission/project-admission-operations.ts#L26) |
| `repo.baseRefDefault` | 查询仓库默认基线引用 | [mobile/src/source-control/branches/mobile-repo-base-ref-operations.ts:65](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/branches/mobile-repo-base-ref-operations.ts#L65) |
| `repo.checkCloneTarget` | 检查仓库克隆的目标路径是否可用 | [mobile/src/project-admission/project-admission-operations.ts:144](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/project-admission/project-admission-operations.ts#L144) |
| `repo.clone` | 将远程 Git 仓库克隆到主机 | [mobile/src/project-admission/project-admission-operations.ts:48](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/project-admission/project-admission-operations.ts#L48) |
| `repo.cloneCancel` | 取消正在运行的克隆 | [mobile/src/project-admission/project-admission-operations.ts:73](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/project-admission/project-admission-operations.ts#L73) |
| `repo.cloneCancellable` | 发起可取消的仓库克隆 | [mobile/src/project-admission/project-admission-operations.ts:58](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/project-admission/project-admission-operations.ts#L58) |
| `repo.create` | 在主机创建新仓库 | [mobile/src/project-admission/project-admission-operations.ts:165](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/project-admission/project-admission-operations.ts#L165) |
| `repo.defaultCreateParent` | 获取新建仓库或克隆的默认父目录 | [mobile/src/project-admission/project-admission-operations.ts:200](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/project-admission/project-admission-operations.ts#L200) |
| `repo.hooks` | 读取仓库设置、归档等阶段可运行的脚本 | [mobile/src/host-screen/host-screen-operations.ts:114](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/host-screen-operations.ts#L114) |
| `repo.saveSparsePreset` | 保存稀疏检出的路径预设 | [mobile/src/new-workspace/creation/mobile-workspace-source-operations.ts:77](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/new-workspace/creation/mobile-workspace-source-operations.ts#L77) |
| `repo.searchRefs` | 搜索可选分支等 Git 引用 | [mobile/src/source-control/branches/mobile-repo-base-ref-operations.ts:85](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/branches/mobile-repo-base-ref-operations.ts#L85) |
| `repo.sparsePresets` | 读取仓库已有的稀疏检出预设 | [mobile/src/new-workspace/creation/mobile-workspace-source-operations.ts:67](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/new-workspace/creation/mobile-workspace-source-operations.ts#L67) |
| `repo.update` | 更新仓库配置 | [mobile/src/new-workspace/creation/runtime/new-workspace-operations.ts:27](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/new-workspace/creation/runtime/new-workspace-operations.ts#L27) |

#### 运行时连接与事件（2 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `runtime.clientEvents.subscribe` | 订阅主机统一的客户端变更事件 | [mobile/src/transport/connection/shared-client-events.ts:111](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/transport/connection/shared-client-events.ts#L111) |
| `runtime.clientEvents.unsubscribe` | 关闭客户端变更流 | [mobile/src/transport/rpc/rpc-client-server-subscription.ts:5](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/transport/rpc/rpc-client-server-subscription.ts#L5) |

#### 会话标签（4 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `session.tabs.activate` | 在桌面激活对应工作区标签 | [mobile/src/session/tabs/mobile-session-tab-write-operations.ts:31](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/tabs/mobile-session-tab-write-operations.ts#L31) |
| `session.tabs.close` | 关闭选定会话标签 | [mobile/src/session/tabs/mobile-session-tab-write-operations.ts:21](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/tabs/mobile-session-tab-write-operations.ts#L21) |
| `session.tabs.createTerminal` | 在指定工作区新建终端标签 | [mobile/src/session/tabs/mobile-session-tab-write-operations.ts:11](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/tabs/mobile-session-tab-write-operations.ts#L11) |
| `session.tabs.terminalShellChoices` | 读取 Windows 主机可选的终端 Shell | [mobile/src/terminal/session/creation/mobile-windows-shell-choices.ts:29](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/session/creation/mobile-windows-shell-choices.ts#L29) |

#### 主机设置（6 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `settings.get` | 读取主机和工作区相关设置 | [mobile/src/host-screen/view-settings/host-list-settings-operations.ts:34](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/view-settings/host-list-settings-operations.ts#L34) |
| `settings.getAgentLaunch` | 读取 Agent 的启动默认项 | [mobile/src/session/agent-launch/mobile-new-tab-settings-operations.ts:37](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/agent-launch/mobile-new-tab-settings-operations.ts#L37) |
| `settings.getTerminalQuickCommands` | 读取主机同步的终端快捷命令 | [mobile/src/terminal/quick-commands/mobile-quick-command-operations.ts:14](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/quick-commands/mobile-quick-command-operations.ts#L14) |
| `settings.mutateNativeChatSessionOptions` | 保存结构化聊天的会话选项偏好 | [mobile/src/session/native-chat/input/session-options/mobile-native-chat-options-operations.ts:11](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/session-options/mobile-native-chat-options-operations.ts#L11) |
| `settings.update` | 写入主机设置 | [mobile/src/host-screen/host-screen-operations.ts:71](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/host-screen-operations.ts#L71) |
| `settings.updateTerminalQuickCommands` | 保存可复用的终端快捷命令 | [mobile/src/terminal/quick-commands/mobile-quick-command-operations.ts:24](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/quick-commands/mobile-quick-command-operations.ts#L24) |

#### 桌面侧栏数据（2 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `sidebarInputs.read` | 读取桌面侧栏分组、排序、工作区和状态所需数据 | [mobile/src/host-screen/sidebar-feed/host-sidebar-feed-operations.ts:16](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/sidebar-feed/host-sidebar-feed-operations.ts#L16) |
| `sidebarInputs.repoIcons` | 取得侧栏用的项目或仓库图标 | [mobile/src/host-screen/sidebar-feed/host-sidebar-feed-operations.ts:26](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/sidebar-feed/host-sidebar-feed-operations.ts#L26) |

#### Agent 技能（1 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `skills.discover` | 查找当前工作区能够从输入框选用的技能 | [mobile/src/session/native-chat/composer/skills/mobile-native-chat-skill-operations.ts:12](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/composer/skills/mobile-native-chat-skill-operations.ts#L12) |

#### 听写与模型（8 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `speech.dictation.cancel` | 取消由主机识别的听写 | [mobile/src/dictation/mobile-dictation-operations.ts:85](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/dictation/mobile-dictation-operations.ts#L85) |
| `speech.dictation.chunk` | 把一块手机录音交给主机识别 | [mobile/src/dictation/mobile-dictation-operations.ts:63](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/dictation/mobile-dictation-operations.ts#L63) |
| `speech.dictation.finish` | 结束主机听写并取得识别结果 | [mobile/src/dictation/mobile-dictation-operations.ts:74](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/dictation/mobile-dictation-operations.ts#L74) |
| `speech.dictation.setup` | 初始化主机语音识别组件 | [mobile/src/dictation/mobile-dictation-operations.ts:43](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/dictation/mobile-dictation-operations.ts#L43) |
| `speech.dictation.start` | 开始一次主机语音识别 | [mobile/src/dictation/mobile-dictation-operations.ts:53](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/dictation/mobile-dictation-operations.ts#L53) |
| `speech.models.delete` | 删除主机上下载的语音识别模型 | [mobile/src/dictation/mobile-dictation-operations.ts:33](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/dictation/mobile-dictation-operations.ts#L33) |
| `speech.models.download` | 下载指定的语音识别模型到主机 | [mobile/src/dictation/mobile-dictation-operations.ts:22](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/dictation/mobile-dictation-operations.ts#L22) |
| `speech.models.list` | 列出主机语音识别模型及可用状态 | [mobile/src/dictation/mobile-dictation-operations.ts:11](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/dictation/mobile-dictation-operations.ts#L11) |

#### SSH 执行目标（3 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `ssh.connect` | 连接配置好的 SSH 执行目标 | [mobile/src/new-workspace/creation/mobile-workspace-source-operations.ts:16](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/new-workspace/creation/mobile-workspace-source-operations.ts#L16) |
| `ssh.getState` | 读取 SSH 主机是否已连接 | [mobile/src/files/mutation-ownership/mobile-file-ownership-operations.ts:25](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/mutation-ownership/mobile-file-ownership-operations.ts#L25) |
| `ssh.listTargetSummaries` | 列出可选 SSH 主机及其概况 | [mobile/src/automations/automation-operations.ts:108](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/automations/automation-operations.ts#L108) |

#### 首页统计（1 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `stats.summary` | 读取首页统计摘要 | [mobile/src/stats/home-stats-summary-read.ts:23](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/stats/home-stats-summary-read.ts#L23) |

#### 终端（13 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `terminal.ackOutput` | 确认已消费终端输出，帮助主机控制流速 | [mobile/src/terminal/output-flow/terminal-output-ack.ts:52](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/output-flow/terminal-output-ack.ts#L52) |
| `terminal.clearBuffer` | 清空选定终端的滚动缓冲 | [mobile/src/terminal/host-operations/mobile-terminal-operations.ts:69](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/host-operations/mobile-terminal-operations.ts#L69) |
| `terminal.close` | 关闭选定终端 | [mobile/src/terminal/session/mobile-session-terminal-operations.ts:66](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/session/mobile-session-terminal-operations.ts#L66) |
| `terminal.focus` | 将终端设为主机当前输入对象 | [mobile/src/terminal/session/mobile-session-terminal-operations.ts:77](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/session/mobile-session-terminal-operations.ts#L77) |
| `terminal.getAutoRestoreFit` | 查看离开移动视口后是否自动恢复终端尺寸 | [mobile/src/terminal/host-operations/mobile-terminal-operations.ts:48](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/host-operations/mobile-terminal-operations.ts#L48) |
| `terminal.inspectProcess` | 检查终端正在运行的进程 | [mobile/src/terminal/host-operations/mobile-terminal-operations.ts:80](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/host-operations/mobile-terminal-operations.ts#L80) |
| `terminal.list` | 列出工作区现有终端 | [mobile/src/terminal/session/mobile-session-terminal-operations.ts:24](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/session/mobile-session-terminal-operations.ts#L24) |
| `terminal.openInputSession` | 开启终端的移动端输入会话 | [mobile/src/terminal/host-operations/mobile-terminal-operations.ts:27](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/host-operations/mobile-terminal-operations.ts#L27) |
| `terminal.rename` | 重命名终端 | [mobile/src/terminal/session/mobile-session-terminal-operations.ts:56](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/session/mobile-session-terminal-operations.ts#L56) |
| `terminal.setAutoRestoreFit` | 设置自动恢复终端尺寸的行为 | [mobile/src/terminal/host-operations/mobile-terminal-operations.ts:58](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/host-operations/mobile-terminal-operations.ts#L58) |
| `terminal.setDisplayMode` | 切换适应屏幕或保持原终端显示的模式 | [mobile/src/terminal/session/mobile-session-terminal-operations.ts:46](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/session/mobile-session-terminal-operations.ts#L46) |
| `terminal.updateViewport` | 把手机可显示的行列尺寸和视口变化告知主机 | [mobile/src/terminal/host-operations/mobile-terminal-operations.ts:38](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/host-operations/mobile-terminal-operations.ts#L38) |
| `terminal.wait` | 等待终端达到指定状态 | [mobile/src/terminal/host-operations/mobile-terminal-operations.ts:91](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/host-operations/mobile-terminal-operations.ts#L91) |

#### 界面状态同步（4 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `ui.get` | 读桌面 UI 保存的列表和面板偏好 | [mobile/src/host-screen/host-screen-operations.ts:50](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/host-screen-operations.ts#L50) |
| `ui.set` | 保存桌面 UI 视图偏好 | [mobile/src/host-screen/host-screen-operations.ts:61](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/host-screen-operations.ts#L61) |
| `ui.setCollapsed` | 同步侧栏项目区段的折叠状态 | [mobile/src/host-screen/sidebar-feed/host-sidebar-feed-operations.ts:39](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/sidebar-feed/host-sidebar-feed-operations.ts#L39) |
| `ui.setWorkspaceNotificationMuted` | 为工作区启用或静音通知 | [mobile/src/host-screen/workspace-actions/workspace-row-menu-operations.ts:43](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/workspace-actions/workspace-row-menu-operations.ts#L43) |

#### 桌面程序更新（5 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `updater.check` | 检查桌面 Orca 是否有更新 | [mobile/src/host-screen/identity/updates/host-orca-update-operations.ts:134](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/identity/updates/host-orca-update-operations.ts#L134) |
| `updater.download` | 下载桌面 Orca 更新包 | [mobile/src/host-screen/identity/updates/host-orca-update-operations.ts:135](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/identity/updates/host-orca-update-operations.ts#L135) |
| `updater.getStatus` | 读取桌面更新状态 | [mobile/src/host-screen/identity/updates/host-orca-update-operations.ts:133](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/identity/updates/host-orca-update-operations.ts#L133) |
| `updater.install` | 安装桌面 Orca 更新 | [mobile/src/host-screen/identity/updates/host-orca-update-operations.ts:136](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/identity/updates/host-orca-update-operations.ts#L136) |
| `updater.restartImpact` | 检查重启安装会影响哪些正在运行的工作 | [mobile/src/host-screen/identity/updates/host-orca-update-operations.ts:137](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/identity/updates/host-orca-update-operations.ts#L137) |

#### Webhook（9 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `webhooks.calls` | 查看 Webhook 最近调用记录 | [mobile/src/bots/webhooks/mobile-webhook-operations.ts:106](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/webhooks/mobile-webhook-operations.ts#L106) |
| `webhooks.card` | 打开某个 Webhook 的详情卡 | [mobile/src/session/native-chat/transcript/bot-cards/mobile-bot-card-operations.ts:31](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/bot-cards/mobile-bot-card-operations.ts#L31) |
| `webhooks.delete` | 删除 Webhook | [mobile/src/bots/webhooks/mobile-webhook-operations.ts:118](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/webhooks/mobile-webhook-operations.ts#L118) |
| `webhooks.list` | 读取 Webhook 列表 | [mobile/src/bots/webhooks/mobile-webhook-operations.ts:92](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/webhooks/mobile-webhook-operations.ts#L92) |
| `webhooks.pause` | 暂停或恢复 Webhook | [mobile/src/bots/webhooks/mobile-webhook-operations.ts:117](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/webhooks/mobile-webhook-operations.ts#L117) |
| `webhooks.reveal` | 按需显示 Webhook 的调用凭证 | [mobile/src/session/native-chat/transcript/bot-cards/mobile-bot-card-operations.ts:56](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/bot-cards/mobile-bot-card-operations.ts#L56) |
| `webhooks.rotate` | 轮换 Webhook 的调用凭证 | [mobile/src/bots/webhooks/mobile-webhook-operations.ts:119](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/webhooks/mobile-webhook-operations.ts#L119) |
| `webhooks.sample` | 发送一条示例调用来测试 Webhook | [mobile/src/bots/webhooks/mobile-webhook-operations.ts:116](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/webhooks/mobile-webhook-operations.ts#L116) |
| `webhooks.secret` | 读取 Webhook 配置页面用的凭证信息 | [mobile/src/bots/webhooks/mobile-webhook-operations.ts:125](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/webhooks/mobile-webhook-operations.ts#L125) |

#### 工作区（13 项）

| RPC | 在手机上能做什么 | 官方调用位置 |
| --- | --- | --- |
| `worktree.activate` | 激活工作区并在主机打开 | [mobile/src/host-screen/host-screen-operations.ts:147](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/host-screen-operations.ts#L147) |
| `worktree.create` | 为分支或任务创建工作区 | [mobile/src/new-workspace/creation/mobile-workspace-create-operations.ts:23](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/new-workspace/creation/mobile-workspace-create-operations.ts#L23) |
| `worktree.lineageList` | 读取工作区的父子关系 | [mobile/src/bots/host-bots-operations.ts:151](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/host-bots-operations.ts#L151) |
| `worktree.listRetiredNames` | 读退役工作区名，避免新建时冲突 | [mobile/src/worktree/catalog/worktree-catalog-operations.ts:22](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/worktree/catalog/worktree-catalog-operations.ts#L22) |
| `worktree.prefetchCreateBase` | 预取工作区起始基线，缩短创建等待 | [mobile/src/new-workspace/creation/mobile-workspace-create-operations.ts:98](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/new-workspace/creation/mobile-workspace-create-operations.ts#L98) |
| `worktree.ps` | 查看活动工作区及 Agent 状态 | [mobile/src/agent-history/mobile-agent-history-operations.ts:89](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/agent-history/mobile-agent-history-operations.ts#L89) |
| `worktree.resolveMrBase` | 解析 GitLab MR 用于检出的起始引用 | [mobile/src/new-workspace/creation/mobile-workspace-create-operations.ts:74](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/new-workspace/creation/mobile-workspace-create-operations.ts#L74) |
| `worktree.resolvePrBase` | 解析 GitHub PR 用于检出的起始引用 | [mobile/src/new-workspace/creation/mobile-workspace-create-operations.ts:64](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/new-workspace/creation/mobile-workspace-create-operations.ts#L64) |
| `worktree.rm` | 删除工作区，可随动作处理关联分支 | [mobile/src/host-screen/host-screen-operations.ts:125](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/host-screen-operations.ts#L125) |
| `worktree.runApprovedSetup` | 执行用户已确认的工作区初始化脚本 | [mobile/src/new-workspace/creation/mobile-workspace-create-operations.ts:54](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/new-workspace/creation/mobile-workspace-create-operations.ts#L54) |
| `worktree.set` | 写工作区名称、置顶、已读或状态等属性 | [mobile/src/host-screen/host-screen-operations.ts:82](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/host-screen-operations.ts#L82) |
| `worktree.show` | 读取指定工作区详情 | [mobile/src/files/mutation-ownership/mobile-file-ownership-operations.ts:15](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/mutation-ownership/mobile-file-ownership-operations.ts#L15) |
| `worktree.sleep` | 将工作区休眠并收起相关运行状态 | [mobile/src/host-screen/host-screen-operations.ts:103](https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/host-screen-operations.ts#L103) |


## 3. 逐模块功能对比

以下「现状」和优先级均对应第 1 节的 OrcaNext 审计基线。表中难度是移植估算。低通常只需 ArkUI 或本地状态，中通常要接业务 RPC 和补状态管理，高通常涉及流协议、主机兼容或新的系统组件。

### 首页、主机与连接

| 功能点 | 官方源码与实现 | OrcaNext 现状 | 具体差距与移植依赖 | 优先级 |
| --- | --- | --- | --- | --- |
| Feed 汇总 | `MobileHomeScreen` 切换主页分区，Feed 把 Bot、活跃 Agent、可用电脑、Tasks 和版本提示排为区段，支持下拉刷新。[MobileHomeScreen.tsx][o-home] [MobileHomeFeedTab.tsx][o-feed] | **部分实现**。首页显示已有主机、跨主机最近工作区及操作菜单。[HomePage.ets][n-home] [Index.ets][n-index] | 中。用工作区、Agent、Bot 摘要组成跨主机简报，显示需处理数量、刷新和离线状态。 | P1 高频高价值 |
| Agents 统一列表 | Agents 页按活动语义分段，可切电脑、批量标记已读、清理已结束项，点到所在会话。涉及 `worktree.ps`、`agentActivity.setRead/clear`。[MobileHomeAgentsTab.tsx][o-agents] [MobileHomeFeedTab.tsx][o-feed] | **未移植**。最近工作区不是 Agent 总览，主页没有待决策/忙碌/完成的活动卡。[HomePage.ets][n-home] [Index.ets][n-index] | 中。统一活动条目与会话定位，批量更新失败要保留原态。 | P0 核心刚需 |
| Bots、Usage、Automations 区 | 首页分别给 Bot 对话/群聊、新的用量和自动化独立入口，筛选器的电脑作用域各自明确。[MobileHomeScreen.tsx][o-home] [MobileHomeBotsTab.tsx][o-bots-tab] [MobileHomeUsageTab.tsx][o-usage] [MobileHomeAutomationsTab.tsx][o-auto-tab] | **部分实现**。手机底栏是首页 / Bot，较宽窗口另有工作区和设置。Usage 和自动化入口缺失。[Index.ets][n-index] | 低至中。导航可以先扩，页面须提供可用的数据和操作。 | P1 高频高价值 |
| 扫码、粘贴和深链 | 扫描失败有重扫与粘贴，原生意图分发收到的链接，配对确认与进度分阶段。[pair-scan.tsx][o-pairscan] [pair-confirm.tsx][o-pairconfirm] [+native-intent.tsx][o-intent] | **已做基础**。ScanKit、粘贴、配对 Sheet、二维码/文本解析、EntryAbility Want 接收。[PairingSheet.ets][n-pair] [EntryAbility.ets][n-ability] | 低。补配对前确认与更精确的冲突、重扫、更新引导。 | P2 进阶扩展 |
| LAN、Relay、凭证和恢复 | 直连与 Relay 候选竞速、配对日志恢复与手机设备钥迁移。包括 `pairing.registerDeviceKey`、`pairing.getDirectEndpoints`。[pairing-candidate-race.ts][o-pair-race] [mobile-relay-pairing-recovery.ts][o-pair-recover] [mobile-device-key-registration.ts][o-pair-key] | **部分实现**。LAN / Relay / 自动偏好、端点恢复、E2EE、AssetStore 安全存凭证、票据兑换与 Relay provision。[OrcaClientService.ets][n-service] [HarmonyStores.ets][n-store] [RelaySession.ets][n-relay] | 高。增设备钥注册、配对中断恢复和动态地址发现，同时兼容已有配对记录。 | P1 高频高价值 |
| 多电脑与主机编辑 | 首页主机长按菜单含主机编辑、诊断、删除。主机页可读经已配对桌面可达的执行服务器。主机改名入口走原生编辑路由。[host-list-action-sheet-actions.ts][o-host-actions] [edit.tsx][o-host-edit] [server-workspace-operations.ts][o-server] | **部分实现**。可选主机、重连、删主机、切连接方式。还缺已配对主机编辑界面、代理服务器目录与执行目标。[HomePage.ets][n-home] [OrcaClientService.ets][n-service] | 中至高。改名是本地资料更新，远程执行需保存执行目标身份和 RPC 路由。 | P1 高频高价值 |
| 诊断、兼容提示与更新 | 原生连接历史合并应用与主机日志，可在错误流程中进入排障。主机页有协议门槛、应用更新提醒与桌面/CLI/托管服务器更新。[connection-log.tsx][o-log] [HostProtocolGate.tsx][o-protocol] [HostUpdatesSection.tsx][o-updates] | **部分实现**。诊断弹层能查看和复制连接摘要，并尝试重连。[ConnectionDiagnosticsSheet.ets][n-diag] [SettingsPage.ets][n-settings] | 中。补时间线和版本阻断。桌面更新会中断任务，确认流程与更新影响页可后做。 | P1 高频高价值（诊断）／P2 进阶扩展（更新） |

### 仓库、工作区、Git 与任务

| 功能点 | 官方源码与实现 | OrcaNext 现状 | 具体差距与移植依赖 | 优先级 |
| --- | --- | --- | --- | --- |
| 浏览、搜索、筛选、分组排序 | 主机 Web 页复用 HostScreen。侧栏读取桌面视图输入和 repo 图标，按项目、置顶、状态等组织，支持折叠、筛选、滚动刷新与 lineage。[h/\[hostId\]/index.web.tsx][o-host] [host-workspace-list.tsx][o-host-list] [workspace-options-sheet.tsx][o-views] [host-sidebar-feed-operations.ts][o-sidebar-op] | **部分实现**。按当前电脑和仓库浏览，搜工作区、分支、路径，支持未读/已归档筛选与仓库折叠。[WorkspaceListPage.ets][n-workspaces] | 中。缺桌面分组与排序同步、项目/状态区段、跨执行目标、父子工作区关系和更灵活的列表视图。 | P1 高频高价值 |
| 改名、置顶、已读未读、移动状态 | 行操作用 `worktree.set`，标已读可同时清 Agent 注意提示。左滑置顶，右滑已读/未读。部分位置隐藏不可写操作。[WorktreeListRow.tsx][o-worktree-row] [use-host-worktree-row-writes.ts][o-writes] [use-workspace-row-menu-actions.ts][o-tree-actions] | **部分实现**。列表显示并筛选读状态，可进入详情。无这些写操作。[WorkspaceListPage.ets][n-workspaces] | 中。补行菜单与手势，允许主机拒绝后恢复原值，并同步列表和首页。 | P1 高频高价值 |
| 创建工作区 | 新建 Web 页面可从仓库分支、PR/MR、任务或文件夹出发，选基线、路径、目标主机和稀疏检出。创建后进入会话，必要时提示批准 setup 脚本。用 `worktree.create`、`folderWorkspace.create`、`worktree.runApprovedSetup` 等。[new-workspace.web.tsx][o-new-route] [NewWorkspacePageScreen.tsx][o-new-screen] [mobile-workspace-create-operations.ts][o-new-rpc] | **未移植**。仓库与工作区页以读取、搜索、导航为主。[WorkspaceListPage.ets][n-workspaces] [RuntimeRpc.ets][n-rpc] | 高。首版可做现有仓库 + 默认基线 + 名称，回执未知时查已存在的工作区，后续再加入脚本和远程目标。 | P0 核心刚需 |
| 休眠、归档、删除 | 工作区菜单能让工作区休眠，确认后调用 `worktree.rm` 删除。删除流程会按信任状态决定是否执行归档脚本并在失败时恢复行。归档标志参与列表过滤。独立归档/恢复在桌面服务有方法定义，当前手机没有该方法调用和管理面板。[use-workspace-row-menu-actions.ts][o-tree-actions] [use-host-worktree-delete.ts][o-tree-delete] [workspace-row-filtering.ts][o-row-filter] [worktree-archive-methods.ts][o-archive] | **部分实现**。仅能筛到桌面返回的归档项。缺归档管理、休眠和删除写操作。[WorkspaceListPage.ets][n-workspaces] | 休眠中，删除/归档高。应分别描述三种生命周期。桌面需要对移动开放归档能力后，鸿蒙才可按同一流程新增归档/恢复入口。 | P1 高频高价值（休眠）／P2 进阶扩展（删除及归档支持） |
| 仓库新增、克隆、配置 | 创建或加入项目时可从主机路径、Git 链接或新仓库开始，支持取消克隆、检查地址冲突、查 refs 和稀疏路径预设。[project-admission-operations.ts][o-admission] [mobile-workspace-create-operations.ts][o-new-rpc] | **未移植**。只能从 `repo.list` 获取已有仓库。[RuntimeRpc.ets][n-rpc] | 中至高。需要主机文件夹浏览、长操作回执和 SSH / 远程目标能力。 | P2 进阶扩展 |
| Git 状态、暂存、提交和分支 | Source Control 的 Changes / Commits 展示分支与文件。可暂存/取消、生成提交说明、提交、拉推、切分支、变基和解决冲突。[h/\[hostId\]/source-control/\[worktreeId\].web.tsx][o-sc] [MobileSourceControlRoutePanel.tsx][o-sc-panel] [mobile-git-mutation-operations.ts][o-git-rpc] | **未移植**。聊天内基础 Diff 渲染已有。工作区没有独立 Git 数据源和操作。[SessionDetailPage.ets][n-detail] [ChatMessage.ets][n-message] | 中至高。先读取状态、提交和 diff，后续再把写操作按可回滚性和主机权限推进。 | P1 高频高价值（只读）／P2 进阶扩展（写入） |
| PR/MR、代码审查与单文件差异 | Review 读分支、提交或 PR 的差异，显示已查看、评论、检查与 PR 细节。GitHub 操作按执行目标校验，支持审查评论、合并、PR 草稿/就绪、GitLab MR。[h/\[hostId\]/review/\[worktreeId\].web.tsx][o-review] [MobileDiffReviewRouteScreen.tsx][o-review-screen] [PrTabScreenView.tsx][o-pr-tab] | **未移植**。来自聊天的 Diff 折叠卡已有。缺 PR 状态、评审记录、逐文件操作、上下文和行号定位。[ChatMessage.ets][n-message] [SessionDetailPage.ets][n-detail] | 高。先只读 PR/检查与单文件比较，评审写入需要核对工作区、仓库、目标提交及操作回执。 | P1 高频高价值（看结果）／P2 进阶扩展（写入） |
| 文件浏览、查看、编辑、分享 | 文件 Web 页可按目录浏览/搜索和进入预览。支持终端路径解析、文件预览/分块、上传、修改前版本检查、系统分享。编辑和预览由文件及会话路由管理。[h/\[hostId\]/files/\[worktreeId\].web.tsx][o-file-route] [MobileFileExplorerPanel.tsx][o-file-panel] [h/\[hostId\]/files/preview/\[worktreeId\].web.tsx][o-preview-route] [MobileFilePreviewScreen.tsx][o-preview] | **部分实现**。聊天可上传本地文件，桌面文件标签只识别类型，显示暂不支持。[SessionDetailPage.ets][n-detail] [ChatAttachmentPicker.ets][n-attach] | 高。需要远端路径范围、文件预览组件、二进制流和系统分享集成。先做文件清单、文件引用和只读。 | P1 高频高价值（读取）／P2 进阶扩展（写入） |
| Tasks 工单与看板 | Tasks 页支持 GitHub Issues / Projects、GitLab、Jira、Linear，按连接器查工单/评论和状态，从工单开工作区。它与 Bot 自己的 Items 是不同入口。[tasks.web.tsx][o-tasks] [MobileTasksScreen.tsx][o-tasks-screen] [mobile-workspace-create-operations.ts][o-new-rpc] | **未移植**。无工单页及连接器数据源。[Index.ets][n-index] [RuntimeRpc.ets][n-rpc] | 高。不同服务名录、字段、权限不同，可先做一种常用服务的只读工单及开工作区。 | P2 进阶扩展 |

### Agent 会话、消息和输入

| 功能点 | 官方源码与实现 | OrcaNext 现状 | 具体差距与移植依赖 | 优先级 |
| --- | --- | --- | --- | --- |
| 新建会话、选择 Agent | 新标签 Sheet 提供终端、Agent 等入口，按主机能力和首选项选结构化 Chat 或终端启动。用 `agentSession.agents/createSupport/modelCatalog/create` 与 `agent.launch/launchReplay` 等。[h/\[hostId\]/session/\[worktreeId\].web.tsx][o-session] [MobileNewTabSheet.tsx][o-new-tab] [use-mobile-new-tab-agent-options.ts][o-new-agent] [mobile-structured-create-operations.ts][o-structured-create] | **未移植**。只能读桌面已开的标签或切换已有 Chat/PTY。[SessionDetailPage.ets][n-detail] [RuntimeRpc.ets][n-rpc] | 高。能力检测、幂等创建与结果对账，以及新标签/会话标识要串起来。 | P0 核心刚需 |
| 模型、思考强度和权限模式 | 启动配置提供模型/思考档位，运行中按 Agent 能力显示可改选项、模式和上下文使用量。共用 `agentSession.options/setOption`，另有启动、同步和偏好接口。[use-mobile-new-tab-agent-options.ts][o-new-agent] [MobileNativeChatComposer.tsx][o-composer] [use-mobile-structured-held-option-picks.ts][o-held-picks] | **部分实现**。已有模型和权限模式选择及上下文用量条目。没有 Agent 启动类型与独立思考强度选择。[ChatComposer.ets][n-composer] [ChatComposerOptions.ets][n-options] | 中。扩展可用键与值读写，按能力显示、暂禁不支持的切换。 | P1 高频高价值 |
| 权限审批卡、提问卡 | 原生聊天式界面有待处理卡和分层输入，支持批准/拒绝、单选/多选/自由文本，并处理正等待的请求和已回答判定。结构化、PTY 提取及委派请求有各自路径。[MobileNativeChatPermission.tsx][o-permission] [MobileNativeChatAsk.tsx][o-ask] [use-mobile-structured-prompt-responses.ts][o-prompt-rpc] [use-mobile-native-chat-prompt-slot.ts][o-prompts] | **部分实现**。历史里的权限块能展开。输入框的权限模式也可改。没有当前请求卡及答复接口。[ChatMessage.ets][n-message] [ChatComposer.ets][n-composer] [RuntimeRpc.ets][n-rpc] | 中至高。先结构化 `agentSession.currentRequests/respondToApproval/respondToQuestion`，按会话和请求 ID 对账，补待处理状态和多端竞态。 | P0 核心刚需 |
| 停止生成、继续与重启恢复 | 生成时输入栏有 Stop。停止与发送各自跟踪结果。结构化取消、打断后继续、重启续跑由 `agentSession.cancel/continueInterrupted/restartContinue` 等支撑。[MobileNativeChatComposerSendSlot.tsx][o-send-slot] [MobileSessionActiveContent.tsx][o-active] | **未移植**。聊天发送按钮和失败提示已有，终端固定 Ctrl+C 可送控制字节。结构化 Chat 缺 Stop 和继续入口。[ChatPane.ets][n-chat] [ChatComposer.ets][n-composer] [TerminalPane.ets][n-terminal] | 中。收到真实的运行状态后再切换控件，连接掉线时区分未知和明确失败。 | P0 核心刚需 |
| 消息队列、插话和断网草稿 | 官方有主机队列卡和离线队列，支持尽快发送、重排、内联编辑、删除、恢复批次。队列编辑有占用期限及跨端冲突处理。[MobileNativeChatQueuedMessages.tsx][o-queue] [MobileNativeChatOfflineQueue.tsx][o-offline-queue] [use-mobile-structured-queued-message-controls.ts][o-queue-controls] | **部分实现**。按会话保留输入草稿、历史分页、失败时保留内容。没有可管理的待发队列或离线续发。[ChatPane.ets][n-chat] [DetailState.ets][n-detail-state] | 高。先做读取与手动发送/删除，后做重排、编辑和可确认的断线续发。 | P1 高频高价值 |
| 编辑、回退、重试和历史恢复 | 消息菜单可复制、打开完整内容。支持的会话可 rewind 到旧消息改写再发，保留文件改动。发送回执丢失可查 `agentSession.sendRecorded`。Agent 历史页可按能力直接恢复或交接。[MobileNativeChatMessageActionsSheet.tsx][o-msg-actions] [MobileNativeChatRewindDialog.tsx][o-rewind] [mobile-structured-send-recorded-read.ts][o-send-recorded] [h/\[hostId\]/agent-history/\[worktreeId\].web.tsx][o-agent-history] | **部分实现**。基本复制、分页与发送失败保留草稿。附件可重试。缺旧消息回退、回执查询和历史会话恢复。[ChatMessage.ets][n-message] [ChatPane.ets][n-chat] | 中至高。写入要以 operation ID、fence 和结果为准，避免弱网时误发第二遍。 | P1 高频高价值 |
| 斜杠命令、@ 文件、技能 | 输入框根据当前运行时返回的命令及文件候选给出菜单，使用 `agentSession.commands`、`files.searchPaths/pathsExist`、`skills.discover`，Web 界面有键盘行为适配。[use-mobile-structured-session-commands.ts][o-commands] [MobileNativeChatComposer.tsx][o-composer] [MobileNativeChatComposerField.web.tsx][o-field] | **未移植**。输入框有文本、附件、听写和设置入口，缺命令/引用补全。[ChatComposer.ets][n-composer] | 中。需要补全菜单、文本插入锚点、主机路径定位和能力约束。 | P1 高频高价值 |
| 拍选附件、剪贴板、打开历史附件 | 网页表面调用手机选文件/媒体，向主机分块发送，应用也可处理剪贴板图像和附件查看。原生桥负责图片动作、PDF/文档、分享等。[MobileNativeChatComposerAttachments.tsx][o-chat-attachments] [use-native-verbs.ts][o-verbs] [MobileFilePreviewScreen.tsx][o-preview] | **部分实现**。已可选图片/文件、显示进度、失败重传、移除候选。历史附件多为信息块，缺读回后预览及图片粘贴路径。[ChatAttachmentPicker.ets][n-attach] [ChatPane.ets][n-chat] [ChatMessage.ets][n-message] | 中至高。先接附件回读和系统预览，再补剪贴板图片与系统分享。不能据文件桥推定移动聊天普遍支持桌面式附件拖放。 | P1 高频高价值 |
| 语音听写 | 话筒与发送/停止状态共享输入区域。可用手机本地识别能力，也可将录音分块交给主机识别，并管理主机模型。[MobileNativeChatComposerMic.tsx][o-mic] [voice-settings.tsx][o-voice] [use-native-verbs.ts][o-verbs] | **部分实现**。鸿蒙 CoreSpeech + 麦克风权限，当前按固定中文配置把识别文本放入输入。[ChatDictation.ets][n-dictation] | 中。多语言/模型偏好、主机回退、可恢复取消与听写预览仍缺。主机识别不是基础听写的依赖。 | P2 进阶扩展 |
| Markdown、代码、工具运行与 Diff | 有结构化消息、工具运行组、工具结果图片与单文件/一轮变更汇总，可从输出进入预览/审查。Markdown 及复制/滚动有单独组件。[MobileNativeChatMessage.tsx][o-chat-message] [MobileNativeChatToolRun.tsx][o-toolrun] [MobileNativeChatDiffCard.tsx][o-chat-diff] [MobileNativeChatTurnDiffRollup.tsx][o-chat-rollup] | **部分实现**。标题、列表、代码块和复制，工具/推理/权限折叠，文本 Diff 有增删样式。[ChatMessage.ets][n-message] [ChatMarkdown.ets][n-markdown] | 中至高。缺跨工具聚合和运行状态、截图/大内容回读、代码高亮及独立单文件审查。基础静态 Diff 具备。 | P1 高频高价值 |

### Bot、群聊、终端

| 功能点 | 官方源码与实现 | OrcaNext 现状 | 具体差距与移植依赖 | 优先级 |
| --- | --- | --- | --- | --- |
| 浏览与搜索 Bot 对话 | Bots 首页跨电脑组织 Bot 与群聊，主机页可展开 Bot 对话树，用 `bots.chatTree`、`bots.chats.search`，对已有对话提供行菜单和删除确认等操作。[MobileHomeBotsTab.tsx][o-bots-tab] [MobileBotChatTree.tsx][o-bot-tree] [MobileBotChatDelete.tsx][o-bot-delete] | **部分实现**。选择电脑 / Bot，加载 `bots.list` 与 `bots.chats`，保留列表滚动位置，已有对话正文只读。[BotConversationsPage.ets][n-bots] [Index.ets][n-index] | 中。补跨主机摘要、会话树、搜索和上下文动作。 | P1 高频高价值 |
| 发消息、开启 Bot 对话 | `bots.chat.open` / `bots.session.start` 先拿到对话或可用会话身份，再由 Bot 会话输入栏写入。已有对话可重跑或重置。[bot-chat-tab-open.ts][o-bot-open] [bot-sheet-operations.ts][o-bot-rpc] [MobileBotFirstScreen.tsx][o-bot-first] | **未移植**。BotDetail 将 `ChatPane` 设为 `readOnly: true`，隐藏合成器。工作区 Chat 的写入路径已存在。[Index.ets][n-index] [ChatPane.ets][n-chat] | 中至高。需要确认 Bot 对话 ID 到可写 session 的映射、目标权限和离线回执，然后复用 ChatPane。 | P1 高频高价值 |
| Bot Items | 独立 Web 页面提供列表、详情、留言、审批/提问关联、批量状态、延后和未读。使用 `bots.items.owner.*`。[h/\[hostId\]/items/\[worktreeId\].web.tsx][o-items] [MobileBotItemsScreen.tsx][o-items-screen] [bot-item-operations.ts][o-items-rpc] | **未移植**。Bot 仅有会话列表和只读详情。[BotConversationsPage.ets][n-bots] | 中至高。需要任务详情状态、批量写入和新旧主机兼容。 | P1 高频高价值 |
| Bot 群聊 | 群聊 Web 页有成员、对话线程、回复、群内审批、语音和附件。可新建、改成员和排序、发消息、停止与删除。[h/\[hostId\]/group/\[groupId\].web.tsx][o-group] [MobileBotGroupChat.tsx][o-group-screen] [bot-group-operations.ts][o-group-rpc] | **未移植**。没有群实体、群线程或成员界面。[BotConversationsPage.ets][n-bots] | 高。群内多 Bot 的状态、并行回复、附件、审批与线程身份需要独立实现。 | P2 进阶扩展 |
| 创建与管理 Bot | 新建 Sheet 配身份、Agent 及初始参数。详情包括头像、权限、账户连接器、共享/导入、活动、日程、工具、MCP、记忆、主动建议、Webhook。[MobileNewBotSheet.tsx][o-bot-new] [MobileBotPanel.tsx][o-bot-panel] [MobileBotSettingsTab.tsx][o-bot-settings] | **未移植**。无管理入口与 Bot 写入方法。[BotConversationsPage.ets][n-bots] [RuntimeRpc.ets][n-rpc] | 中至高。首版做基本创建/编辑/删除，再做各类 OAuth、外部接入和共享。 | P2 进阶扩展 |
| 新建、关闭和重命名终端 | 标签菜单可新建指定 Shell、激活、取句柄，管理终端和标签。对应 `session.tabs.createTerminal/activate/close`、`terminal.close/rename/focus` 等。[MobileNewTabSheet.tsx][o-new-tab] [mobile-session-tab-write-operations.ts][o-tab-write] [mobile-session-terminal-operations.ts][o-term-session] | **部分实现**。列已有终端、进标签、读流、发文字。缺新建、关、改名和桌面焦点同步。[SessionDetailPage.ets][n-detail] [TerminalPane.ets][n-terminal] | 中。创建后可能延迟取得 PTY，需复用标签订阅等待真实句柄。关闭有运行中任务时需要确认。 | P1 高频高价值 |
| ANSI、全屏 TUI、终端 resize | xterm 处理颜色、光标、网格、Unicode 和滚动。原生与 Web 各有终端宿主。手机视口用 `terminal.updateViewport`，输入会话、回显和输出确认由各自协议处理。[TerminalWebView.web.tsx][o-term-web] [terminal-web-document-mount.ts][o-xterm] [mobile-terminal-operations.ts][o-term-host] | **部分实现**。能追文字输出，`TerminalBuffer` 消化并丢弃多类转义，不能还原色彩、光标定位、全屏交互和可信的行列尺寸。[TerminalPane.ets][n-terminal] [TerminalBuffer.ets][n-terminal-buffer] | 高。选 ArkWeb xterm 或等价 VT 引擎，接增量和重连快照、输出流控、输入会话及 resize，校验小屏和横屏。 | P1 高频高价值 |
| 多 PTY 并排/叠放 | 手机能展开桌面已有分屏的多个 pane，也能在布局 Sheet 选两个终端并排或叠放，窄屏采用上下布局。[MobileSessionTerminalLayoutSheet.tsx][o-term-layout] [MobileSessionActiveContent.tsx][o-active] [mobile-session-tab-rows.ts][o-tab-rows] | **未移植**。右侧内容每次只挂一个选中 TerminalPane。外层分栏只是列表与详情。[SessionDetailPage.ets][n-detail] [Index.ets][n-index] | 高。需要多个独立终端的生命周期、焦点、尺度和同时渲染。官方手机分栏未调用桌面的 `terminal.split`。 | P2 进阶扩展 |
| 自定义快捷键、命令栏和设置 | 修饰键锁定、方向键、键位重排、自定义组合键/脚本，主机保存快捷命令，终端字体与显示密度可调。[TerminalShortcutSettings.tsx][o-term-shortcuts] [MobileSessionAccessoryKeys.tsx][o-term-keys] [mobile-quick-command-operations.ts][o-term-quick] [TerminalFontSettings.tsx][o-term-font] | **部分实现**。固定方向键、Ctrl+C、Tab、Esc 和基础终端显示选项。缺自定义、组合键锁定和跨端快捷命令同步。[TerminalPane.ets][n-terminal] | 中。前半可本地 ArkUI 持久化，主机同步才需 `settings.getTerminalQuickCommands/updateTerminalQuickCommands`。 | P1 高频高价值 |

### 通知、系统能力及其他模块

| 功能点 | 官方源码与实现 | OrcaNext 现状 | 具体差距与移植依赖 | 优先级 |
| --- | --- | --- | --- | --- |
| 推送、前台通知、测试通知 | 原生推送登记、续租、前台桌面通知订阅、错过事件补查与过期提示清理，还有系统显示测试。桌面或 Orca 推送服务协作，设置可选择通知交付方式。[notifications.tsx][o-notifications] [push-registration.ts][o-push] [desktop-notification-channel.ts][o-notify-channel] | **未移植**。连接服务可恢复订阅，没有通知接收、登记、设置或通知展示入口。[OrcaClientService.ets][n-service] [SettingsPage.ets][n-settings] | 高。先做运行时在线通知和持久游标，再验证 Harmony Push Kit 及 Orca 主机/推送后台能否路由到鸿蒙设备。 | P0 核心刚需（在线提醒/补取）／P1 高频高价值（系统推送） |
| 未读计数、前后台同步与定位 | 首页跨主机汇总未读，读状态变化后清理对应提示，原生设置可控制 iOS 角标。开应用/切前台恢复数据，通知导航可定位电脑、工作区和指定会话窗格。[app-icon-badge.ts][o-notify-badge] [use-open-notification-route.ts][o-notify-route] [desktop-notification-events.ts][o-notify-dismiss] [use-app-leaves-foreground.ts][o-app-foreground] | **部分实现**。读取列表未读和归档状态。EntryAbility 切前台通知连接层恢复，没有通知入口、系统角标、通知跳转和跨端清理。[EntryAbility.ets][n-ability] [HostSession.ets][n-host-session] [WorkspaceListPage.ets][n-workspaces] | 中至高。统一工作区/会话定位、补取去重、按主机关联未读。页面路由不能只传一个会话 ID。 | P0 核心刚需 |
| 深链、剪贴板与分享 | 原生分发配对、Bot/分享等链接，通知可打开会话。文件页与手机桥支持系统打开、图片操作和文件分享，聊天/诊断可复制。[+native-intent.tsx][o-intent] [BotLinkRouter.tsx][o-bot-link] [use-native-verbs.ts][o-verbs] [MobileFileExplorerPanel.tsx][o-file-panel] | **部分实现**。配对 Want、配对粘贴、诊断复制、消息和代码块复制已有。业务深链、剪贴板图片及系统文件分享缺少入口。[EntryAbility.ets][n-ability] [PairingSheet.ets][n-pair] [ConnectionDiagnosticsSheet.ets][n-diag] [ChatMarkdown.ets][n-markdown] | 中。补路由的主机/会话范围，附件分享走鸿蒙系统组件。 | P1 高频高价值 |
| Usage 用量与账户 | 首页按电脑/提供商展示账户、额度窗口与刷新时间，账户 Web 页提供登录、切换及用量详情。调用 `accounts.*` 与 `agentSession.accountUsage` 等。[MobileHomeUsageTab.tsx][o-usage] [accounts.web.tsx][o-accounts] [MobileAccountsScreen.tsx][o-account-screen] | **未移植**。现有设置没账户或配额页面。[SettingsPage.ets][n-settings] | 中至高。先做可读的账户与用量，分清不同模型、账户、时间窗口和主机。 | P1 高频高价值 |
| Automations 自动化 | 首页概览和主机 Web 页支持排程、查看最近执行、立即运行、编辑启停、删除。Bot 也有自动化页签。[MobileHomeAutomationsTab.tsx][o-auto-tab] [automations.web.tsx][o-auto] [MobileAutomationsScreen.tsx][o-auto-screen] [MobileBotAutomationsTab.tsx][o-bot-auto] | **未移植**。无自动化入口和 RPC。[Index.ets][n-index] [RuntimeRpc.ets][n-rpc] | 中至高。先只读列表/执行结果与立即运行，后续做计划、并发运行反馈和失败恢复。 | P2 进阶扩展 |
| 内置浏览器预览 | 会话可挂主机浏览器页签，手机显示 screencast，转发手势与键盘输入，并处理对话框、后退、刷新、网页权限等。画面源在主机。[MobileSessionActiveContent.tsx][o-active] [MobileBrowserPaneView.tsx][o-browser] [use-mobile-browser-interactions.ts][o-browser-input] | **未移植**。标签页可识别 browser 类型并提示，缺可显示资源的组件。[SessionDetailPage.ets][n-detail] | 高。需要画面二进制传输、坐标变换、帧确认、多种输入和主机能力。 | P2 进阶扩展 |
| 外观、终端、聊天、语音、排障等设置 | 原生设置路由及子页负责外观、通知、终端字体/键位、原生聊天、浏览器与语音，主机页另有账户、MCP 和更新管理。[settings.tsx][o-settings] [native-chat-settings.tsx][o-chat-settings] [browser-settings.tsx][o-browser-settings] [mcp.web.tsx][o-mcp] [voice-settings.tsx][o-voice] | **部分实现**。颜色模式、连接偏好/诊断、版本说明，终端页有部分即时选项。[SettingsPage.ets][n-settings] [TerminalPane.ets][n-terminal] | 低至高。独立的字体/主题简单，登录、MCP 与更新分别有主机和组件依赖。 | P2 进阶扩展 |
| Web Shell 更新、页面能力桥 | 原生外壳取得桌面的 bundle 资源、版本和路由清单，原生桥做受页面授权的系统能力和 RPC 转发。[MobileWebShellScreen.tsx][o-shell] [mobile-web-page-routes.mjs][o-routes] [bridge-host-requests.ts][o-bridge] | **未移植**。ArkUI 直接建页。[Index.ets][n-index] | 高。可复用协议与交互设计。移植原生能力无需实现官方 Web View 资源分发。 | 暂不建议 |

### 平板、折叠屏与 2-in-1

| 功能点 | 官方源码与实现 | OrcaNext 现状 | 具体差距与移植依赖 | 优先级 |
| --- | --- | --- | --- | --- |
| 宽屏列表 + 详情 | 窗口尺寸决定紧凑/宽屏布局。Web 主机根页按外壳授予的主机区域决定绘制列表或详情占位，键盘、安全区域和侧栏空间走独立布局层。[responsive-layout-metrics.ts][o-layout] [h/\[hostId\]/index.web.tsx][o-host] [host-stack.web.tsx][o-host-stack] [side-rail.tsx][o-side-rail] | **部分实现**。有 compact / medium / expanded、侧栏和详情、可拖分隔线、宽窗口侧轨。[WindowLayout.ets][n-window] [Index.ets][n-index] | 中。补各业务页的主从保持、会话内第二层分栏、宽窄切换的焦点与路由记忆。 | P2 进阶扩展 |
| 折痕及鼠标键盘 | 折痕模型把区域分成双侧并传给 Web 页面。代码有终端按键栏、聊天硬键盘组合键、终端与远程网页的鼠标选择/拖动/右键支持。[fold-division.ts][o-fold] [use-fold-split.web.ts][o-web-fold] [MobileNativeChatComposerField.web.tsx][o-field] [MobileSessionAccessoryKeys.tsx][o-term-keys] [mouse-click-drag.ts][o-terminal-mouse] [use-mobile-browser-interactions.ts][o-browser-input] | **部分实现**。能检测折叠显示模式、折痕、键盘和系统标题按钮，主要靠避让落在一侧。界面有焦点/hover，多数动作仍点按菜单，暂无统一组合键和场景右键映射。[WindowSafeArea.ets][n-safe-area] [WindowLayout.ets][n-window] [Index.ets][n-index] | 中至高。先补输入焦点与鼠标菜单，再测跨铰链布局。网页右键是传给远程浏览器的行为，不代表所有官方列表都有统一鼠标菜单。 | P2 进阶扩展 |
| 拖拽重排 | 官方分隔线之外，队列、Bot 列表和终端快捷键有各自拖拽重排，拖拽时协调滚动／锁定，涉及主机同步的场合才发 RPC。[MobileNativeChatQueuedMessages.tsx][o-queue] [MobileBotsReorderSheet.tsx][o-bot-reorder] [TerminalShortcutSettings.tsx][o-term-shortcuts] [DragReorderList.tsx][o-drag] | **部分实现**。已有布局分隔线拖动。业务列表没有拖动重排。[Index.ets][n-index] | 中。先确定业务串行写顺序和拒绝回滚，再提供键盘可操作的替代按键。 | P2 进阶扩展 |

## 4. 各级页面的组件和交互

下表记录第 1 节的基线页面。「功能差」指缺少数据或可完成的操作。「交互差」指列表、输入、反馈或导航上的具体区别。

| 页面层级 | 官方界面和手势 | OrcaNext 的同一入口 | 功能差与交互差 |
| --- | --- | --- | --- |
| 启动 → 首页 | 原生 Feed 有标题、按参与程度排序的区段、活跃摘要和设备行。底栏切 Feed / Bots / Agents / Usage / Automations，下拉刷新，随页面提供新增入口，主机行长按进操作菜单。[MobileHomeScreen.tsx][o-home] [MobileHomeFeedTab.tsx][o-feed] [host-list-action-sheet-actions.ts][o-host-actions] | 首页列主机、近期工作区和配对入口。底栏切首页与 Bot。电脑动作点按行尾菜单。[Index.ets][n-index] [HomePage.ets][n-home] | **功能差**是缺活动、配额、自动化和任务数据，所以信息密度低。**交互差**是原生下拉、收展标题与长按触发入口。 |
| 配对 → 配对确认 → 诊断 | 有专用相机对准区、粘贴 Sheet、失败状态恢复页、配对确认以及连接日志/故障引导。[pair-scan.tsx][o-pairscan] [pair-confirm.tsx][o-pairconfirm] [connection-log.tsx][o-log] | ArkUI 配对 Sheet 调系统扫码或粘贴输入，错误可再扫。诊断 Sheet 展示状态、重连和复制。[PairingSheet.ets][n-pair] [ConnectionDiagnosticsSheet.ets][n-diag] | **功能差**是记录化日志、主机编辑与新版配对状态。**交互差**是扫码、确认、失败与返回入口的分层，保留上一次方式作为重试。 |
| 主机 → 工作区列表 | Web 主机页顶部菜单、搜索/筛选与桌面同步视图，区段可折叠。行有图标、来源、PR/状态、lineage，需要时长按动作。**左滑置顶或取消，右滑已读或未读**。有刷新控件和零结果/待创建行。[h/\[hostId\]/index.web.tsx][o-host] [host-workspace-list.tsx][o-host-list] [WorktreeListRow.tsx][o-worktree-row] [workspace-options-sheet.tsx][o-views] | 搜索框、筛选 Sheet、仓库折叠。工作区行点按进入详情，更多按钮内手动刷新。[WorkspaceListPage.ets][n-workspaces] | **功能差**是缺行写操作、分类数据、创建状态和 PR 摘要。**交互差**是下拉刷新、长按、滑动与滚动/横向返回的冲突处理。 |
| 工作区 → 会话外框 | 顶部会话标题与操作可切到文件、Git、历史等，标签侧栏/抽屉承载新建、切换、状态、分栏和关闭，支持会话标签滑动切换。[h/\[hostId\]/session/\[worktreeId\].web.tsx][o-session] [MobileSessionHeader.tsx][o-session-header] [MobileSessionSidebar.tsx][o-session-sidebar] [use-mobile-session-tab-swipe.ts][o-tab-swipe] | 详情顶部有刷新与标签切换，底部 Sheet 列可用标签，现有 Chat/PTY 切换可用。[SessionDetailPage.ets][n-detail] [DetailHeader.ets][n-detail-header] | **功能差**是缺创建/关闭/改名和侧栏项目。**交互差**是需要重复打开 Sheet 找标签，缺统一过渡、关闭后的焦点与滑动切换。 |
| 会话 → 聊天正文与输入 | 消息、流式工具组、审批、问题、队列和状态条各占明确区域。输入栏随运行状态切换发送、停止与话筒。菜单适配触屏与硬键盘，消息菜单可确认回退再编辑。[h/\[hostId\]/session/\[worktreeId\].web.tsx][o-session] [MobileNativeChatComposer.tsx][o-composer] [MobileNativeChatComposerSendSlot.tsx][o-send-slot] [use-mobile-native-chat-prompt-slot.ts][o-prompts] [MobileNativeChatQueuedMessages.tsx][o-queue] [MobileNativeChatMessageActionsSheet.tsx][o-msg-actions] [MobileNativeChatComposerField.web.tsx][o-field] | 虚拟列表、用户气泡、Markdown 与折叠、回到底部、一个输入栏加设置/附件/话筒。[ChatPane.ets][n-chat] [ChatMessage.ets][n-message] [ChatComposer.ets][n-composer] | **功能差**是权限、提问、生成控制和队列造成底部缺主要状态信息。**交互差**是行距、引用/菜单锚点、长消息操作、输入焦点与键盘遮挡。 |
| 会话 → 终端 | xterm 全屏画布，跟随、缩放、选择、方向键及快捷栏。字宽和行高决定 PTY 行列，宽窗口可并排看两个终端。[TerminalWebView.web.tsx][o-term-web] [terminal-web-document-mount.ts][o-xterm] [MobileSessionAccessoryKeys.tsx][o-term-keys] [MobileSessionTerminalLayoutSheet.tsx][o-term-layout] | 等宽文本列表、按钮发送和若干固定控制键，可自动跟随与读旧内容。[TerminalPane.ets][n-terminal] [TerminalBuffer.ets][n-terminal-buffer] | **功能差**是缺 ANSI 游标与网格、尺寸同步、多窗格。**交互差**是触屏选择、键盘停靠、长按连发和快捷键布局，这些在终端引擎接好后才能细测。 |
| Bot → 对话或群聊 → Items | 首页／主机按 Bot 与群分区，展开聊天树与搜索，对话行可长按。群有线程、回复 Sheet、成员和审批区，Items 有进度与状态操作面板。[MobileHomeBotsTab.tsx][o-bots-tab] [MobileBotChatTree.tsx][o-bot-tree] [MobileBotChatDelete.tsx][o-bot-delete] [h/\[hostId\]/group/\[groupId\].web.tsx][o-group] [h/\[hostId\]/items/\[worktreeId\].web.tsx][o-items] | Bot 页切电脑和 Bot 后列对话，点开是只读 ChatPane。[BotConversationsPage.ets][n-bots] [Index.ets][n-index] | **功能差**是会话发消息、群、任务项和管理均缺。**交互差**是旧对话浏览只能从列表进入，缺行菜单与搜索定位。 |
| 工作区 → 文件、Git、评审 | 独立 Web 路由，文件/目录列表与预览，Git 有 Changes/Commits/PR 导航，评审页可跳文件、看检查与评论。[h/\[hostId\]/files/\[worktreeId\].web.tsx][o-file-route] [h/\[hostId\]/files/preview/\[worktreeId\].web.tsx][o-preview-route] [h/\[hostId\]/source-control/\[worktreeId\].web.tsx][o-sc] [h/\[hostId\]/review/\[worktreeId\].web.tsx][o-review] | 只支持聊天内收到的 Diff 文本，其他非 Chat/PTY 标签提示暂不支持。[SessionDetailPage.ets][n-detail] [ChatMessage.ets][n-message] | **功能差**为主。新增页面后再补切换页签、回滚提示、详情抽屉、检查/评论入口和阅读位置保留。 |
| 设置 → 通知 / Usage / Automations | 原生设置有各类分项。用量支持主机选择与刷新。自动化的列表、详情和表单按路由分开。[settings.tsx][o-settings] [notifications.tsx][o-notifications] [MobileHomeUsageTab.tsx][o-usage] [automations.web.tsx][o-auto] | 主题选择、连接诊断与版本说明。[SettingsPage.ets][n-settings] | **功能差**为主。列表分组与弹层可沿用 ArkUI 体系。 |
| 横屏 / 折叠 / 键鼠 | 主机区域与会话可分栏或接管，折痕与键盘空间由外壳传入。键盘能控制输入和终端，拖拽重排与右键语义按具体组件处理。[h/\[hostId\]/index.web.tsx][o-host] [host-stack.web.tsx][o-host-stack] [use-fold-split.web.ts][o-web-fold] [MobileSessionAccessoryKeys.tsx][o-term-keys] [use-mobile-browser-interactions.ts][o-browser-input] | 可调的列表/详情宽度、侧轨与折痕避让，部分 hover、焦点及可访问性标签。[Index.ets][n-index] [WindowSafeArea.ets][n-safe-area] | **交互差**是跨折痕同时使用两侧、焦点回到正确窗格、列表重排、鼠标与面板快捷键。**功能差**是多 PTY 或多业务面板的并行展示。 |

## 5. 分批补齐建议

这是基线审计提出的开发顺序。各批已交付的范围和验收状态见开头的 [当前对齐情况](#当前对齐情况)。

| 顺序 | 要交付的功能 | 完成标志 |
| ---: | --- | --- |
| 1 | **P0 在已有工作区新建 Agent 会话** | 从手机选工作区、Agent 和初始模型并进入可发消息的新会话。主机已创建但回执丢失时能恢复到同一会话。 |
| 2 | **P0 处理审批与提问** | 打开「需要处理」能批准/拒绝，能提交选择或文字回答。桌面先回答时，手机卡片能正确收起。 |
| 3 | **P0 停止生成和继续** | 生成中有停止按钮，停下后状态准确。主机支持时能继续中断的工作。 |
| 4 | **P0 新建工作区并启动任务** | 从已有仓库与默认基线建工作区，进入新会话。回执丢失可核对。 |
| 5 | **P0 待处理 Agent 首页与在线通知** | 主页能看到跨电脑待审批/待答、运行中、已完成。通知进入目标会话，重新上线补取，已读状态同步。 |
| 6 | **P1 消息队列、编辑和发送结果确认** | Agent 忙时可排队，能看、改或取消待发内容。弱网后可查是否已经发出，避免重复。 |
| 7 | **P1 Bot 发消息和 Items** | 从 Bot 列表开一条可写对话，从 Items 查看问题、留言并改任务状态。 |
| 8 | **P1 可交互终端** | 能开、改名和关闭终端，用颜色与光标还原常见全屏 TUI，转屏后远端收到尺寸。 |
| 9 | **P1 文件、Git/PR 与工作区整理** | 能引用文件、看改动及 PR 检查结果，长按/滑动置顶和标读。支持从聊天工具结果跳到单文件 Diff。 |
| 10 | **P1 系统推送** | 经平台和 Orca 服务联调后，后台可收到待处理通知并打开会话。与前台通知共用去重和未读游标。 |

1. **第一批 · P0 远程接管**（1–5）。先让当前工作区能开会话、答问题、停任务，再接新建工作区和同一个会话标识驱动的待处理入口。第一批用标准结构化会话和单主机常用流程验证，扩展远程执行目标时复用同一调用形态。
2. **第二批 · P1 日常可用**（6–10）。先把消息对账、Bot 可写会话、终端与文件/PR 只读连起来。系统推送单独核对主机和鸿蒙平台。若后端需要适配，前台订阅及重连补取本身已有独立价值。
3. **第三批 · P2 扩展**。再补群聊、复杂文件写入、嵌入浏览器、多终端布局、自动化、用量账户和连接器管理。独立工作区归档/恢复随官方移动端协议开放情况决定。ArkUI 业务目标不需要先实现官方页面资源分发。

## 基线审计范围

基线审计记录了 537 个官方方法、26 个 OrcaNext 已接入方法和 511 项差集。真机验收和后续交付情况见[当前对齐情况](#当前对齐情况)。

[r-home]: https://github.com/real-LEONEAST/OrcaNext/blob/7222d71879c96e080fbc1b6ee5d49db2eb3795c6/entry/src/main/ets/ui/HomePage.ets
[r-feed]: https://github.com/real-LEONEAST/OrcaNext/blob/7222d71879c96e080fbc1b6ee5d49db2eb3795c6/entry/src/main/ets/app/AgentFeed.ets
[r-session]: https://github.com/real-LEONEAST/OrcaNext/blob/7222d71879c96e080fbc1b6ee5d49db2eb3795c6/entry/src/main/ets/ui/SessionDetailPage.ets
[r-rpc]: https://github.com/real-LEONEAST/OrcaNext/blob/7222d71879c96e080fbc1b6ee5d49db2eb3795c6/entry/src/main/ets/rpc/RuntimeRpc.ets
[r-chat]: https://github.com/real-LEONEAST/OrcaNext/blob/7222d71879c96e080fbc1b6ee5d49db2eb3795c6/entry/src/main/ets/ui/ChatPane.ets
[r-input]: https://github.com/real-LEONEAST/OrcaNext/blob/7222d71879c96e080fbc1b6ee5d49db2eb3795c6/entry/src/main/ets/ui/ChatRichInput.ets
[r-trees]: https://github.com/real-LEONEAST/OrcaNext/blob/7222d71879c96e080fbc1b6ee5d49db2eb3795c6/entry/src/main/ets/ui/WorkspaceListPage.ets
[r-tools]: https://github.com/real-LEONEAST/OrcaNext/blob/7222d71879c96e080fbc1b6ee5d49db2eb3795c6/entry/src/main/ets/ui/WorkspaceTools.ets
[r-bots]: https://github.com/real-LEONEAST/OrcaNext/blob/7222d71879c96e080fbc1b6ee5d49db2eb3795c6/entry/src/main/ets/ui/BotConversationsPage.ets
[r-groups]: https://github.com/real-LEONEAST/OrcaNext/blob/7222d71879c96e080fbc1b6ee5d49db2eb3795c6/entry/src/main/ets/ui/BotGroupsPage.ets
[r-automation]: https://github.com/real-LEONEAST/OrcaNext/blob/7222d71879c96e080fbc1b6ee5d49db2eb3795c6/entry/src/main/ets/ui/AutomationsPage.ets
[r-terminal]: https://github.com/real-LEONEAST/OrcaNext/blob/7222d71879c96e080fbc1b6ee5d49db2eb3795c6/entry/src/main/ets/ui/TerminalPane.ets
[r-usage]: https://github.com/real-LEONEAST/OrcaNext/blob/7222d71879c96e080fbc1b6ee5d49db2eb3795c6/entry/src/main/ets/ui/AccountUsageSheet.ets

[o-mobile]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/README.md
[o-conf]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app.json
[o-catalog]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/shared/rpc-contract/rpc-params-catalog.generated.ts
[o-routing]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/main/runtime/rpc/server/runtime-rpc-mobile-method-routing.ts
[o-shell]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mobile-web-shell/MobileWebShellScreen.tsx
[o-routes]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/config/scripts/build/mobile-web-app/mobile-web-page-routes.mjs
[o-bridge]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mobile-web-shell/host-bridge/bridge-host-requests.ts#L57
[o-verbs]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mobile-web-shell/bridge/native-capabilities/use-native-verbs.ts#L184
[o-unsub]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/transport/rpc/rpc-client-server-subscription.ts
[o-gold]: https://github.com/stablyai/orca/tree/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/rpc-foundation/goldens/
[o-home]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/home/MobileHomeScreen.tsx#L220
[o-feed]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/home/tabs/MobileHomeFeedTab.tsx#L103
[o-agents]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/home/tabs/MobileHomeAgentsTab.tsx#L85
[o-bots-tab]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/home/tabs/MobileHomeBotsTab.tsx
[o-usage]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/home/tabs/MobileHomeUsageTab.tsx
[o-auto-tab]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/home/tabs/MobileHomeAutomationsTab.tsx
[o-pairscan]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/pair-scan.tsx
[o-pairconfirm]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/pair-confirm.tsx
[o-intent]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/+native-intent.tsx
[o-pair-race]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/pairing/pairing-candidate-race.ts
[o-pair-recover]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/pairing/mobile-relay-pairing-recovery.ts
[o-pair-key]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/pairing/mobile-device-key-registration.ts
[o-host-actions]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-list-action-sheet-actions.ts
[o-host-edit]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/h/[hostId]/edit.tsx
[o-server]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/worktree/execution-hosts/server-workspace-operations.ts
[o-log]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/connection-log.tsx
[o-protocol]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/components/host-connection/HostProtocolGate.tsx
[o-updates]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/identity/updates/HostUpdatesSection.tsx
[o-host]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/h/[hostId]/index.web.tsx
[o-host-list]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/workspace-list/host-workspace-list.tsx
[o-views]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/workspace-options/workspace-options-sheet.tsx
[o-sidebar-op]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/sidebar-feed/host-sidebar-feed-operations.ts
[o-worktree-row]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/worktree/row-presentation/WorktreeListRow.tsx#L66
[o-writes]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/workspace-actions/use-host-worktree-row-writes.ts
[o-tree-actions]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/workspace-actions/use-workspace-row-menu-actions.ts
[o-new-route]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/h/[hostId]/new-workspace.web.tsx
[o-new-screen]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/new-workspace/NewWorkspacePageScreen.tsx
[o-new-rpc]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/new-workspace/creation/mobile-workspace-create-operations.ts
[o-tree-delete]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-screen/workspace-actions/use-host-worktree-delete.ts
[o-row-filter]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/worktree/workspace-list/workspace-row-filtering.ts
[o-archive]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/main/runtime/rpc/methods/workspaces/worktree-archive-methods.ts#L12
[o-admission]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/project-admission/project-admission-operations.ts
[o-sc]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/h/[hostId]/source-control/[worktreeId].web.tsx
[o-sc-panel]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/MobileSourceControlRoutePanel.tsx
[o-git-rpc]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/git/mobile-git-mutation-operations.ts
[o-review]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/h/[hostId]/review/[worktreeId].web.tsx
[o-review-screen]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/MobileDiffReviewRouteScreen.tsx
[o-pr-tab]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/source-control/review/pull-request/PrTabScreenView.tsx
[o-file-route]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/h/[hostId]/files/[worktreeId].web.tsx
[o-file-panel]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/explorer/MobileFileExplorerPanel.tsx
[o-preview-route]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/h/[hostId]/files/preview/[worktreeId].web.tsx
[o-preview]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/files/MobileFilePreviewScreen.tsx
[o-tasks]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/h/[hostId]/tasks.web.tsx
[o-tasks-screen]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/tasks/MobileTasksScreen.tsx
[o-new-tab]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/tabs/MobileNewTabSheet.tsx
[o-new-agent]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/agent-launch/use-mobile-new-tab-agent-options.ts
[o-structured-create]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/agent-session/mobile-structured-create-operations.ts
[o-session-native]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/h/[hostId]/session/[worktreeId].tsx
[o-session]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/h/[hostId]/session/[worktreeId].web.tsx
[o-active]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/MobileSessionActiveContent.tsx
[o-composer]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/composer/MobileNativeChatComposer.tsx
[o-held-picks]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/session-options/use-mobile-structured-held-option-picks.ts
[o-permission]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/prompts/MobileNativeChatPermission.tsx
[o-ask]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/prompts/MobileNativeChatAsk.tsx
[o-prompt-rpc]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/prompts/use-mobile-structured-prompt-responses.ts
[o-prompts]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/prompts/use-mobile-native-chat-prompt-slot.ts
[o-send-slot]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/composer/delivery/MobileNativeChatComposerSendSlot.tsx
[o-queue]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/queued-messages/MobileNativeChatQueuedMessages.tsx
[o-offline-queue]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/queued-messages/MobileNativeChatOfflineQueue.tsx
[o-queue-controls]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/input/queued-messages/use-mobile-structured-queued-message-controls.ts
[o-msg-actions]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/message-actions/MobileNativeChatMessageActionsSheet.tsx
[o-rewind]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/message-actions/MobileNativeChatRewindDialog.tsx
[o-send-recorded]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/composer/delivery/mobile-structured-send-recorded-read.ts
[o-agent-history]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/h/[hostId]/agent-history/[worktreeId].web.tsx
[o-commands]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/composer/commands/use-mobile-structured-session-commands.ts
[o-field]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/composer/field/MobileNativeChatComposerField.web.tsx
[o-chat-attachments]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/composer/attachments/MobileNativeChatComposerAttachments.tsx
[o-mic]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/composer/dictation/MobileNativeChatComposerMic.tsx
[o-voice]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/voice-settings.tsx
[o-chat-message]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/messages/MobileNativeChatMessage.tsx
[o-toolrun]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/tool-results/MobileNativeChatToolRun.tsx
[o-chat-diff]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/tool-results/MobileNativeChatDiffCard.tsx
[o-chat-rollup]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/transcript/tool-results/MobileNativeChatTurnDiffRollup.tsx
[o-bot-tree]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/MobileBotChatTree.tsx
[o-bot-delete]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/MobileBotChatDelete.tsx
[o-bot-open]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/bot-chat-tab-open.ts
[o-bot-rpc]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-sheet-operations.ts
[o-bot-first]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/native-chat/MobileBotFirstScreen.tsx
[o-items]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/h/[hostId]/items/[worktreeId].web.tsx
[o-items-screen]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/MobileBotItemsScreen.tsx
[o-items-rpc]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/items/bot-item-operations.ts
[o-group]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/h/[hostId]/group/[groupId].web.tsx
[o-group-screen]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/MobileBotGroupChat.tsx
[o-group-rpc]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/bot-group-operations.ts
[o-bot-new]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/MobileNewBotSheet.tsx
[o-bot-panel]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/MobileBotPanel.tsx
[o-bot-settings]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/MobileBotSettingsTab.tsx
[o-tab-write]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/tabs/mobile-session-tab-write-operations.ts
[o-term-session]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/session/mobile-session-terminal-operations.ts
[o-term-web]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/webview/TerminalWebView.web.tsx
[o-xterm]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/document/terminal-web-document-mount.ts
[o-term-host]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/host-operations/mobile-terminal-operations.ts
[o-term-layout]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/session/pane-layout/MobileSessionTerminalLayoutSheet.tsx
[o-tab-rows]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/tabs/mobile-session-tab-rows.ts
[o-term-shortcuts]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/shortcuts/settings/TerminalShortcutSettings.tsx
[o-term-keys]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/session/accessory-keys/MobileSessionAccessoryKeys.tsx
[o-term-quick]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/quick-commands/mobile-quick-command-operations.ts
[o-term-font]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/preferences/settings/TerminalFontSettings.tsx
[o-notifications]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/notifications.tsx
[o-push]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/notifications/push-registration.ts
[o-notify-channel]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/notifications/foreground-delivery/desktop-notification-channel.ts
[o-notify-badge]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/notifications/push-registration/app-icon-badge.ts
[o-notify-route]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/notifications/navigation/use-open-notification-route.ts
[o-notify-dismiss]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/notifications/dismissal/desktop-notification-events.ts
[o-app-foreground]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mobile-web-shell/session/use-app-leaves-foreground.ts
[o-bot-link]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/BotLinkRouter.tsx
[o-accounts]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/h/[hostId]/accounts.web.tsx
[o-account-screen]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/accounts/MobileAccountsScreen.tsx
[o-auto]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/h/[hostId]/automations.web.tsx
[o-auto-screen]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/automations/MobileAutomationsScreen.tsx
[o-bot-auto]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/MobileBotAutomationsTab.tsx
[o-browser]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/browser/pane-view/MobileBrowserPaneView.tsx
[o-browser-input]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/browser/page-interaction/use-mobile-browser-interactions.ts
[o-settings]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/settings.tsx
[o-chat-settings]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/native-chat-settings.tsx
[o-browser-settings]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/browser-settings.tsx
[o-mcp]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/app/h/[hostId]/mcp.web.tsx
[o-layout]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/layout/responsive-layout-metrics.ts
[o-host-stack]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/navigation/host-stack.web.tsx
[o-side-rail]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/layout/side-rail.tsx
[o-fold]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/layout/fold-division.ts
[o-web-fold]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/layout/use-fold-split.web.ts
[o-terminal-mouse]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/terminal/document/surface-input/mouse-click-drag.ts
[o-bot-reorder]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/bots/MobileBotsReorderSheet.tsx
[o-drag]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/components/reorder/DragReorderList.tsx
[o-session-header]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/MobileSessionHeader.tsx
[o-session-sidebar]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/tabs/MobileSessionSidebar.tsx
[o-tab-swipe]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/session/tabs/use-mobile-session-tab-swipe.ts
[n-index]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/pages/Index.ets
[n-rpc]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/rpc/RuntimeRpc.ets#L416
[n-options]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/rpc/ChatComposerOptions.ets
[n-service]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/app/OrcaClientService.ets#L260
[n-relay]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/session/RelaySession.ets#L216
[n-host-session]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/session/HostSession.ets#L186
[n-store]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/storage/HarmonyStores.ets
[n-ability]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/entryability/EntryAbility.ets
[n-home]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/ui/HomePage.ets
[n-pair]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/ui/PairingSheet.ets
[n-diag]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/ui/ConnectionDiagnosticsSheet.ets
[n-settings]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/ui/SettingsPage.ets
[n-workspaces]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/ui/WorkspaceListPage.ets
[n-detail]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/ui/SessionDetailPage.ets
[n-detail-header]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/ui/DetailHeader.ets
[n-chat]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/ui/ChatPane.ets
[n-composer]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/ui/ChatComposer.ets
[n-message]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/ui/ChatMessage.ets
[n-markdown]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/ui/ChatMarkdown.ets
[n-attach]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/ui/ChatAttachmentPicker.ets
[n-dictation]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/ui/ChatDictation.ets
[n-detail-state]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/ui/models/DetailState.ets
[n-terminal]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/ui/TerminalPane.ets
[n-terminal-buffer]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/ui/models/TerminalBuffer.ets
[n-bots]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/ui/BotConversationsPage.ets
[n-window]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/ui/theme/WindowLayout.ets
[n-safe-area]: https://github.com/real-LEONEAST/OrcaNext/blob/1be3d2f568ea419927ff5c0083f1f664d9d91964/entry/src/main/ets/ui/theme/WindowSafeArea.ets
