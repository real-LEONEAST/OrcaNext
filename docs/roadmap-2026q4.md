# OrcaNext 后续开发路线图（2026Q4 起）

> 制定日期：2026-12-14。
> 本仓库基线：`7222d71`（2026-12-06），另有工作区中已记录但未提交的 P1 改动。
> 上游基线：`stablyai/orca` 发布版 `v1.4.310`（2026-12-14）；上次完整巡检为 `v1.4.304`。
> 功能对照以 [官方移动版功能差异](official-feature-parity-gap.md#当前对齐情况) 为准；本文只回答「接下来做什么、按什么顺序、怎么验收」。
> 与社区客户端 PodPilot 的对比见 [PodPilot 对比](podpilot-comparison.md)。

## 1. 上游对齐策略

### 结论：不做全量对齐

不建议把目标设为「补齐上游移动端的全部 RPC 和页面」。理由有三条：

1. **高频路径已覆盖。** 配对、多主机、工作区浏览、Agent 会话与审批、消息队列、Bot 群聊与任务项、自动化、用量、终端、远程浏览器、在线通知补取都已有实现。继续铺 RPC 的边际收益快速下降。
2. **上游手机端的更新方式决定了无法继承。** `v1.4.309`、`v1.4.310` 的发布说明多次写明：手机端改动「更新桌面端并重开手机应用即可生效，无需商店更新」。这是 Web Shell 页面资源下发（`mobileWeb.bundle.*`）带来的能力，纯原生 ArkTS 客户端拿不到，每一项都要单独移植并真机验收。
3. **原生移植的成本集中在验收，不在编码。** 每个交互都要真机 + 真实 Orca 主机验证，尤其审批竞态、断线补发、多主机一致性和宽屏分栏。

### 做法：锁定 tag，季度巡检，只接三类改动

- **基线锁定**：以 `v1.4.310` 为新基线，沿用 [上游协议巡检](upstream-protocol-patrol.md) 的表格格式，每季度产出一份巡检报告。
- **只接三类**：
  1. **破坏性协议变更**：参数改名、必填字段、能力位门控导致现有功能失效。
  2. **已实现模块的交互修正**：例如手机聊天消息操作、审批卡布局、未读与通知行为。
  3. **明确高频的新能力**：有真实使用诉求、且能在两台设备上验收。
- **当前待办**：
  - `P1-3` 设备钥注册：**设备名上报已接**（`crypto/DeviceKey.ets`，在 `pairing.device-key.v1` 能力下注册 `deviceLabel`，鉴权仍用 token）；**设备钥鉴权尚未切换**。2026-12-15 重配对后桌面已显示真实机型名。
  - `agentSession.respondToApproval` 的 `feedback`、`respondToQuestion` 的 `attachments`，随「拒绝并说明」「回答带文件」交互一起做。
  - 每次巡检复核能力位声明，坚持「只声明真正实现的项」。

## 2. 路线图总表

优先级取向：**鸿蒙体验差异化 + 可上架** 优先于继续扩功能面。

| 批次 | 主题 | 关键交付 | 验收 | 依赖 |
| --- | --- | --- | --- | --- |
| 0 | 基线收尾 | 提交 P1 工作区改动，跑测试，记录构建产物 | 工作树干净，测试通过 | 无 |
| 1 | 通知闭环 | 系统通知 + 点击深链 + 应用角标 + 去重 | 前台/后台/冷启动 × 双主机 | 通知权限 |
| 2 | 实况窗 | 运行中/待审批实况窗，带降级 | 有权益与无权益两态 | AGC 权益 |
| 3 | 安全与合规 | 应用锁、隐私同意、日志 opt-in | 冷启动/回前台/拒绝路径 | 生物识别权限 |
| 4 | 国际化与演示模式 | 主流程文案资源化、演示数据 | 中英文切换、截图脱敏 | 无 |
| 5 | 分发与门禁 | CI 构建测试、Release 说明、上架清单 | CI 绿灯，产物可安装 | 签名与账号 |
| 6 | 私网直连（调研） | 可行性报告 | 报告评审通过 | 许可与体积评估 |

## 3. 分批细节

### 第 0 批：基线收尾

**目标**：让后续改动有干净的起点。

- 提交工作区中 `P1-1`（Needs You 能力位）与 `P1-2`（终端 `intent: 'user'`）的改动，提交信息沿用现有风格（如 `fix: ...` / `feat: ...`）。
- 运行 `npm --prefix tests test`，确认 167 项协议测试通过。
- 记录 `devecocli build` 产物路径与哈希，写入巡检或发布记录。
- **验收**：`git status` 干净；测试通过；构建成功。
- **回滚**：无（仅提交与记录）。

### 第 1 批：通知闭环（最高优先）

**目标**：Agent 需要人处理时，离开应用也能收到系统通知；点通知能直达对应会话。

**改动范围（预估）**：

- `entry/src/main/ets/app/AgentFeed.ets`：在现有 `acceptNotifications` 去重与游标基础上，增加「需要我处理」事件的系统通知投递；通知与角标合并写入，避免逐条调用系统接口。
- `entry/src/main/ets/app/` 新增通知投递模块（局部采用特性目录，如 `notify/`）：封装 `@kit.NotificationKit` 的发布、取消、角标设置。
- `entry/src/main/ets/entryability/EntryAbility.ets`：处理冷启动 `want` 与 `onNewWant` 两条通知点击路径。
- `entry/src/main/ets/pages/Index.ets`：复用 `SessionRoute`（host + worktree + session）完成定位；离线通知已处理的提示沿用现有 `agentProblem` 文案。
- `entry/src/main/ets/ui/SettingsPage.ets`：增加「系统通知」开关与说明，和已有「离线通知」（主机推送）区分。

**规则**：

- 通知只含通用提醒与必要标识，不出现工作区名、机器名和聊天内容。
- 角标数来自统一未读游标，不在通知路径里二次统计。
- 通知权限已在 `HarmonyPushDevice.ets` 中有运行时请求，复用它，不新增重复请求。

**验收**：

- 前台：只更新应用内活动，不弹系统通知。
- 后台/锁屏：收到通知，点击后定位到正确主机的正确会话。
- 冷启动：杀进程后点击通知，进入应用并定位成功。
- 双主机：两台主机同时有待处理时，角标与点击目标不串。
- 断线重连：补取的事件不重复弹通知。

**风险与回退**：通知点击路由依赖会话标题与工作区映射，主机数据缺失时降级到会话列表；开关可一键关闭，关闭后行为与当前版本一致。

**落地记录（2026-12-14）**：

- 新增 `app/AgentNotify.ets`（系统通知、角标、开关持久化）与 `app/AgentNotifyHint.ets`（路由编码、稳定通知 ID）。
- `AgentFeed.ets` 增加只对实时事件触发的通知回调（补取事件不弹通知），并支持按会话清理提醒。
- `EntryAbility.ets` 增加前台标记、通知点击 Want 解析；`Index.ets` 处理冷启动/热启动点击，等待主机连接后定位会话。
- `SettingsPage.ets` 增加「系统通知」开关，显示系统授权状态。
- 验证：`devecocli build` 成功；协议与通知测试 169 项通过（新增 2 项）；模拟器安装启动 Smoke PASS。
- 验证（2026-12-14 晚）：配置调试签名后生成 `entry-default-signed.hap`，已在 MateBook Pro S 上安装并启动成功（Smoke PASS）。
- 修正（2026-12-14，`a1a7883`）：通知权限改为「主机就绪后才询问、且跨启动只问一次」；角标改为串行队列并按期望值应用，关闭通知时不再写入角标。`devecocli check arkts` 无错误，`devecocli build` 成功，`npm --prefix tests test` 173 项通过。
- 待办：后台/冷启动点击与双主机角标仍需真实 Orca 主机复验。签名步骤与 AGC 权益说明见 [签名、安装与实况窗权益](signing.md)。

### 第 2 批：实况窗

**目标**：运行中任务与待审批在系统实况窗中可见。

- 新增 `liveview/` 特性模块，跟踪「运行中 / 待审批」两类状态，数据源与第 1 批统一。
- 未获得权益或系统不支持时，**自动降级**为本地通知，不报错、不空白。
- **验收**：有权益设备显示实况窗并能跳转；无权益设备回退为通知；任务结束自动收起。
- **风险与回退**：权益申请周期不可控，本批可独立于其他批次暂停；降级路径必须默认可用。

**落地记录（2026-12-14）**：

- 新增 `app/AgentLiveView.ets`：`canIUse('SystemCapability.LiveView.LiveViewService')` 判定系统能力，前台才创建，`isLiveViewEnabled()` 判定用户开关，运行中/待处理变化时 `startLiveView` → `updateLiveView`，空闲或退出时 `stopLiveView`（`keepTime: 0` 立即收起）。
- 点击动作复用通知的 `orcanextAgent` 路由参数，点击实况窗直达对应主机会话；无目标时只打开应用。
- 失败降级：`1003500005`（未获权益）与 `1003500004`（开关关闭）只记录一次状态、不再重试，通知与角标路径不受影响；`1003500009/1003500010`（已结束）下次前台重新创建。
- `EntryAbility` 注入 `LocalStorage('orcaAgentLiveView')` 并在 `onDestroy` 收起；`Index` 在角标更新和回前台时同步实况窗；设置页新增「实况窗」状态行。
- 场景值当前取 `TIMER`（计时），开通权益时 `event` 必须与 AGC 获批场景一致，只需改 `AgentLiveView.ets` 的 `SCENE_EVENT`。
- 验证：协议与实况窗测试 178 项通过（新增 5 项）；`devecocli build` 成功。当前调试签名无实况窗权益，真机预期显示「未获实况窗权益」并走通知降级。
- 未完成：AGC 权益、正式权限与 Profile 重签需项目方账号操作（见 [签名、安装与实况窗权益](signing.md)），权益通过后再补真机展示验收。
- 申请底稿、文案、设计图与验收清单见 [实况窗权益申请材料](liveview-entitlement-application.md)。
- 决策（2026-12-15）：**不等 AGC 权益**。代码与降级路径已就绪，权益申请并行推进；后续以第 3 批优先，权益通过后只补一次真机展示验收。

### 第 3 批：安全与合规

**目标**：可对外分发的安全基线。

- **应用锁**：新增 `security/` 模块，默认关闭；开启后冷启动与后台回前台需生物识别解锁；识别失败保留重试与切换系统密码的兜底。
- **隐私同意**：首次启动展示隐私政策与用户协议，同意后本地持久化（`HarmonyStores.ets` 同级的偏好存储）；拒绝则退出，设置中提供再次查看入口。
- **诊断日志**：默认关闭（opt-in），导出前脱敏主机名、Token、会话标题。
- `entry/src/main/module.json5`：按需新增生物识别权限并在运行时请求；`resources/base/element/string.json` 补充权限用途文案。
- **验收**：冷启动锁定、回前台重锁、关闭开关后不锁定；首次安装必现隐私页，二次启动不再出现；日志关闭时无敏感落盘。
- **风险与回退**：应用锁可能影响通知点击后的直达体验，需在解锁后再恢复目标路由；开关关闭即回到当前行为。

**落地记录（2026-12-15）**：

- 新增 `security/SecurityPreferences.ets`：隐私同意版本、应用锁、诊断日志三个本地开关统一存放，默认全部关闭。
- 新增 `security/AppLock.ets`：`userAuth` 人脸/指纹/锁屏口令（ATL2）验证；开启前先验证一次，退后台即锁定，验证通过才解锁；关闭开关立即生效。
- 新增 `ui/PrivacyConsentPage.ets`：首次启动展示隐私政策与用户协议，同意后写入本地版本号，拒绝则退出应用。
- 新增 `ui/AppLockPage.ets`：全屏锁屏遮罩，进入即拉起系统认证，失败可重试。
- `EntryAbility.ets` 启动时读取安全偏好并写入共享存储，退后台时置锁；`Index.ets` 在内容层之上显示隐私页与锁屏页。
- `ConnectionDiagnostics.ets` 增加全局 opt-in 记录开关，关闭时不收集任何事件；导出仍只含固定阶段与耗时。
- `SettingsPage.ets` 增加「应用锁」「诊断日志」开关与「隐私政策」入口。
- `module.json5` 新增 `ohos.permission.ACCESS_BIOMETRIC` 及用途文案；`string.json` 增加 `biometric_permission_reason`。
- 验证（2026-12-15）：`npm --prefix tests test` 183 项通过（新增 5 项安全测试）；在 DevEco 为新包名重新自动签名后，正式 `devecocli build` 成功。
- 冒烟（2026-12-15，MateBook Pro S，包名 `com.leoneast.orcanext`）：安装启动 Smoke PASS；首启出现隐私政策与用户协议，同意后进入首页；设置页显示「应用锁 已关闭」「诊断日志 已关闭」与「隐私政策」入口；点应用锁能拉起系统人脸/指纹/密码验证（未完成验证，开关保持关闭）。冷启动锁定与回前台重锁仍待启用应用锁后复验。
- 提交：`feat: add app lock, privacy consent and opt-in diagnostics`；包名与 AGC 记录见 `chore: register com.leoneast.orcanext and record live view application`。

### 第 4 批：国际化与演示模式

**目标**：可对外展示、可长期维护。

- **i18n**：先迁导航、首页、设置、会话主流程到 `resources/base|zh_CN|en_US/element/string.json`；分批替换，禁止一次性全量改动；保留中文默认。
- **演示模式**：内置固定脱敏样例（主机、工作区、会话、Bot），仅在设置中显式开启，开启时不发起真实 RPC。
- **验收**：中英文切换无截断；演示模式下截图不含真实名称；关闭演示模式后数据立即恢复。
- **风险与回退**：字符串资源迁移回归面大，按页面批次提交，每批单独验收。

**落地记录（2026-12-15，i18n 第一批）**：

- 新增 `resources/en_US/element/string.json`，与 `base` 保持同一套 key（85 条），新增 `tests/resources.test.mjs` 校验 key 对齐、无重复、无空值，并抽查英文确实翻译。
- 新增 `ui/models/Localized.ets`：给只能接收 `string` 的组件（`IconListRow`、`PageTitle`、菜单项、toast）解析资源。
- 已迁移：底部/侧边导航、首页标题与空态、电脑菜单、设置页全部条目与开关状态、实况窗状态、Agent 动态标题与常见错误提示、`Chrome` 的返回/重试/慢响应提示。
- 验证：`npm --prefix tests test` 185 项通过（新增 2 项）；`devecocli build` 成功；已安装启动 Smoke PASS。设备当前锁屏，英文界面与实际换语言未做视觉确认。
- 第二批（2026-12-15）：会话外壳已迁移——`SessionDetailPage`（标签类型/状态、关闭与重命名提示、浏览器与终端错误、空态）、`AgentFeedSection`（状态与分组、未读、空态）、`ChatComposer`（上传状态、发送方式、按钮语义）。新增约 120 条 key，仍保持中英对齐。
- 第三批（2026-12-15）：`ChatPane` 已迁移——会话命令、发送/停止/续接错误、附件与剪贴板提示、待发队列全部操作、选项面板、待处理请求与历史加载。新增约 120 条 key。
- 第四批（2026-12-15）：`WorkspaceListPage` 已迁移——分组/排序/筛选、整理与休眠、搜索、空态与错误提示。新增约 65 条 key。
- 已迁移补充（2026-12-15）：`WorkspaceTools`、`TerminalPane`、`AutomationsPage`、`BotConversationsPage`、`BotItemsPage`；新增应用内语言切换（跟随系统/中文/English）。
- 已迁移补充（2026-12-15）：`BotGroupsPage`、账号用量、Agent 历史/启动、连接诊断、离线推送弹窗；新增 `DemoShowcasePage` 演示模式（设置入口、固定脱敏样例、无 RPC）。
- 已迁移补充（2026-12-15）：`BrowserPane`、`PairingSheet`、`ChatMessage`、`ChatPromptCard`、`WorkspaceCreateSheet`、`ChatDictation`、`ChatMarkdown`。
- 模型层已接入 `Localizer`（启动时绑定 `resourceManager`，测试环境回退中文）：`Presentation`、`Theme`、`SessionManagement`、`AgentLiveView`、`ChatComposerOptions` 已迁移。
- 收尾完成（2026-12-15）：`PrivacyConsentPage`、`AppLockPage`、`DetailHeader`、`HarmonyPush` 状态与测试结果、`ConnectionDiagnostics` 枚举展示、`BotItemMail` 动作展示全部接入资源；协议枚举值与内部比较保持中文不变，只在展示层翻译。
- 结果：用户可见文案已全部资源化（中文 base + 英文 en_US），模型层通过 `Localizer` 在无资源环境回退中文；188 项测试通过，`devecocli build` 成功。
- 语言行为：应用跟随系统语言，中文环境使用 `base`（中文）资源；要看英文需把系统/应用语言切到 English，或在后续批次加应用内语言选择。

### 第 5 批：分发与质量门禁

**目标**：让构建与发布可重复。

- 新增 `.github/workflows`：`ohpm install` → `hvigorw assembleHap --no-parallel` → `npm --prefix tests test`；失败即红灯。
- Release 附带 HAP、校验文件与「重签安装」说明（沿用 README 现有口径）。
- 列出 AppGallery 上架交付物清单：隐私声明、权限用途说明、商店截图（用演示模式生成）、应用信息与资质。**资质与账号由项目方提供，不在本仓库内保存。**
- **验收**：CI 绿灯；Release 产物可安装；清单逐项有负责人。

**落地记录（2026-12-15）**：新增 .github/workflows/build.yml（self-hosted harmonyos runner、ohpm install、hvigorw assembleHap --no-parallel、
pm --prefix tests test）与 docs/release-checklist.md（发版、Release 内容、AppGallery 交付物、回滚）。CI 需项目方提供 runner 与 DEVECO_SDK_HOME 后才能实际亮绿灯。
- **风险与回退**：CI 环境与本地 DevEco 版本需对齐；流水线可先只做构建与测试，不自动发布。

### 第 6 批（调研，不承诺排期）：私网直连

**目标**：解决「手机与电脑不在同一局域网」的连接问题。

- 在现有 `transport/Transport.ets` 抽象上评估 tsnet / UU 端口映射作为独立可选模块。
- 前置产出：可行性报告（许可证、包体增量、主机构建要求、与 Orca 主机的协作方式、失败降级）。
- **明确约束**：模块与核心解耦，不进入核心 MIT 层；报告通过评审后才排期实现。

**落地记录（2026-12-15）**：产出 docs/private-network-transport.md，对比 tsnet、UU 隧道、自建 STUN/TURN 的许可、体积、账号依赖与降级；结论为暂不实现，触发条件为至少 3 个真实诉求。

## 4. 非目标

以下事项明确不做，除非出现新的真实需求：

- 复刻官方 Web Shell 与页面资源分发（`mobileWeb.bundle.*`）。
- 补齐上游 537 个 RPC 的全量清单。
- Git 暂存/提交/推送/切分支、PR 评论与合并、多 PTY 并排、复杂文件写入（先只读）。
- 在核心层引入非 MIT 二进制或闭源依赖。
- 引入 pnpm 单仓与整套上游桌面代码。

## 5. 风险与依赖

| 风险 | 影响批次 | 应对 |
| --- | --- | --- |
| AGC / Push Kit 权益与签名未就绪 | 1、2、5 | 第 1 批只用本地通知，不依赖 Push Kit；实况窗做降级；上架清单提前准备 |
| 上游协议漂移 | 全部 | 季度巡检；能力位只声明已实现项 |
| 通知路由依赖主机数据完整性 | 1 | 缺数据时降级到会话列表，不静默失败 |
| i18n 全量迁移回归面大 | 4 | 按页面分批，每批独立验收 |
| tsnet 许可与体积不确定 | 6 | 先出报告，不预置实现 |
| 16GB 开发机资源紧张 | 全部 | 构建统一 `--no-parallel`，避免并行重任务 |

## 6. 验收节奏

每批结束必须留下四项证据，并写回本文对应小节：

1. `devecocli check arkts`（涉及 `.ets` 时）。
2. `devecocli build` 成功。
3. `npm --prefix tests test` 通过（涉及协议或模型时）。
4. 真机冒烟（至少一台手机；宽屏相关批次加平板或 2in1）。

汇报沿用 AGENTS.md 的三段式：**已完成 / 未完成 / 下一步建议**。

> 相关文档：[PodPilot 对比](podpilot-comparison.md)、[功能差异清单](official-feature-parity-gap.md)、[上游协议巡检](upstream-protocol-patrol.md)、[鸿蒙离线通知](harmony-push.md)、[界面设计与分轮验收](ui-top-down-redesign.md)。
