<div align="center">
  <img src="AppScope/resources/base/media/app_icon.png" width="88" height="88" alt="OrcaNext 图标">
  <h1>OrcaNext</h1>
  <p>在鸿蒙手机、折叠屏、平板和 MateBook 上接手电脑里的 Orca 任务。</p>
  <p>
    <a href="https://github.com/real-LEONEAST/OrcaNext">项目仓库</a> ·
    <a href="https://www.sydxky.cn/detail.php?id=1432">HAP Store</a> ·
    <a href="https://github.com/real-LEONEAST/OrcaNext/releases/latest">GitHub Releases</a> ·
    <a href="#快速开始">快速开始</a> ·
    <a href="#界面示意图">界面示意图</a>
  </p>
</div>

OrcaNext 是用 ArkTS 和 ArkUI 开发的 HarmonyOS NEXT 原生伴侣客户端，参考了上游 [Orca](https://github.com/stablyai/orca) 的移动版。工作区和文件保存在配对电脑上，Agent 也在那里运行。客户端通过局域网直连或 Orca 官方中转（Relay）与电脑通信，配对后采用端到端加密。

## 当前版本 v0.4.0

- 遇到「需要你决定」时，**直接在聊天里回答 Bot**，可以选答或补充文字。多题可以逐题填写，切到事项页还能接着写。点回复末尾的「已完成 2 个事项 ›」可查看本轮改动。像 `[首页封面](item:42)` 这样的链接会显示为可点击的事项标题。
- **「动态」顶部新增头像栏**，每屏最多显示四个 Bot 或群聊，左右滑动可查看更多。常用的 Bot、群聊和文件夹可以置顶，折叠后仍能看到待处理数量，搜索也能找到里面的对话。
- **打开「更多」就能调整导航**。可以隐藏入口，用手指或鼠标左键拖动排序，再点右上角「完成」。手机底栏固定「动态」和「更多」，中间最多放三项。新用户的第四栏是「活动」，升级保留原顺序。宽屏侧栏可显示全部启用的入口。
- 重新打开应用时，会尝试**恢复上次的页面**。切换网络后，自动连接模式可错开启动局域网直连和官方中转，必要时并行尝试。开启诊断日志后，可查看脱敏的连接阶段和耗时。

## 快速开始

需要一台运行 [Orca 桌面版](https://github.com/stablyai/orca/releases) 的电脑，以及一台 HarmonyOS 5.0.1（API 13）或更高版本的手机、折叠屏、平板或二合一设备。Bot 事项、记忆和网页标签等功能取决于电脑端 Orca 提供的接口。

### 1. 安装客户端

可在 [HAP Store](https://www.sydxky.cn/detail.php?id=1432) 查看上架版本和安装说明。也可以打开 [GitHub Releases](https://github.com/real-LEONEAST/OrcaNext/releases/latest)，核对版本后下载未签名 HAP 和同一版本的 `SHA256SUMS.txt`。**GitHub 的 HAP 需要自行签名后才能安装。**

以 v0.4.0 为例，在下载目录用 PowerShell 计算校验值。

```powershell
Get-FileHash -Algorithm SHA256 -LiteralPath .\OrcaNext-v0.4.0-unsigned.hap
```

确认结果与 `SHA256SUMS.txt` 中同名文件的值一致，再用匹配目标设备的签名材料和 SDK 的 `hap-sign-tool.jar sign-app` 签名，最后用 `hdc install <signed.hap>` 安装签名后的文件。可参考华为的[命令行签名说明](https://developer.huawei.com/consumer/cn/doc/harmonyOS-guides/ide-command-line-building-app/)。

### 2. 配对电脑

1. 在电脑的 Orca 设置里打开移动端配对。
2. 在 OrcaNext 点「扫码配对」或粘贴完整配对码，核对电脑信息后点「配对并连接」。要再添加一台电脑，在「动态」页点「配对电脑」。
3. 从「动态」打开活跃对话，或在「会话」里切换到「工作区」选择项目。电脑需要保持在线，局域网直连还需要两台设备网络互通。

在「设置 → 电脑连接偏好」里可分别管理每台电脑。配对信息包含官方中转时，可选「自动」「仅局域网」或「仅中转」。连接不顺利时，打开「设置 → 连接诊断」查看详情。

## 界面示意图

以下为 v0.4.0 脱敏界面示意图，按项目布局、主题色和图标绘制，电脑、项目和对话均为虚构。手机示例将「会话」移到了「Bots」前面。

| 动态与活跃对话 | Bot 事项与单题回答 | 深色模式下的多题回答 |
| :---: | :---: | :---: |
| <img src="docs/screenshots/phone-home.png" width="270" alt="动态页顶部的四列头像、活跃对话和悬浮底栏"> | <img src="docs/screenshots/phone-session.png" width="270" alt="给 Bot 发送封面图片，再从事项卡片选择配色"> | <img src="docs/screenshots/phone-request-dark.png" width="270" alt="在第二题勾选多项内容，底部可见正在运行的任务和输入栏"> |

**宽屏下可以并排看动态和 Bot 对话**。左侧导航独立悬浮，右侧可以直接对照 Markdown 表格中的两张预览图。

<img src="docs/screenshots/desktop-immersive.png" width="920" alt="深色宽屏分栏，动态列表与 Bot 聊天并排显示，标题栏右侧为窗口控制键">

打开 **设置 → 关于 OrcaNext**，宽屏在右栏显示详情，手机打开二级页面。这里可以查看版本、作者 LEONEAST 和下载地址，点「检查更新」会匿名查询 GitHub 上的最新正式版。

<img src="docs/screenshots/desktop-about.png" width="920" alt="浅色设置双栏，关于 OrcaNext 显示版本 0.4.0、作者、GitHub 仓库、HAP Store 和检查更新按钮">

## 还能做什么

- 在**会话与工作区**里新建工作区和会话、审批请求、编辑重发、停止或继续生成。工作区列表改为扁平布局，会话旁显示对应的 Bot 头像或 Agent 图标，支持 Orca 1.4.323 的全部 47 个启动标识，包括 Pi。
- 在 **Bot 详情** 的「事项」「聊天」「文件」三页，点顶部齿轮就能查看记忆历史、编辑事实、定期整理记忆或撤销上次整理。工具清单只读。同一自动化任务的连续运行记录可以折叠查看。
- **聊天图片**以圆角缩略图显示，Markdown 表格里单独占一格的图片可以点开放大。Bot 事项中的 HAP 等文件支持分块读取、另存为和系统分享。悬浮输入栏会为最后一条消息留出空间。
- 可浏览和编辑**工作区文件**，保存前检查冲突，也能查看 Git 改动和 PR 检查结果。终端支持中文输入、整行发送和直接输入，宽窗可以并排显示两个终端。
- 在 Bot 聊天的右侧抽屉可以新建、切换或关闭**网页标签**。终端、聊天和浏览器各有独立的偏好设置。「用量」会记住上次选择的「已用」或「剩余」。

## 已知限制

- 状态通知为本地静默通知，只在应用进程存活时更新。进程退出后无法接收远程推送。
- 远程浏览器已在局域网下联调，通过官方中转显示画面仍待真机复验，详见[浏览器复验记录](docs/remote-browser-check.md)。
- 「任务」和「产物」以查看为主，暂不支持在客户端修改 PR。Bot 工具的增删、配置和登录需要在电脑端完成。

## 从源码构建与测试

首次检出时，将根目录的 [build-profile.example.json5](build-profile.example.json5) 复制为 `build-profile.json5`。已有本地配置时保留原文件。用 DevEco Studio 打开项目并同步依赖，在 `File → Project Structure → Signing Configs` 配置调试签名后运行 `entry`。可参考[华为真机调试说明](https://developer.huawei.com/consumer/cn/doc/harmonyOS-faqs/app-debugging-faq-0005/)。

项目目标为 HarmonyOS 26.0.0（API 26）。下面的 Windows 示例使用 DevEco Studio 26，在未配置签名的工程中串行构建 Debug HAP。请按本机安装位置调整 `$devEco`。

```powershell
$devEco = 'D:\Program Files\Huawei\DevEco Studio'
$env:DEVECO_SDK_HOME = "$devEco\sdk"
$env:JAVA_HOME = "$devEco\jbr"
$env:Path = "$devEco\tools\node;$env:JAVA_HOME\bin;$env:Path"

& "$devEco\tools\ohpm\bin\ohpm.bat" install --all
& "$devEco\tools\hvigor\bin\hvigorw.bat" assembleHap --mode module -p product=default -p module=entry@default -p buildMode=debug --no-daemon --no-parallel
```

未签名产物位于 `entry/build/default/outputs/default/entry-default-unsigned.hap`。请只在本地保存签名材料和 `build-profile.json5`。

运行自动化测试需要 Node.js 22.15 或更高版本。

```powershell
npm --prefix tests ci
npm --prefix tests test
```

## 文档、反馈与许可

- [协议与配对流程](docs/protocol-checklist.md) · [界面设计与分轮验收](docs/ui-top-down-redesign.md) · [官方移动版功能差异记录](docs/official-feature-parity-gap.md)
- 欢迎[提交 Issue](https://github.com/real-LEONEAST/OrcaNext/issues/new/choose)。请说明版本、设备类型和复现步骤，提交前去掉配对码、密钥和私人会话信息。
- 本项目采用 [MIT License](LICENSE)，随附的上游素材、图标及第三方组件保留各自许可证。
