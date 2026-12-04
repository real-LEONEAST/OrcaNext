# OrcaNext 顶层界面审计与重构方案

2026-12-04 · 阶段 5 实机验收后 · 送审 Harmony Architect · 鸿蒙开发总监

## 评审结论

OrcaNext 已有多电脑连接、工作区、Agent 对话、Bot 回看与终端等业务能力。当前界面的主要问题是**导航、状态和管理操作每进一层就重新占一排，正文和列表总在让位**。工作区首条记录前有约 280 vp 的固定控件与间距。会话又叠加分支、连接状态、标签、模式切换，消息与输入区被进一步挤压。建议用一套原生 ArkUI 导航壳统一电脑上下文、页面返回和安全区，手机优先显示当前任务，平板与 MateBook Pro S 让列表和详情真正并列。

源码证实工作区首屏被 `repo.list` 和 `worktree.list` 的整组完成条件阻塞，在途读取也缺少连接代次隔离。也证实默认已选中「全部」时，再点「全部」是空操作。验收包中点击后出内容的具体因果仍需用同构建版本与时序日志锁定。第 3 节给出可复现的路径、能排除的解释和修复验收办法。

这次审计以 OrcaNext `72ccfb576199fd1472ca2631af82fb37e3b8bb5b` 和上游 `stablyai/orca` 的 `main` 提交 **`5750a0949f70cc6571123ff0de04af830b0e61a4`** 为基线。上游通过仓库外浅克隆取得，提交时间为 `2026-12-04T09:24:31Z`。`mobile/` 是官方移动端的构建源码。验收使用的 APK 与配对电脑实际下发的页面包版本需另行核对，因此以下结论属于固定源码快照审计。 [上游提交][up-commit]、[移动端源码][up-mobile]

## 1. 官方移动端逐级拆解与本地对照

### 顶层入口与交付形态

官方根路由 `/` 指向 `MobileHomeScreen`。根层是 Expo Router 的 Stack。首页内部有自有底栏，默认 `Feed`，另有 `Bots`、`Agents`、`Usage`、`Automations`。首次打开的分区继续挂载，切换能保留列表状态。Android 在其他首页分区按返回先回 `Feed`。`Feed` 放已配对电脑、活跃 Agent/Bot 等摘要，齿轮进入独立设置栈。工作区走 `/h/<hostId>`，详情走 `session/<worktreeId>`，Bot 单体可进专用会话，群聊走 `group/<groupId>`。终端是会话中的内容页签。抽屉/Sheet 用于会话侧栏、筛选、上下文操作等，宽屏另有宿主工作区侧栏。 [根栈][up-root]、[首页路由][up-index]、[首页状态与入口][up-home]、[首页 Tab][up-home-tabs]、[宿主布局][up-host-layout]

这个提交的 Android/iOS 原生路由对工作区、会话、Bot 群聊使用 `MobileWebShellScreen`。审计从 `.tsx` 路由追到同级 `.web.tsx` 及实际内容组件，再区分原生壳的连接/加载界面和页面本身的状态。原生壳检查桌面能力和页面包，等待页面首帧，传入安全区、折叠分隔与键盘信息，并协调栈返回。官方会话中少数 `.tsx` 只是入口，阅读它们无法看到实际会话排版。OrcaNext 的设计沿用本地 ArkUI 和现有 RPC 接口。 [工作区入口与页面][up-host-native]、[工作区 Web 路由][up-host-web]、[会话原生入口][up-session-native]、[会话 Web 路由][up-session-web]、[群聊原生入口][up-group-native]、[群聊 Web 路由][up-group-web]、[原生页面壳][up-web-shell]

### 页面对照

| 层级 | 官方原版结构、手势与状态 | OrcaNext 阶段 5 | 设计差距与拟议改法 |
| --- | --- | --- | --- |
| 启动、未配对首页 | Splash 协调启动恢复，进入默认 Feed。首次空态交代桌面设置入口，下方给扫码和粘贴。读取电脑与零电脑是独立状态，Feed 设置入口在各状态都能找到。 | `EntryAbility` 并行启动服务和加载 `Index`。初始化用大字应用名加 `Notice`，失败提示退出重开。无电脑时首页统计仍占一排，卡片提示后再点添加。 | 一个启动骨架与一个带主次按钮的首次空态。已配对启动直接显示保存的电脑和连接进度，连接尝试在行内更新。 [官方启动][up-root]、[Feed][up-feed]、[首次空态][up-pair-empty] |
| 扫码、粘贴、确认、首次引导 | `/pair-scan` 是带扫描框的相机页，处理权限拒绝、转系统设置、粘贴、失败重试。Deep link 经 `/pair` 到 `/pair-confirm` 预览目标并确认。扫码/确认有独立连接状态、触感反馈和有限等待；成功按已完成步骤进入首次引导或主机。 | `Index` 大 Sheet 放扫码、剪贴板按钮、常驻文本域、地址/通道/备注与配对按钮。用 ScanKit 系统扫码，支持粘贴与深链，Sheet 在配对中锁定关闭；失败以正文红字提示。 | 扫码为主操作，粘贴走紧凑 Sheet，解析后给同一确认摘要。保留 ScanKit、`PasteButton`、手输与安全确认；区分无效、过期、权限不足、连接失败，配对成功后定位到该电脑。 [扫码][up-scan]、[深链入口][up-pair]、[确认][up-confirm]、[首次引导][up-onboarding] |
| 首页与多电脑 | Feed 用分组和轻量电脑行，机器图标、名称、连接与最近活动紧邻。点行进主机，长按/动作入口管理，支持下拉刷新。连接中、凭证暂不可用、未配对、常离线/同网限定、缓存计数各有文案；失败/删除确认在上下文层处理。有可用电脑时才给新工作区快捷入口。 | `HomePage` 有 30 fp 的 `OrcaNext` 标题、主题菜单、在线计数与添加按钮。`HostCard` 每台重复名称/IP、连接徽记、两大入口、通道选择、断开/重连/删除和错误，卡片占高随主机数线性增加。 | 首页显示名称、有效状态与可用的次要摘要，整行可进工作区。设置与添加顶栏化，管理项收进每行菜单和电脑详情。列表与详情沿用同一个电脑上下文。 [Feed][up-feed]、[电脑行][up-desktop-row]、[电脑动作][up-home] |
| 电脑的 Repo / Worktree 与搜索筛选 | 紧凑 `HostScreenHeader`、可滚动内容标题、工作区分组列表，以及含搜索、视图选项和新建入口的底部操作区。视图选项 Sheet 管分组、排序、项目、状态等，列表里有分组折叠、仓库/分支/Agent 状态标记。支持下拉刷新，长按操作；支持权限时横滑标为已读/未读或置顶。区分初读、刷新、离线带旧数据、清除筛选/搜索、读取失败与重试。 | `WorkspaceListPage` 依次显示大返回标题、横滑主机切换、状态加「刷新 / 重连 / Bot 对话」三个同排按钮、搜索框、横滑仓库按钮。正文每条卡片重复仓库、名称、状态、分支、路径、`›`。搜索仅过滤当前拿到的目录，截断提示独占一行。连接失败和读失败有提示，缓存展示受页面状态与聚合读取约束。 | 工作区常态只保留一行电脑/标题与搜索筛选入口。搜索按需出现，仓库从分组和筛选 Sheet 可达。用轻分隔的两行工作区行，名称优先，分支/状态次之，路径入详情。数据有截断时标明搜索范围。 [工作区页面结构][up-host-view]、[工作区顶栏][up-host-header]、[底部操作区][up-host-bottom]、[列表与状态][up-workspace-list]、[视图选项][up-workspace-options]、[工作区行手势][up-worktree-row] |
| Bot 列表 | 首页 Bots 分区汇总多电脑的个体和群组，行内用头像/群成员、电脑上下文及活动状态。长按菜单处理管理项，能创建时才出现新建动作；无 Bot、离线、暂停和需要升级时有针对性入口。电脑目录内也可出现 Bot 行。 | `BotConversationsPage` 先定一台电脑，`bots.list` 后自动选上次/首个 Bot，再取 `bots.chats`。页面堆标题、主机横条、连接状态、Bot 横条、对话卡片。支持等待、重连、错误重试、未启用、无 Bot、无对话。 | 一级「Bot」入口先落到当前电脑的可扫描 Bot 列表，电脑筛选用同一顶栏入口。Bot 详情中单独呈现主对话/历史对话。可跨主机切换须便捷，聚合查询及群聊写入受当前 RPC 能力约束。 [Bot 分区][up-bot-tab]、[Bot 行][up-bot-row]、[工作区列表][up-workspace-list] |
| Bot 对话详情 | 单体 Bot 入口走所属工作区会话，可呈现初始化步骤、权限/用量或登录引导。群聊为专页，含群头部、消息流、线程回复、成员/上下文和受能力约束的输入/审批区；已打开房间保留对话，失联时可恢复。 | 列表通过 `@Link openChat` 切为 `ChatPane(readOnly: true)`，顶栏只是换标题，主机条和连接徽记还在。会话依 ID 拉历史/订阅，只有阅读、展开、复制等能力。 | 使用统一消息详情壳，顶栏显示 Bot 身份和实际可用状态，访问历史不丢列表位置。只读会话给低噪音提示；有写入能力和协议证据后再评审群聊、发送与审批。 [首页 Bot 跳转][up-home]、[Bot 首次会话][up-bot-first]、[群聊][up-bot-group]、[群聊房间][up-bot-room] |
| 会话入口、顶栏与标签 | 详情路由到会话 Surface。状态区分连接、离线/最近标签、读取、慢读可重试和无标签。单行 `NavBar` 放返回/展开侧栏、活动标签的名称与类型、标签选择、更多。可在标题区滑动切标签，也可打开侧栏/选择列表；`paneKey` 更新既有页面，避免选标签时重开整页。 | `SessionDetailPage` 有 24 fp 大标题、分支/连接行、横滑标签卡及 Chat/终端切换行，仅单活动 Pane。对无页签、有页签但不可用、断连、同步失败有基础状态。选标签以目标 key 重新挂载 Pane。 | 顶栏留一条稳定的活动会话行，分支和完整路径放进工作区信息。标签入口常可达，横划只绑定标题区域并给按钮备选，返回恢复工作区筛选/滚动。 [会话入口][up-session-native]、[顶栏][up-session-header]、[读取状态][up-session-states]、[会话主体][up-session-surface] |
| Agent 消息流、Markdown 和操作卡 | 聊天画布贯穿头部与正文。用户消息有独立浅填充，Agent 回复按排版、时间及操作区组织。Markdown 走专门组件，代码、工具运行组、推理摘要、逐文件 Diff 有各自展现；长按/按钮打开操作，查看历史和回到最新有专门控件。权限和提问有可交互卡且取决于主机授权与活动请求。 | `ChatPane` 已有尾部/向前分页、流式合并、复制、底部跟随。`ChatMessage` 每条默认卡片含角色与复制，Markdown 支持基本块/行内格式、横滚代码和复制；工具/思考等多用同一折叠壳或文本。模型权限菜单调整设置，与处理某次权限申请是两个功能。 | 以连续阅读为主。Agent 正文平铺，用户气泡有节制。按类别设计可折叠工具、推理和单文件 Diff；缺结构化字段时显示原始摘要。权限确认仅对当前活动、身份绑定且已授权的 RPC 行为生效。 [消息分派][up-chat-message]、[Markdown][up-chat-md]、[工具运行组][up-tool-run]、[Diff][up-diff]、[权限控件][up-permission] |
| 输入区 | 独立 Composer 含正文、附件、模型/权限/命令菜单与发送状态。键盘抬起时输入区紧贴可用边界。有能力时显示运行中操作、排队、语音等。附件和辅助菜单由当前会话持有。 | `ChatComposer` 常用控件分布在横滑配置、附件、58 vp 编辑框与 42 vp 操作行；模型/权限、附件挑选上传、离线中文听写、发送已有实现。无写权限禁发，Bot 回看隐藏输入栏。 | 空草稿时保留一行输入和最小操作，输入到多行上限后区内滚动，模型/权限折入可读小菜单。附件有上传/失败/撤销状态，切标签保留草稿并按会话隔离。 [官方 Composer][up-composer] |
| 终端 | 终端是会话 Pane。xterm 文档负责栅格、选区、触摸、字体/配色与滚动；Pane 管焦点、分屏和键盘避让，可配置快捷键/字号。引擎起不来有重载覆盖层，旧 Pane 可保留回滚。 | `TerminalPane` 读历史并订阅，`TerminalBuffer` 去控制序列后以等宽 `Text` 列出最多 1500 行。有字号、回底部、清本地屏、快捷键行、命令提交、错误提示。当前没有移动 viewport 所需的二进制终端帧和完整 PTY 渲染语义。 | 先收紧标题/快捷键/输入，突出连接或失败状态，保留文本终端能力。完整 ANSI、终端 resize 和全屏 TUI 作为带协议与渲染验证的单独决议。 [官方终端 Pane][up-terminal-pane]、[xterm 容器与重载][up-terminal-web] |
| 设置、外观、连接与诊断 | 设置是独立栈，分组入口含外观、终端字体/键位、聊天、语音、浏览器、通知、故障排查、关于。外观含跟随系统/浅/深与其他显示偏好。电脑动作可进指定电脑的连接日志，显示当前/候选路径与诊断记录。连接路径、凭证状态和诊断按电脑组织。 | 主题挤在首页标题右侧。每台带 Relay 的电脑在大卡片上直接 `Select` 自动/仅 LAN/仅中转。其他屏仅错误/通道提示。当前无独立设置或可浏览的诊断流。 | 设置端放外观和关于，连接偏好留在电脑级菜单/二级页面。诊断显示路径、阶段、耗时、最近错误与重试，复制时脱敏。终端设置跟随终端能力，保留阶段现有操作。 [设置菜单][up-settings]、[外观][up-appearance]、[故障排查][up-troubleshoot]、[连接日志入口][up-log]、[日志分析][up-diagnostics] |
| 平板、折叠与 2-in-1 | 按可用窗口尺寸判断宽布局，宽阈值 700、短边至少 600。宿主宽屏侧栏可收起/拖宽，详情有最小宽 320，折痕可作为列间空隙，并协调页面壳与原生壳仅一边拥有列表。 | `contentMaxWidth` 在 ≥840 vp 时限制到 800 vp，`Index` 居中。用户仍只能看当前页面，切列表会释放详情组件。 | 以实际可用宽度选单列、两列或导航栏+主从三列。详情、列表、焦点与查询状态跨宽度保留。 [上游尺寸策略][up-responsive]、[宿主分栏][up-host-layout] |

### 官方视觉证据与本地症结

| 视觉要素 | 官方源码证据 | OrcaNext 拟议视觉规格 |
| --- | --- | --- |
| 浅色基底 | 屏幕 `#FFFFFF`、面板 `#FAFAFA`、抬升面 `#F5F5F5`、主字 `#0A0A0A`、次字 `#525252`、行线 `#D4D4D4`。设置用浅灰衬白分组，聊天底为白。 | 从现有青灰底里收掉层层嵌套的面。以近白内容面、微灰侧栏和薄分隔建立层级，蓝色仅给主动作、链接、选中。 |
| 深色基底 | 屏幕 `#0A0A0A`、面板 `#171717`、抬升面 `#262626`、主/次文字 `#FAFAFA` / `#ACACAC`。边线约 7% 白，聊天 `#161616`、Composer `#1F1F1F`。终端另有配色。 | 保留 OrcaNext 的蓝灰个性，拉开画布/抬升面/选择底，去掉普通行的闭合描边。终端可独立深色，系统栏跟实际后景。 |
| 字号与留白 | `NavBar` 高 52，顶栏主/副文字 16/12，行标题 15/20 行高，次文 13/18，Chat 正文 16/23，代码 14/20。常用间距 4、8、12、16、24，普通行用细线或留白，Sheet 与必要卡片才有边界。 | 提议 56 vp 顶栏、18 fp 标题、15–16 fp 行名与正文、12–13 fp 次文字；普通间距 4/8/12/16/24 vp，最小点击区 48×48 vp。两行工作区 60–68 vp 起，随字体增高。正文等宽代码块横滚。 |
| 形态与反馈 | 工作区/电脑/会话常用 Lucide 风格线性图标，首页 Tab 有专用选中图标与状态；按压、长按、手势皆有可见反馈。紧凑顶栏和按需 Sheet 把空间留给内容。 | `SymbolGlyph` 20–24 vp 统一返回、搜索、筛选、电脑、更多、发送等图形；提供读屏名称、键盘焦点/悬停与按压态。普通状态以点+短字表达；细线与选中底优先，层叠圆角留给浮层、输入器及结构化操作卡。 |

上游度量来自 React Native 主题与组件样式。ArkUI 尺寸为独立的评审提议。当前工程浅底 `#F4F6F9` / 描边 `#D8DFE9`，深底 `#12151B` / 描边 `#303B4B` 已有语义色，但 `CARD_RADIUS=18`、`CARD_PADDING=16`、`PAGE_GAP=14` 被大面积应用到首页、工作区、Bot 和提示。工作区五层的估算是 `44 + 40 + 42 + 44 + 38 + 4×14 + 16 = 280 vp`，仅到列表起点，错误和截断提示会再抬高。`‹` / `›` 属文本字符，基线与笔画受字体影响，`›` 和整卡边界同时出现也重复表达点击。重构优先合并这些控件层与重复元信息。 [上游主题][up-theme]、[52 高顶栏][up-nav]、[图标按钮][up-nav-button]、[本地主题常量](../entry/src/main/ets/ui/theme/Theme.ets#L3)、[本地浅色](../entry/src/main/resources/base/element/color.json)、[本地深色](../entry/src/main/resources/dark/element/color.json)、[工作区排布](../entry/src/main/ets/ui/WorkspaceListPage.ets#L188)、[返回字符](../entry/src/main/ets/ui/Chrome.ets#L91)

### 本地源码核对范围

以下文件计入本次审计，路径均相对于 `entry/src/main/ets/`。现有可用能力将作为后续实现和验收的回归基线。

| 文件 | 核对点 |
| --- | --- |
| `pages/Index.ets`、`entryability/EntryAbility.ets` | 条件渲染模拟路由、主机 key、硬件返回、配对 Sheet、服务与主题初始化、深链；窗口层未设置全屏/栏属性及监听。 |
| `ui/HomePage.ets`、`ui/Chrome.ets`、`ui/PairingSheet.ets` | 卡片与主机观察、共用标题/切换条/徽记/提示、原生扫码/粘贴及配对确认。 |
| `ui/WorkspaceListPage.ets`、`ui/BotConversationsPage.ets`、`ui/SessionDetailPage.ets` | 宿主选择、读取/恢复、工作区筛选、Bot 只读路由、页签订阅/快照及内容切换。 |
| `ui/ChatPane.ets`、`ui/ChatMessage.ets`、`ui/ChatComposer.ets` | 订阅、分页、滚动定位、读写能力、消息层级、附件、模型/权限菜单及草稿。 |
| `ui/ChatAttachmentPicker.ets`、`ui/ChatDictation.ets` | 系统文件/图库挑选、分段上传与取消，本地识别/音频释放与失败反馈。 |
| `ui/TerminalPane.ets`、`ui/models/TerminalBuffer.ets` | 首屏、订阅将输出入缓冲、去控制序列、滚动、快捷键和指令状态。 |
| `ui/models/ChatTimeline.ets`、`ui/models/ChatMarkdown.ets`、`ui/models/Presentation.ets` | 消息增量合并/渲染分段、Markdown 与代码块解析、连接/路径/错误文案。 |
| `ui/theme/Theme.ets`、`ui/theme/ThemeStore.ets` | 主题默认值/存储、系统资源颜色模式、现有宽度限制。 |

## 2. OrcaNext 原生导航与布局提案

### 页面关系

```text
首页 · 电脑 ── 选择电脑 ── 项目与工作区 ── 工作区详情 ── 当前会话
   │             └─────── 电脑管理 / 连接偏好 / 诊断           ├─ 会话切换 Sheet
   ├─ 添加电脑 ── 扫码或粘贴 ── 确认 ── 回到这台电脑          └─ 终端 Pane
   └─ 设置 ── 外观 / 关于 / 连接诊断入口
Bot ── 当前电脑的 Bot 列表 ── 主对话或历史 ── 对话详情
```

- **手机**采用首页「电脑」与「Bot」两个一级入口，设置从首页齿轮进入，Bot 可从一级入口直达。冷启动保留电脑入口和最近使用电脑的轻选中。电脑详情与对话深层路由由 `Navigation` / `NavPathStack` 承接系统返回和原生推入/退出，进入详情时让底部一级导航退出视野。关闭顺序为开放的 Sheet/菜单、当前详情、上一级列表。原生系统返回手势与横划标签间留出边缘区域。
- **工作区首屏**为 `返回 | 电脑名及在线标记（可展开） | 搜索 | 筛选/更多`。常态一行。打开搜索时顶栏可转成搜索，筛选 Sheet 显示全部/按仓库及可用状态，所有默认筛选本身无动作暗示。仓库分组可折叠，搜索/筛选有结果计数和可恢复的空态；下拉刷新只是辅助，首读自动发生。已读、置顶等写操作只在对应 RPC 已核对时呈现，更多菜单保留重试和连接详情。
- **列表主从**以窗口可用内容宽度和短边为准，提议 `<720 vp` 单列；`720–1039 vp` 可给列表 248–320 vp、详情至少 400 vp，通过原生 `Split` 展示；`≥1040 vp` 可加约 176 vp 侧边导航、272–336 vp 列表、余宽详情。宽度还须扣掉切口/折痕，手机横屏短边不足 480 vp 就用单列紧凑模式。双栏默认右侧为选择提示，左侧保留电脑范围、筛选和滚动位置。2-in-1 窗口允许拖动列宽，有最小宽约束、鼠标/触控、键盘可达焦点和右键等价操作。只有阅读正文内部可设舒适行宽，终端/列表占用可用列宽。
- **路由状态**将 `hostId`、`worktreeId`、`sessionId`、Bot 会话标识作为显式目标。列表搜索/筛选/位置按主机持有，草稿、工具展开和阅读锚点按会话持有。断开、删除或换电脑时对旧数据禁用写入。窗口拖窄/拖宽、折叠、主题切换不重新选择详情或启动重复 RPC。深链配对在服务就绪后投递；未完成的配对状态由 Sheet 和既有服务承接。

手机工作区参考布局（尺寸为评审目标）

```text
系统状态栏         背景延伸，内容避让
‹  工作区 · 电脑名 ▾                  搜索  筛选
───────────────────────────────────────────
仓库名 ▾                                     3
  工作区名称                              未读
  分支或正在运行的 Agent
  工作区名称
  分支
             ……内容可一直滚到末条……
系统手势区         页背景延伸，点击区避让
```

宽窗参考布局。右侧在选中工作区后显示其当前会话，切换会话只更新右侧。中列滚动与右侧阅读独立。

```text
系统窗框与状态区（按当前窗口模式）
┌────────────┬──────────────────────┬──────────────────────────────────┐
│ 电脑       │ 电脑名 ▾      搜索 筛选│ 工作区名 · 会话名 ▾         更多 │
│ Bot        │ 仓库 A               │                                  │
│            │   工作区 1            │ 消息流 / 终端                    │
│            │   工作区 2（选中）    │                                  │
│ 设置       │ 仓库 B               │                       输入与操作 │
└────────────┴──────────────────────┴──────────────────────────────────┘
```

## 3. 首次进入「项目与工作区」的源码定位

### 首次读取的完整路径

1. `EntryAbility.ets:26–35` 先存 client、置 ready 并连接保存的电脑。首页 `HomePage.ets:153–158` 从服务订阅快照，`89–92` 的工作区按钮只交主机与 `false` 给 `onOpen`。`Index.ets:75–85` 在赋 `host` 前先 `selectHost` 并把 `repoId` 清成 `''`，只有主机 `Idle`/`Failed` 才发起连接。`119–127` 按 `hostId` 建工作区，并把 `hostId` 作为 `@Prop`、`repoId` 作为 `@Link` 传入。反复返回本页会重新执行其挂载流程。 [Ability](../entry/src/main/ets/entryability/EntryAbility.ets#L26)、[首页入口](../entry/src/main/ets/ui/HomePage.ets#L88)、[父页面](../entry/src/main/ets/pages/Index.ets#L75)
2. `OrcaClientService.ets:99–114` 按 host 生成快照，`137–144` 仅在选中 ID 变化时发布；`199–205` 订阅时立即同步调用一次 listener，后续 `609–617` 广播变化。`531–550` 保存主机连接时先绑定 HostSession/RuntimeRpc，再等拨号；`596–605` 先写 session/rpc 再观察并发布。`HostSession.ets:238–247` 建立连接后才标记 `Connected`。因此先选择主机与后创建组件之间的那次通知已有同步读快照兜底。 [快照与发布](../entry/src/main/ets/app/OrcaClientService.ets#L99)、[同步观察](../entry/src/main/ets/app/OrcaClientService.ets#L199)、[绑定 RPC](../entry/src/main/ets/app/OrcaClientService.ets#L596)、[握手后的连接状态](../entry/src/main/ets/session/HostSession.ets#L238)
3. `WorkspaceListPage.ets:19–31` 初始连接 `Idle`、`refreshing=false`、`hasCatalog=false`。`33–53` 用同步快照/后续通知，接到首次 `Connected` 调 `refresh()`，连续相同 `Connected` 不重复触发。`62–85` 记录当前 generation 与仓库，打开 loading，按显式 host 拿 RPC，再查同仓库缓存与等待远端。`87–93` 只有当前 generation 才提交错误、撤销 loading；离开页面或变为非在线使旧 generation 失效。 [首次进入与退出](../entry/src/main/ets/ui/WorkspaceListPage.ets#L33)、[刷新](../entry/src/main/ets/ui/WorkspaceListPage.ets#L62)
4. `RuntimeRpc.ets:365–409` 每个 HostSession 的 `RuntimeRpc` 保持同仓库键缓存/在途 Promise；默认仓库 `undefined` 映射到 `''`。`399–403` 的 `Promise.all` 等 `repo.list`、`worktree.list` 均成功才写缓存和交付整个目录。`WorkspaceListPage.ets:97–102、232–236` 只有缓存/整组成功才置 `hasCatalog`，无缓存且 `refreshing` 时只渲染「正在读取工作区…」。`RpcConnection.ets:156、191–210、255–260` 普通调用默认 15 s，连接 keepalive 可延后单次计时，创建时有 120 s deadline。页面自己的首屏没有更早的慢读提示或可操作重试时限，且 `195–198` 在 refreshing 期间禁用了刷新。 [缓存和在途](../entry/src/main/ets/rpc/RuntimeRpc.ets#L365)、[首屏条件](../entry/src/main/ets/ui/WorkspaceListPage.ets#L229)、[RPC 超时](../entry/src/main/ets/rpc/RpcConnection.ets#L184)、[keepalive](../entry/src/main/ets/rpc/RpcConnection.ets#L250)

### 已证实的故障机制与验收包的证据缺口

| 证据 | 结论 |
| --- | --- |
| 冷缓存先返回 `worktree.list`，让 `repo.list` 挂起。 | **已经可显示的工作区被目录聚合挡住**。`Promise.all` 尚未完成，页面只能显示 spinner。等待中的刷新按钮被禁用。日志中若两项已完成但页面仍显示「正在读取」，应核对当时页面实例及 generation，并检查 ArkUI 的渲染提交。 |
| 默认进页后 `repoId=''`。`WorkspaceListPage.ets:142–151、220–223` 的「全部」调用 `selectRepo('')`，`104–110` 只在值不同时赋值并刷新。 | **已选中的「全部」不发 RPC，不推进 generation，也不写列表状态**。若点击前处于具体仓库，转到默认键会开启/复用另一组读取；如果已选「全部」，时间上伴随点击出现的数据可能是原请求此时完成，或验收包/渲染行为与当前基线有差异。 |
| 断连使页面 generation 自增，自动重连保留该机 `RuntimeRpc`（`OrcaClientService.ets:190–196、505–511`），新刷新仍以仓库键查 `catalogReads`（`RuntimeRpc.ets:393–398`）。 | **在途读取的去重范围未包含连接代次**。若新连接已发布而旧请求尚未清理，新一轮会等旧 Promise；旧拒绝可以被新一轮当成当前错误，随后同样 `Connected` 广播不会再自动读取。正常断连由 `RpcConnection.ets:324–349` 同步拒绝旧读，自动重拨经 `HostSession.ets:440–451` 调度并等待新链路就绪，旧 Promise 通常已清理。实机是否命中这个窗口须以事件时序核对。 [断连清理](../entry/src/main/ets/rpc/RpcConnection.ets#L324)、[重连调度](../entry/src/main/ets/session/HostSession.ets#L440) |
| 快速换仓时旧 generation 响应被丢弃。旧 `finally` 也无法关新轮 loading。离线分支会清 loading，离页直接失效。 | generation 是必要的过期响应保护。单靠删除它，可能让 A 电脑/仓库的晚响应盖住 B；当前源码也不存在「每次代次不匹配都永久卡 loading」的必然路径。筛选已失效回退「全部」会创建新一轮，需要让最后一轮独立收尾。 |

核对方法包括在 DevEco 自带 Node 中提取相同的工作区刷新、RuntimeRpc 缓存和观察方法，用受控 Promise 驱动三种路径。结果为「延迟 Repo 时工作区保持加载，已选全部无动作，两项完成后自动显示」「重连发生于旧请求尚未结束时复用在途读取，同状态通知不重试」「真正换仓后旧响应不覆盖当前列表」。该验证覆盖代码级状态迁移，模拟的重连通知刻意早于旧请求结算。另运行现有 `stage5b-ui.test.mjs`、`ui-models.test.mjs` 和 `integration.test.mjs`，29 项通过，覆盖目录缓存回归、Bot 历史、会话订阅和 UI 数据模型。当前可精确归因的是阻塞条件、对点击因果的排除及在途去重竞态。要定位实机所遇的单一触发机制，需同一验收包的构建标识，以及首进时 `repoId`、`host`、连接代次、页面生命周期、两项请求状态与渲染提交的相对时间。

### Round 1 修复设计

1. **用可观察的读取状态代替连接跳变隐式控制。** 路由显示时对当前主机/筛选执行一次 `ensureCatalog`，观察到已连接或新的连接代次再检查。同 scope 已有读则复用。快速切换、返回和重连用同一规则，每次对页面的状态提交校验 `hostId + repoKey + connectionEpoch + requestId` 与页面可见性。若新 `Navigation` 保留上一个目的地，生命周期改用目的地的显示/隐藏事件与销毁兜底，打开/关闭 Sheet 不重新发首读。
2. **分离列表主数据与仓库元数据。** 首屏 `worktree.list` 回来就展示条目，仓库名未读到时用普通名称/分支与中性分组；`repo.list` 回来补仓库名称、筛选与分组。缓存以 host、repo scope 标记来源，首屏先用同键缓存并后台刷新；失联仍可显示同主机已有数据及时间，标为只读。某一 RPC 失败时，列表与筛选各自有可用结果/重试策略。默认「全部」只是筛选值，刷新/重试走清晰入口。仓库是否已删须以最新成功仓库表判断，再原子回退到全部并触发一次读取。
3. **限定去重、入缓存和结束条件。** 用每次成功接通底层链路的稳定代次限定在途读取，增量提交拒绝旧代次。自动重连保留同主机最后可用快照，确保旧 in-flight 成功/错误和 `finally` 都无法影响新读；删除 pending 时核对仍是同一 Promise。慢读例如 4 s 给「电脑响应较慢」和可用操作；按 LAN/Relay 分配明确的界面时限（提议 20 s / 35 s，按测量复核），到点落可重试态。退出后晚结果可选择仅写入仍属于有效代次的缓存。手动重试和自动重连各有可控次数/去重，失败与空结果分别显示。
4. **以一次入口动作取证。** 在开发构建记录非敏感的页面实例、是否默认筛选、连接代次、请求开始/成功/失败与 UI 状态，工作区两项 RPC 分开打点。首进后保持无点击；若卡住再记录实际筛选、点击时刻、请求是否加发。记录构建标识、桌面版本以及走 LAN/Relay，避免包含桌面地址、凭证、路径或对话内容。成功/空/错误/离线都有可判定终点。

### Bot、会话和终端交叉检查

| 页面 | 代码级风险与处理 |
| --- | --- |
| Bot | `BotConversationsPage.ets:33–50` 同样依赖连接跃迁，`:58–90` 用 generation 防晚数据。前者自动触发，后者串行 `bots.list`→`bots.chats`，显示 Bot 选择器时聊天仍可能在读；首次没有缓存，读取失败有重试。选择同一 Bot 是空操作（`:93–97`）。无工作区聚合缓存复用，但有慢首读与上下文切换风险。分开 Bot 目录/选中对话读取，连接代次变化触发，等待可重试并保留合适的旧快照。 [Bot 读取](../entry/src/main/ets/ui/BotConversationsPage.ets#L33) |
| 会话 | `SessionDetailPage.ets:86–110` 类似挂载与断连失效。`:112–152` 先订阅再读 `session.tabs.list`，订阅给有效标签就能结束加载，缺首个事件时快照可兜底。订阅创建若同步抛错会跳过同一个 `try` 中的快照读取；流报错先更新 problem，loading 仍由快照/finally 收尾。建议分离读与订阅失败，处理 epoch/version，并给慢读重试和已渲染旧标签的断线提示。 [会话标签](../entry/src/main/ets/ui/SessionDetailPage.ets#L86) |
| Agent / 终端 Pane | `ChatPane.ets:63–125`、`TerminalPane.ets:39–94` 已用 `@Watch('syncConnection')` 与代次清理流。Chat 首读历史后再订阅，Terminal 流与读有兜底；切换路径需按 `(hostId, target)` 隔离。保持加载、错误、末页与流结束分别可见，回到老消息或终端回滚时异步追加不抢滚动/键盘焦点。 [聊天生命周期](../entry/src/main/ets/ui/ChatPane.ets#L63)、[终端生命周期](../entry/src/main/ets/ui/TerminalPane.ets#L39) |

## 4. HarmonyOS NEXT 窗口、主题和原生控件

DevEco Studio 的 `sdk/default/sdk-pkg.json` 标明 API 26 / `26.0.0.105`。项目的兼容下限为 `5.0.1(13)`，目标为 `26.0.0`，设备类型包含 `phone`、`tablet`、`2in1`。阶段 5 基线只有主题偏好与 `setColorMode`，有效配色与系统栏的联动由 Round 1 补齐。 [构建版本](../build-profile.json5#L7)、[设备类型](../entry/src/main/module.json5#L6)

### 本机声明与兼容性

下表的 SDK 文件相对于 `sdk/default/openharmony/ets/`，版本来自声明的 `@since`，适用性还受窗口模式和设备能力限制。

| 能力 | API 26 本机声明与最低版本 | API 13 落地方式 |
| --- | --- | --- |
| 主窗口与沉浸 | `api/@ohos.window.d.ts:9291` `getMainWindowSync` 9+，`:4546` `setWindowLayoutFullScreen(boolean): Promise<void>` 9+。 | 窗口层在主窗口启用延伸布局，保留系统栏的显示。API 失败时让页面使用系统默认避让，背景可用 `.expandSafeArea` 延展。 [官方 V13 沉浸指南][hw-immersive-v13] |
| 避让区与尺寸 | `@ohos.window.d.ts:162–198` `TYPE_SYSTEM`/`TYPE_CUTOUT` 7+，键盘 9+，`TYPE_NAVIGATION_INDICATOR` 11+。`:4323` `getWindowAvoidArea` 9+，`:5444/:5466` `avoidAreaChange` 9+（API 13 回调参数采用 `AvoidAreaOptions`），`:5360/:5376` `windowSizeChange` 7+。 | 读四边 Rect 后监听事件。`getWindowAvoidArea` 的值按 px 处理，由 UIContext `px2vp` 12+（`api/@ohos.arkui.UIContext.d.ts:5152`）转换。折叠可按能力补 `display.on('foldDisplayModeChange')` 和 `getCurrentFoldCreaseRegion`，`api/@ohos.display.d.ts:397/:425` 为 10+。 [官方窗口 API][hw-window]、[窗口沉浸特性][hw-window-immersive] |
| 系统栏颜色 | `@ohos.window.d.ts:4736` `setWindowSystemBarProperties` Promise 9+，`:450/:469` 状态栏背景/内容 API 6+/8+；`:481/:504` 导航栏背景/内容面向三键栏。 | 主窗口状态栏设透明背景和对应实际底色的文字/图标色。三键栏按系统支持同设；手势指示条由系统呈现，靠实际下缘背景与真实避让区保证可见和可触。全屏/最大化、分屏、浮窗、2-in-1 的生效规则不同，需实查 801 等结果，允许系统拥有栏样式。 [官方窗口 API][hw-window]、[旧版窗口 API][hw-window-v14] |
| 导航、菜单、半模态 | `component/navigation.d.ts:3117` `Navigation` 8+，`:615` `NavPathStack` 10+，`:2234` `Stack/Split` 模式 9+；`:2204/:2222` 控制栏宽、内容最窄 10+。`component/menu.d.ts:269` `Menu` 9+；`component/common.d.ts:21466/:21649/:11795` `bindMenu` 7+、自定义 builder 11+、`bindSheet` 10+、`detents` 11+。 | 路由页用 `Navigation`，小操作用 `bindMenu` / `Menu`，搜索筛选用中/大两档 Sheet。宽窗优先轻浮层/居中的系统 Sheet 布局，系统键盘避让策略需对 Sheet 单测。 |
| 图标与模糊 | `component/symbolglyph.d.ts:29/:865` `SymbolGlyph` 11+。`component/common.d.ts:17891` `backgroundBlurStyle` 9+、`:17263` `expandSafeArea` 10+。 | 系统资源语法 `SymbolGlyph($r('sys.symbol.ohos_wifi'))` 已有官方示例。本机 `build-tools/ets-loader/sysResource.js:3373–3383` 也列出 `ohos_wifi`、`ohos_folder_badge_plus`、`ohos_mic` 与 `ohos_arrow_up`。最终选用的每个资源在 API 13 路径做编译和显示核对。模糊只用于必要的浮层/标题后景，低能力、低性能或对比不足时用同主题半透明/实底；在 API 13 路径避免较新的布局忽略和高级模糊选项。 [官方 SymbolGlyph][hw-symbol]、[官方 V13 安全区][hw-safe-v13] |
| 软键盘 | `@ohos.arkui.UIContext.d.ts:4834/:5663` `setKeyboardAvoidMode(RESIZE)` 11+，`:5690` `NONE` 是 14+；`component/common.d.ts` 的 Sheet 属性独立。 | 页面布局优先 `RESIZE`，键盘矩形用于状态和核对，勿把键盘高度再次加给输入栏。Sheet 含键盘时按原生 Sheet 的自身行为测试，无法保证时把长表单落到导航页。 [官方 V13 安全区][hw-safe-v13] |

### 安全区与配色的实施顺序

1. **窗口阶段建立一个安全区来源。** `onWindowStageCreate` 中窗口与主题初始化独立于 client。获得主窗口后尝试 `await setWindowLayoutFullScreen(true)`，尽早取 `TYPE_SYSTEM`、`TYPE_NAVIGATION_INDICATOR`、`TYPE_CUTOUT`、`TYPE_KEYBOARD`，并监听避让和尺寸。将原始矩形/窗口尺寸、主题有效模式、沉浸可用性写入现有 shared `LocalStorage` 的响应式快照，`Index` 在 UIContext 可用后统一转 vp。窗口变化时合并事件重读，包含旋转、折叠屏模式、显示密度变化、缩放。前台补一次同步，`onWindowStageDestroy` 按原回调引用解绑，避免旧窗口/异步主题结果覆盖新窗口。
2. **按实际边缘相交处理。** 窗口坐标系内计算矩形与当前内容区域的交叠。顶部取系统与切孔覆盖的并集边缘，底部合并系统栏与手势区，重合的矩形取最大占用，分离的障碍保留其真实位置。左右避开横屏切孔和系统边缘，折痕位置映射到窗口本地，放到主从列之间或降成可容纳的单列。`height=0` 留空；窗口在系统安全区内时局部覆盖量为零，避免二次 padding。背景从顶延伸到底，导航与列表只避让交互内容。浮窗/分屏在系统窗框内绘制，窗口装饰、最小化/关闭交由系统。
3. **主题用实际绘制的后景算前景。** `ThemeStore` 统一产出偏好和有效配色，手动优先，跟随系统从 Ability 配置和 `onConfigurationUpdate` 响应。启动先选与当前资源色匹配的配色，偏好恢复后更新。页面主题与 `setWindowSystemBarProperties({statusBarColor: '#00000000', statusBarContentColor: …})` 共享同一有效顶栏表面状态。浅背景用深色字，深背景用浅色字，带纹理/滚动内容穿过时用稳定的 scrim 保证对比；扫码等特殊页面进入/返回时重算。序列化设置调用，并在主题、顶层目的地、窗口模式切换时应用最新值，旧请求完成不能盖掉新主题。对不生效的设备/模式交回系统栏样式，检查 app 顶栏与系统窗框视觉是否相邻且可读。主窗口支持性要按实际模式验证。 [API 26 窗口限制][hw-window]、[设备沉浸差异][hw-window-immersive]
4. **底部只有一个避让负责人。** 页面用 `RESIZE` 让键盘挤压可用布局。无键盘时，输入器、悬浮按钮和底部一级入口避开实际手势条；键盘打开后，输入器贴缩后视口边缘，若键盘已覆盖手势区则其额外占用为 0。浮动键盘仅在与操作区相交时避让。列表尾部为叠在视口上的控件留一次滚动空间，常规流内已经扣除的输入栏不重复留白。发送、附件和权限操作始终可点，历史滚动/键盘焦点由当前 Pane 持有。 [官方 V13 键盘避让][hw-safe-v13]

## 5. 三轮重构与验收关口

| 轮次 | 改动范围 | 要看到的变化 | 验收标准 |
| --- | --- | --- | --- |
| **Round 1 · 首读、导航与沉浸** | 修正工作区读取状态、目录分流与连接代次；同步排查 Bot/会话同类挂载路径。落地共享窗口安全区与主题协调，原生导航壳，重建首页主机行、工作区单行顶栏、搜索/筛选；增加独立外观入口、移入电脑级连接偏好；MateBook Pro S 主从布局。 | 手机首页和工作区先看到内容，顶栏窄而稳定；手机的状态栏/导航条和页面连成一体，宽窗始终能同时操作列表与详情。 | 记录验收 HAP 构建标识，分别覆盖已连接冷缓存、进页后连接、Repo 迟到、两项任一失败、空数据、返回、A/B 快切、旧连接晚回、LAN 与 Relay。LAN/Relay 各 10 次首次进入，0 次需点筛选才出数据，已知延迟落到限定时间内的可重试态；有数据先显示可用列表。390×844 vp 基准、默认字体、无键盘、无错误时，导航/筛选常态固定区 ≤56 vp（系统避让另计），至少显示 5 条两行列表。API 13 与 26 的可用设备/仿真环境验证浅/深/跟随主题、手势/三键、旋转、折叠/展开、2-in-1 缩放与窄窗回栈；系统栏不压触控区，键盘关闭后无多余底空。幅宽跨阈值仍保留筛选、选中和滚动。 |
| **Round 2 · 高频详情** | 会话单行顶栏、原生标签选择及在位切换；Agent 消息、Markdown/代码、工具/思考/Diff 卡与有协议证据的确认交互；Composer；Bot 列表/只读详情；终端阅读/交互及错误恢复。 | 聊天是连续的阅读流，工具和代码能快速扫读，输入器只在需要处展开，主从切换对话不会清除草稿。终端显著扩大可读面积。 | 用真实能力样例验证流式续写、加载历史、复制代码、Diff/折叠、断线重连、Bot 只读、附件上传失败/恢复、听写、模型/权限能力差异。滚动上看时增量保持锚点，会话切换再返回恢复草稿/定位，未授权确认或发送没有可执行动作；长代码横滚不撑开界面；中英文和横屏 IME 下操作始终可见，终端快捷键/滚动/回底与当前支持的 RPC 全部走通。 |
| **Round 3 · 打磨与多轮验收** | 统一过渡/按压/焦点、加载骨架和空错文案；精修扫码、粘贴、深链与错误恢复，完善可脱敏的连接诊断/关于；按总监复审反馈调字体、色板、性能。 | 首次使用路径和异常恢复可自解释；密度、图标、动画与进入/返回行为在每个层级一致。 | 逐屏留存首启/已配对/断连/失效码与恢复、系统深浅色、方向与 2-in-1 窗口模式的对照截图。扫码拒绝/取消/去设置/粘贴/深链均可回到明确状态。核查大字体、读屏、键盘、鼠标、触控，以及减弱动效；普通文字目标对比 ≥4.5:1，必要图标/焦点 ≥3:1。验收清单由总监逐轮签核，最终真机验证另按项目授权执行。 |

建议总监先裁定一级导航的两个入口、侧栏断点与最小可用宽度、Round 1 优先消除的等待分支，以及 Round 2 权限确认与终端能力边界。每轮同一组标准数据、窗口和主题取图，按「入口 → 等待/失败 → 内容 → 返回」走查；使用验收报告记录实际耗时、模式和未达项。

- **已完成**　上游和本地逐页审计，源码级加载时序核对，API 13/26 兼容方案及三轮验收设计。
- **未完成**　验收包实机时序与上游 APK/页面包的版本绑定、设备视觉验证与总监评审待后续阶段。
- **下一步建议**　送总监审定入口、断点和能力边界，Round 1 首先补同构建版本的加载取证并将首读修复纳入回归。

## Round 1 裁定与落地

| 门禁 | 实现和验证 |
| --- | --- |
| 首读与连接代次 | 工作区与仓库分别请求、缓存和提交。仓库晚到时先显示工作区名称与分支，随后补仓库分组和筛选。按电脑、仓库、鉴权代次与请求序号保护缓存，页面按读取代次提交状态。4 秒提示电脑响应较慢，LAN 20 秒、Relay 35 秒到期进入可重试态。自动化覆盖晚到、失败、重试和换代。 |
| 沉浸、键盘与系统栏 | 主窗口持续发布系统栏、切孔、键盘、折痕及窗框安全区。键盘覆盖导航条时扣除该段底部避让，收起即恢复。自由窗口的应用顶栏从系统三键热区下方开始。折痕与内容相交时使用较大的连续区域。主题偏好和有效配色分别记录，系统栏更新串行执行。系统接管栏样式的窗口保留其原生外观。 |
| 导航与首屏 | 手机用原生首页/Bot 双 Tab，二级目的地进入 `NavPathStack`。首页可直达至多五条近期工作区。工作区常态顶栏为 52 vp，工作区行高 64 vp，筛选由半模态 Sheet 承载。720 vp 和 1040 vp 切换原生 Stack/Split 与导航轨，短边不足 480 vp 时使用单列。当前详情沿用同一个导航栈，标签选择和草稿由上层持有。 |
| 视觉与列表性能 | 普通行使用通栏布局和 0.5 vp 分隔线。工作区、聊天、终端用 `LazyForEach`，按稳定标识增删改行。15 个系统符号逐项核对了本机 `sysResource.js` 和 OpenHarmony 5.0.1 符号表。 [API 13 系统符号表](https://github.com/openharmony/global_system_resources/blob/OpenHarmony-v5.0.1-Release/systemres/main/resources/base/element/symbol.json) |
| 构建与真机验收 | Windows 单线程依赖安装和无签名 HAP 构建成功，55 项自动化测试通过。编译无高版本 API 告警，SDK 提示 2-in-1 不提供自定义系统栏色，应用已处理不支持的模式。电脑端窗框三键间距、跨断点草稿与原生返回、浅深色和键盘回弹、390×844 vp 首屏可见行数留待签装后的真机验收。 [官方窗口 API][hw-window] |

## Round 2 落地

工作区详情共用一行顶栏和原生标签选择面板。Agent、Bot 和终端沿用同一套详情入口，保留会话草稿、消息分页和跟随底部。聊天增加分文件变更、思考与工具卡、附件状态和 Markdown 排版。终端收紧工具区并保持快捷键和三档字号。Round 2 提交 `fb310ae` 的 66 项自动化测试作为 Round 3 的回归基线。

## Round 3 实现与验收

| 验收项 | 实现和证据 |
| --- | --- |
| 折叠卡 | 思考、工具调用、文件变更、附件和其他折叠卡统一使用原生右箭头与下箭头。资源名在本机 `sysResource.js` 和 OpenHarmony 5.0.1 符号表均存在。连续折叠卡的间距为 5 vp，普通消息间距仍为 16 vp。 [API 13 系统符号表](https://github.com/openharmony/global_system_resources/blob/OpenHarmony-v5.0.1-Release/systemres/main/resources/base/element/symbol.json) |
| 发送按钮和行内代码 | 禁用发送箭头的对比度浅色 3.90∶1、深色 4.77∶1。可发送时白色箭头在浅、深底色分别为 5.55∶1 和 3.99∶1。行内代码前景在浅、深专用底块上分别为 8.21∶1 和 8.11∶1，在用户气泡和画布上也超过 4.5∶1。 |
| 宽屏中列 | 首页最近工作区、工作区列表和 Bot 对话按右侧实际打开的电脑和条目同步高亮。浅色选中底为 `#EAF2FF`，深色为 `#232730`，标题对比度分别为 5.90∶1 和 7.17∶1。 |
| 首次配对 | 首页保留扫码和粘贴两条入口。扫码取消可重扫，设备不支持扫码或权限不可用时可直接粘贴。粘贴与深链进入同一确认页，显示电脑主机和端口、官方中转能力和备注输入。无效码、过期邀请码、局域网不可达和中转错误有不同提示与恢复操作。 [ScanKit API 13](https://developer.huawei.com/consumer/en/doc/harmonyos-references-V13/scan-scanbarcode-api-V13/) |
| 加载和交互 | 工作区、Bot 列表、Bot 对话和聊天首读使用静态骨架。原生按钮统一按压、悬停和键盘焦点样式，可操作入口使用中文读屏名称。消息行高随字号缩放，常用列表支持多行。应用自带的业务状态与操作文案使用中文。电脑、模型、文件名和会话内容按原文显示。 |
| 连接诊断 | 在设置和电脑更多菜单中打开指定电脑的诊断，查看连接状态、通道、偏好及拨号、路由、握手、就绪、重连、错误事件。每台电脑在内存中最多保留 30 条，复制文本按时间倒序列出固定字段。日志接口只接收固定枚举和时间数值，报告省略电脑名称、真实地址、完整 URL、配对与中转凭证、密钥、绝对路径和对话正文。 |
| 开发验证 | 74 项自动化测试通过，包含 LAN 失败后转中转、手动重连、诊断上限和脱敏、配对预览、两套色板和宽屏选中判定。单线程构建未签名 HAP 成功，高版本 API 兼容告警为 0。 |

真机终验由协调者签装后执行，覆盖手机和平板浅深色，2-in-1 两栏和三栏，扫码取消与权限拒绝、深链和过期邀请、LAN/官方中转诊断复制、大字体与读屏、鼠标及键盘焦点，以及 Round 2 的四项截图复核。

[up-commit]: https://github.com/stablyai/orca/commit/5750a0949f70cc6571123ff0de04af830b0e61a4
[up-mobile]: https://github.com/stablyai/orca/tree/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile
[up-index]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/app/index.tsx
[up-root]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/app/_layout.tsx
[up-home]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/home/MobileHomeScreen.tsx
[up-home-tabs]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/home/tabs/home-tabs.ts
[up-feed]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/home/tabs/MobileHomeFeedTab.tsx
[up-pair-empty]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/home/MobileHomeEmptyState.tsx
[up-desktop-row]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/home/MobileHomeDesktopRow.tsx
[up-pair]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/app/pair.tsx
[up-scan]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/app/pair-scan.tsx
[up-confirm]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/app/pair-confirm.tsx
[up-onboarding]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/app/mobile-onboarding.tsx
[up-host-layout]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/app/h/_layout.tsx
[up-host-native]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/app/h/%5BhostId%5D/index.tsx
[up-host-web]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/app/h/%5BhostId%5D/index.web.tsx
[up-host-view]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/host-screen/host-screen-view.tsx
[up-host-bottom]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/host-screen/host-bottom-bar.tsx
[up-host-header]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/host-screen/host-screen-header.tsx
[up-workspace-list]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/host-screen/workspace-list/host-workspace-list.tsx
[up-workspace-options]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/host-screen/workspace-options/workspace-options-sheet.tsx
[up-worktree-row]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/worktree/row-presentation/WorktreeListRow.tsx
[up-bot-tab]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/home/tabs/MobileHomeBotsTab.tsx
[up-bot-row]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/home/bots/MobileHomeBotRow.tsx
[up-bot-first]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/session/native-chat/MobileBotFirstScreen.tsx
[up-group-native]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/app/h/%5BhostId%5D/group/%5BgroupId%5D.tsx
[up-group-web]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/app/h/%5BhostId%5D/group/%5BgroupId%5D.web.tsx
[up-bot-group]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/bots/MobileBotGroupChat.tsx
[up-bot-room]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/bots/MobileBotGroupRoom.tsx
[up-session-native]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/app/h/%5BhostId%5D/session/%5BworktreeId%5D.tsx
[up-session-web]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/app/h/%5BhostId%5D/session/%5BworktreeId%5D.web.tsx
[up-session-header]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/session/MobileSessionHeader.tsx
[up-session-states]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/session/MobileSessionContentState.tsx
[up-session-surface]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/session/MobileSessionSurface.tsx
[up-chat-message]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/session/native-chat/transcript/messages/MobileNativeChatMessage.tsx
[up-chat-md]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/session/native-chat/transcript/message-content/MobileNativeChatMarkdown.tsx
[up-tool-run]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/session/native-chat/transcript/tool-results/MobileNativeChatToolRun.tsx
[up-diff]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/session/native-chat/transcript/tool-results/MobileNativeChatDiffCard.tsx
[up-permission]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/session/native-chat/input/prompts/MobileNativeChatPermission.tsx
[up-composer]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/session/native-chat/composer/MobileNativeChatComposer.tsx
[up-terminal-pane]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/terminal/session/pane-layout/TerminalPaneView.tsx
[up-terminal-web]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/terminal/webview/TerminalWebView.tsx
[up-settings]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/settings/settings-menu-screen.tsx
[up-appearance]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/settings/appearance-settings-screen.tsx
[up-troubleshoot]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/app/troubleshoot.tsx
[up-log]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/app/connection-log.tsx
[up-diagnostics]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/diagnostics/connection-diagnostics-screen.tsx
[up-responsive]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/layout/responsive-layout-metrics.ts
[up-theme]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/theme/mobile-theme.ts
[up-nav]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/components/nav-bar/NavBar.tsx
[up-nav-button]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/components/nav-bar/NavBarButton.tsx
[up-web-shell]: https://github.com/stablyai/orca/blob/5750a0949f70cc6571123ff0de04af830b0e61a4/mobile/src/mobile-web-shell/MobileWebShellScreen.tsx
[hw-immersive-v13]: https://developer.huawei.com/consumer/en/doc/harmonyos-guides-V13/arkts-develop-apply-immersive-effects-V13/
[hw-window]: https://developer.huawei.com/consumer/en/doc/harmonyos-references/arkts-apis-window-window/
[hw-window-v14]: https://developer.huawei.com/consumer/en/doc/harmonyos-references-V14/js-apis-window-V14/
[hw-window-immersive]: https://developer.huawei.com/consumer/en/doc/harmonyos-guides/immersive-window-feature/
[hw-symbol]: https://developer.huawei.com/consumer/en/doc/harmonyos-references/ts-basic-components-symbolglyph/
[hw-safe-v13]: https://developer.huawei.com/consumer/en/doc/harmonyos-references-V13/ts-universal-attributes-expand-safe-area-V13/
