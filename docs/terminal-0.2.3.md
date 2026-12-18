# OrcaNext 0.2.3 终端合并说明

## 接入与取舍

本分支基于 `v0.2.1`。该版本已随包提供 ArkWeb、xterm.js、FitAddon 和两份 MIT 许可证，也已支持加密二进制终端订阅。继续使用随包资源可以保留 VT 状态机、备用屏幕和原生传输，避免重新实现终端模拟器。没有引入 CDN、远程网页、额外 WebSocket 或新的第三方包。

参照 `android-v0.0.78` 的 `mobile/src/terminal/` 下列实现。

- `document/engine/query-reply.ts` 将输入法留给原生控件，并在回放结束后开放查询回复。
- `key-input/terminal-key-mode-encoding.ts` 在 DECCKM 模式下用 SS3 编码方向键和 Home、End。仅支持传统 VT 键。页面忽略 Kitty 的 `CSI ? u` 查询和带 `>`、`=`、`<` 前缀的模式切换，不发送 Kitty 能力应答。普通 `CSI u` 恢复光标仍交给 xterm。依赖扩展组合键、按键释放事件的程序需使用自身的传统键盘兼容模式。
- `viewport/terminal-grid-fit.ts` 和 `viewport/terminal-viewport-refit.ts` 区分可用网格与主机确认尺寸。这里由 FitAddon 测量内容区，保持 150 ms 防抖和手动适应窗口。键盘弹出、收起及焦点切换沿用窗口的 `KeyboardAvoidMode.RESIZE`，同时监听 ArkUI 组件、网页容器和可视视口的尺寸变化，按较小的可见范围计算行数。自动更新和手动适应按序执行，跳过过时的中间尺寸。

支持 `terminal.binary-stream.v1` 的电脑使用离线页面。历史快照按字节拼好再解码，随后按序交给 xterm。页面只显示 PTY 输出，禁止网络、外部导航、子框架、OSC 8 链接和 OSC 52 剪贴板。网页桥没有通用输入、主机选择、文件或 RPC 接口。ArkTS 校验应答格式和订阅代次，限制确认量，持有终端句柄与流令牌。旧电脑和渲染器不可用时保留文本通道，此时没有全屏 TUI 和网格同步。

## 使用与合并

- 点输入框左侧的「整行」切到「直输」，按键立即发送。再次点「直输」回到原草稿。输入框右侧有独立退格键。按「编辑键位」用空格排列最多 24 个键，支持增删、排序、恢复默认。仅把键名存入应用本地 `terminal-keys` 偏好。持久化成功后通过 `@StorageLink('orcaTerminalKeys')` 同步已打开面板的按键栏，各面板保留独立的编辑草稿。
- 直输只从 `onChange` 接收已提交的文本。候选预览期间，方向、删除和回车留给输入法。输入框轮换两个不可见占位字符，让软键盘可以在空行退格，避免定时清空打断选词。候选确认同一轮事件中的回车会被忽略。
- 同一面板的直输、快捷键、整行命令和查询应答共享发送队列。与官方 `host-operations/terminal-reply-schema.ts` 一致，仅 `send.accepted === true` 确认成功。拒绝、异常、回执不明、队列溢出或有输入等待时断线都会暂停并丢弃后续按键。核对电脑端已执行的内容后点「恢复输入」，仅允许新输入，不重放。已交给电脑的按键无法撤回。
- 与并行的 0.2.2 Agent 会话合并时保留 `SessionDetailPage` 的 `view.key`、双终端独立实例、`hostId`、`terminal`、`connectionEpoch` 和 `drafts` 传参。不要让不同 PTY 共用控制器、输入队列或订阅。保持 `RuntimeRpc` 和 `HostSession` 的加密与订阅释放逻辑。
- 变更仅涉及 `TerminalPane.ets`、`ui/models/TerminalKeys.ets`、`ui/models/TerminalInput.ets`、`rpc/TerminalStream.ets`、`rawfile/terminal/` 的页面文件、两种语言各自的 `element/terminal.json`、专项测试和本说明。保留现有 xterm.js、FitAddon 和许可证。没有改聊天、版本号、全局窗口策略或公共字符串表。

## 验证范围

在 `tests` 目录运行 `node --import ./register.mjs --test --test-concurrency=1 *.test.mjs`。`terminal.test.mjs` 使用随包的 xterm 解析器和屏幕缓冲区，模拟 DOM 接入、尺寸测量和 RPC 对端。`terminal-input.test.mjs` 验证输入暂停、恢复、候选提交和退格，并检查面板的共享键位绑定。检查 HAP 的 `resources/rawfile/terminal/` 是否含 HTML、脚本、样式和两份许可证。

后续设备验收应覆盖中文候选词提交、退格、连续方向键、双终端独立草稿、软键盘开闭与字号切换后的 `stty size`、`vim` 进入和退出备用屏、断线恢复不重发输入以及旧主机回退。当前没有执行真机验收。
