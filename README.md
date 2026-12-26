<div align="center">
  <img src="AppScope/resources/base/media/app_icon.png" width="88" height="88" alt="OrcaNext 图标">
  <h1>OrcaNext</h1>
  <p>在鸿蒙手机、折叠屏、平板和 MateBook 上接手电脑里的 Orca Agent 任务。</p>
  <p>
    <a href="https://www.sydxky.cn/detail.php?id=1432">HAP Store 获取</a> ·
    <a href="https://github.com/real-LEONEAST/OrcaNext/releases/latest">GitHub Releases（v0.3.0）</a> ·
    <a href="#快速开始">快速开始</a> ·
    <a href="https://github.com/real-LEONEAST/OrcaNext/issues/new/choose">反馈问题</a>
  </p>
</div>

OrcaNext 是用 ArkTS 和 ArkUI 开发的 HarmonyOS NEXT 原生伴侣客户端，参考上游 [stablyai/orca](https://github.com/stablyai/orca) 的移动版。工作区、文件和 Agent 实际运行在配对电脑上，客户端通过局域网直连或 Orca 官方中转连接，配对后的通信采用端到端加密。

## 当前版本与支持范围

- **最新发布**：[`v0.3.0`](https://github.com/real-LEONEAST/OrcaNext/releases/tag/v0.3.0)（`versionCode: 1000011`）
  - 重新整理会话与工作区的主流程，补上「会话 | 工作区」两段式视图、独立「活动」通知流、只读「产物」与「任务」页，以及可持久化的「更多」底栏顺序。
  - 聊天视觉完成一轮完整精修，包括官方对齐的 Token 与排版、Lucide 2px 图标、杂志风 Markdown、9 色语法高亮、对称气泡、38px 紧凑输入栏和行内 `AnswerCard` 回复。
  - Bot 详情、轻量 Bot 设置、智能体默认视图、使用情况三栏统计卡、真正的 `agentActivity.clear`、Bot 文件底部悬浮搜索等能力已接入。
  - 手机状态栏、PC/2in1 标题栏按路由沉浸，同时保留窗口拖动、双击最大化和三键避让；纯色高对比模式可按需开启。
- **设备形态**：手机、Pura X 宽折叠屏（外屏与展开态）、平板、2in1 MateBook Pro S（`deviceTypes`: `phone` / `tablet` / `2in1`）。
- **系统要求**：最低兼容 HarmonyOS 5.0.1（API 13），目标 SDK API 26（HarmonyOS 26.0.0）。部分能力需要电脑端 Orca 支持对应接口，旧版主机可能只提供基础功能。

## 快速开始

### 1. 安装客户端

目前有两种获取方式：

- **HAP Store**：前往 [HAP Store 详情页](https://www.sydxky.cn/detail.php?id=1432) 查看和获取安装包。
- **GitHub Releases（未签名包，需自签）**：从 [v0.3.0 Release](https://github.com/real-LEONEAST/OrcaNext/releases/tag/v0.3.0) 下载 `OrcaNext-*-unsigned.hap` 和 `SHA256SUMS.txt`。未签名包不能直接装到真机，安装前需要先签名。

**校验下载文件（Windows PowerShell）：**

```powershell
Get-FileHash -Algorithm SHA256 -Path .\OrcaNext-*-unsigned.hap
```

将输出的哈希与 `SHA256SUMS.txt` 中对应文件名的值核对一致即可。

**签名与安装：**

- 从源码运行：用 DevEco Studio 打开仓库并连接真机，在 `File → Project Structure → Signing Configs` 配置调试签名后直接运行 `entry`。
- 给下载的 HAP 签名：准备好匹配目标设备的调试签名材料后，用 SDK 的 `hap-sign-tool.jar sign-app` 签名，再执行 `hdc install <signed.hap>` 安装。参考 [华为真机调试说明](https://developer.huawei.com/consumer/cn/doc/harmonyOS-faqs/app-debugging-faq-0005/) 与 [命令行签名说明](https://developer.huawei.com/consumer/cn/doc/harmonyOS-guides/ide-command-line-building-app/)。

### 2. 配对电脑

1. 在电脑上启动 [Orca](https://github.com/stablyai/orca/releases)，在设置里开启移动端配对。
2. 打开 OrcaNext，在空首页点「扫码配对」或「粘贴」，核对电脑信息后点「配对并连接」。已配对其他电脑时，可在首页右上角继续添加。
3. 局域网直连要求设备与电脑网络互通。如果配对码包含官方中转，可在电脑卡片菜单里切换「自动」「仅局域网」或「仅中转」，遇到连接问题可打开「连接诊断」。

## 主要功能

- **Agent 会话与工作区**：创建工作区和会话，审批、回答提问、停止或继续生成，查看多台电脑的活跃对话；支持仅回退对话、编辑重发、删除确认、模型目录和 MCP 管理。
- **聊天、文件与 Git/PR**：消息排队与发送回执、附件与图片、斜杠命令与 `@` 引用、Markdown 表格和折叠工具活动；浏览并编辑工作区文件（保存前检测冲突并保留草稿）、分块上传、系统分享，查看 Git 改动和 PR 检查。
- **Bot、用量与自动化**：Bot 对话、群聊与任务项；按电脑查看使用情况三栏统计；独立查看活动通知、只读产物与任务，并管理自动化任务及执行记录。
- **终端与远程浏览器**：离线 xterm 渲染、彩色输出、全屏 TUI、中文输入、整行/直输切换与自定义快捷键，宽窗可同时显示两个终端，输入结果不明时会先暂停发送；可在设备上查看并操作桌面 Orca 内置浏览器。

## 界面示意图

以下为基于 v0.3.0 设计规范与合成演示数据制作的脱敏界面示意图（非真机隐私会话），展示手机「动态」首页、Agent 会话、深色 `AnswerCard` 待处理请求和 PC/2in1 沉浸标题栏。尺寸、说明与脱敏标注见 [`docs/screenshots/SCREENSHOT_NOTES.md`](docs/screenshots/SCREENSHOT_NOTES.md)。

| 手机「动态」首页 | 手机 Agent 会话 |
| --- | --- |
| <img src="docs/screenshots/phone-home.png" width="270" alt="手机动态首页：活跃会话、Bots 分组卡、任务入口、电脑状态与 5-Tab 悬浮毛玻璃底栏"> | <img src="docs/screenshots/phone-session.png" width="270" alt="手机 Agent 会话：居中无底线顶栏、对称气泡、杂志风 Markdown、9 色语法高亮代码块与紧凑输入胶囊"> |

| 深色待处理决策卡 | PC/2in1 沉浸标题栏 |
| --- | --- |
| <img src="docs/screenshots/phone-request-dark.png" width="270" alt="深色模式下的 AnswerCard 决策卡、语义状态标签与自定义输入展开态"> | <img src="docs/screenshots/desktop-immersive.png" width="540" alt="PC/2in1 宽屏三栏布局、37vp 同色无缝沉浸标题栏与会话工作区分段切换"> |

## 已知限制

- 当前主要通过 HAP Store 和 GitHub Releases 分发，GitHub 附件为未签名 HAP，需自行签名安装。
- 从 `v0.2.1` 起已移除华为 Push Kit、实况窗和应用角标。当前系统通知为应用内本地通知，仅在应用进程存活时更新。
- 远程浏览器在局域网下已联调，经官方中转显示画面仍待真机复验，详见 [浏览器复验记录](docs/remote-browser-check.md)。
- 部分高阶能力取决于电脑端 Orca 版本和主机声明，具体范围见 [官方移动版功能差异](docs/official-feature-parity-gap.md)。当前没有重型 Bot 记忆编辑器、网页多标签抽屉、HTML 沙盒 WebView 或 PR 写操作。

## 从源码构建与测试

使用 DevEco Studio 打开仓库并同步依赖（已验证环境为 DevEco Studio `26.0.0.865` / HarmonyOS SDK `26.0.0.105`），选择 `entry` 运行即可。

Windows 下也可在项目根目录构建未签名 Debug HAP（按本机实际路径调整 `$devEco`）：

```powershell
$devEco = 'D:\Program Files\Huawei\DevEco Studio'
$env:DEVECO_SDK_HOME = "$devEco\sdk"
$env:JAVA_HOME = "$devEco\jbr"
$env:Path = "$devEco\tools\node;$env:JAVA_HOME\bin;$env:Path"

& "$devEco\tools\ohpm\bin\ohpm.bat" install --all
& "$devEco\tools\hvigor\bin\hvigorw.bat" assembleHap --mode module -p product=default -p module=entry@default -p buildMode=debug --no-daemon --no-parallel
```

产物位于 `entry/build/default/outputs/default/entry-default-unsigned.hap`。请仅在本地保存调试证书、私钥和 `build-profile.json5`。

运行自动化测试（需要 Node.js 22.15 或更高版本）：

```powershell
npm --prefix tests ci
npm --prefix tests test
```

## 文档、反馈与许可

- 文档：[协议与配对流程](docs/protocol-checklist.md) · [界面设计与分轮验收](docs/ui-top-down-redesign.md) · [官方移动版功能差异](docs/official-feature-parity-gap.md) · [远程浏览器复验记录](docs/remote-browser-check.md)
- 反馈：遇到崩溃、连接异常或显示问题，或有功能建议，欢迎 [提交 Issue](https://github.com/real-LEONEAST/OrcaNext/issues/new/choose)。Issue 模板会自动列出需要补充的版本、设备和连接信息，提交前请记得去掉配对码和密钥等敏感内容。
- 许可：本项目采用 [MIT License](LICENSE)，随附的上游素材、图标及第三方组件保留各自许可证。
