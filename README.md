中文 | [English](README.en.md)

<div align="center">
  <img src="AppScope/resources/base/media/app_icon.png" width="88" height="88" alt="OrcaNext 图标">
  <h1>OrcaNext</h1>
  <p>在鸿蒙手机、折叠屏、平板和 MateBook 上接手电脑里的 Orca 任务。</p>
  <p>
    <a href="#核心功能">核心功能</a> ·
    <a href="#鸿蒙原生体验与优化">鸿蒙原生体验与优化</a> ·
    <a href="#快速开始">快速开始</a> ·
    <a href="#安装方式">安装方式</a> ·
    <a href="#界面示意图">界面示意图</a>
  </p>
</div>

OrcaNext 是用 ArkTS 和 ArkUI 开发的 HarmonyOS NEXT 原生伴侣客户端，参考了上游 [Orca](https://github.com/stablyai/orca) 的移动版。工作区和文件保存在配对电脑上，Agent 也在那里运行。客户端通过局域网直连或 Orca 官方中转（Relay）与电脑通信，配对后采用端到端加密。

## 核心功能

- **连接多台电脑**。扫码或粘贴配对码后，可为每台电脑选择「自动」「仅局域网」或「仅中转」。短暂重连时会延迟显示提示，需要你处理的故障会立即显示。手动开启连接诊断后，可查看脱敏的连接和页面加载耗时。
- **动态与会话**。动态页汇总活跃对话、Bot 头像和每台电脑的活跃数量，支持置顶 Bot、群聊和文件夹。首次加载时显示骨架屏，也可以下拉刷新。在会话页打开右侧抽屉即可切换标签、项目工具和同一台电脑上的工作区。「已完成」状态、未读标记和批量标读结果会原地更新。会话支持全部 47 个启动标识，包括 Pi。
- **Bot 对话、群聊与事项**。在聊天或事项页直接回答「需要你决定」的单题和多题卡片，切换列表与详情时保留草稿。可以管理群聊成员、编辑 Bot 记忆事实、查看记忆历史和只读工具清单。
- **多图与大图浏览**。同一条消息里的多张照片会叠成一副扑克牌，可左右滑动翻看或展开为双列网格。单聊和群聊都支持在 1× 下横滑切图，放大后拖动可平移图片。支持从剪贴板批量粘贴、预上传照片和复用已发送图片的本地预览。历史照片只有摘要时会按需补读。
- **工作区、项目工具与终端**。可浏览和编辑工作区文件，保存前检查冲突。支持查看 Git 改动、PR 检查和聊天中的只读工作流摘要，在「任务」里按多个仓库筛选或通过电脑端搜索。终端支持中文输入、整行发送和直接输入，宽窗可并排显示两个终端。Bot 聊天的右侧抽屉可管理远程网页标签。
- **用量、自动化与分级预加载**。「用量」优先显示订阅返回的首份数据，记住「已用 / 剩余」偏好，页面隐藏、应用切到后台或锁定时自动退订。同一自动化任务的连续运行记录可折叠查看。应用在前台可见、已同意隐私政策、已解锁且连接稳定时，利用空闲时间预加载只读数据。预加载按通道限流，点击操作优先。目录、头像和最近对话的预加载可在服务层分别关闭或统一关闭。

## 鸿蒙原生体验与优化

- **ArkTS 与 ArkUI 原生界面**。业务界面使用原生组件，仅终端网格（`xterm.js`）和禁用网络的静态可视化预览按需使用 `Web` 组件。
- **分层桌面图标与独立启动图**。桌面图标的前景和不透明背景均保留 1024×1024 原始分辨率，冷启动过渡页单独使用 256×256 图标。
- **折叠屏与多窗口**。页面统一避让状态栏、挖孔、底部手势条和软键盘，避免重复留出键盘高度。折叠屏切换形态时布局随之调整，二合一设备支持自定义标题栏和窗口控制键。
- **安全存储**。通过 Asset Store 管理密钥，用 AES-256-GCM 加密本地快照、会话归档、128×128 头像缩略图和保留 30 天的输入草稿。清理数据或更换配对时，共享删除屏障会阻止旧的读取结果重新显示。
- **系统能力**。支持系统相册、文件选择器、系统分享、扫码配对和本地语音听写。应用锁可通过指纹、人脸或锁屏密码验证。界面支持中英文、深浅色和减少动效。
- **滚动与状态反馈**。列表和滚动区域隐藏粗滚动条，仍可正常滚动。原生进度环（`ProgressType.Ring`）表示任务正在运行，静态波形表示监控状态。切换页面时顶部栏颜色随页面调整。

## 快速开始

需要一台运行 [Orca 桌面版](https://github.com/stablyai/orca/releases) 的电脑，以及一台 HarmonyOS 5.0.1（API 13）或更高版本的手机、折叠屏、平板或二合一设备。Bot 事项、记忆和网页标签等功能取决于电脑端 Orca 提供的接口。

### 安装方式

| 渠道 | 如何安装 |
| --- | --- |
| [华为应用市场](https://appgallery.huawei.com/app/detail?id=com.leoneast.orcanext)（正式版，推荐） | 在应用详情页直接安装。开启应用市场的自动更新后即可自动获取新版。 |
| [华为邀请测试](https://appgallery.huawei.com/link/invite-test-wap?taskId=68689fb18dd1665b5bc7d420bd17e22f&invitationCode=8xFkyN8GjfU)（抢先体验） | 用 HarmonyOS NEXT 系统浏览器打开链接，点「开始测试」。首次参与时，按提示同意加入测试群组，再到应用市场安装。测试结束后可改用正式版。 |
| [HAP Store（轻启商店）](https://www.sydxky.cn/detail.php?id=1432)（第三方商店） | 在详情页查看收录版本，按页面说明安装。 |
| [GitHub Releases](https://github.com/real-LEONEAST/OrcaNext/releases/latest)（自签安装） | 下载最新的未签名 HAP 和 `SHA256SUMS.txt`，按下方步骤校验并签名。 |

#### 校验并签名 GitHub 下载包

**未签名 HAP 需要自行签名后才能安装。**

在下载目录用 PowerShell 计算校验值，将 `<unsigned.hap>` 替换为实际文件名。

```powershell
Get-FileHash -Algorithm SHA256 -LiteralPath '<unsigned.hap>'
```

确认结果与 `SHA256SUMS.txt` 中同名文件的值一致，再用匹配目标设备的签名材料和 SDK 的 `hap-sign-tool.jar sign-app` 签名，最后用 `hdc install <signed.hap>` 安装签名后的文件。

### 配对电脑

1. 在电脑的 Orca 设置里打开移动端配对。
2. 在 OrcaNext 点「扫码配对」或粘贴完整配对码，核对电脑信息后点「配对并连接」。不支持扫码的设备会直接展开输入框。
3. 从「动态」打开活跃对话，或在「会话」里切换到「工作区」选择项目。电脑需要保持在线，局域网直连还需要两台设备网络互通。

要再添加一台电脑，在「动态」页点「配对电脑」。配对页用分组卡片引导你获取配对码、确认电脑，遇到相机权限不足、配对码过期或连接失败时会分别提示处理办法。

在「设置 → 电脑连接偏好」里可分别管理每台电脑。配对信息包含官方中转时，可选「自动」「仅局域网」或「仅中转」。连接不顺利时，打开「设置 → 连接诊断」查看详情。

## 界面示意图

以下为脱敏界面示意图（实际界面以最新版为准），电脑、项目和对话均为虚构。手机示例将「会话」移到了「Bots」前面。

| 动态与活跃对话 | Bot 事项与单题回答 | 深色模式下的多题回答 |
| :---: | :---: | :---: |
| <img src="docs/screenshots/phone-home.png" width="270" alt="动态页顶部的四列头像、活跃对话和悬浮底栏"> | <img src="docs/screenshots/phone-session.png" width="270" alt="给 Bot 发送封面图片，再从事项卡片选择配色"> | <img src="docs/screenshots/phone-request-dark.png" width="270" alt="在第二题勾选多项内容，底部可见正在运行的任务和输入栏"> |

**宽屏下可以并排看动态和 Bot 对话**。左侧导航独立悬浮，右侧可以直接对照 Markdown 表格中的两张预览图。

<img src="docs/screenshots/desktop-immersive.png" width="920" alt="深色宽屏分栏，动态列表与 Bot 聊天并排显示，标题栏右侧为窗口控制键">

打开 **设置 → 关于 OrcaNext**，宽屏在右栏显示详情，手机打开二级页面。通用版可从这里访问[项目仓库](https://github.com/real-LEONEAST/OrcaNext)、[上游 Orca](https://github.com/stablyai/orca) 和作者 [LEONEAST 的 GitHub 主页](https://github.com/real-LEONEAST)。点「检查更新」可查询 GitHub 最新正式版。

<img src="docs/screenshots/desktop-about.png" width="920" alt="浅色设置双栏，关于 OrcaNext 展示项目信息与检查更新入口">

## 已知限制

- 状态通知为本地静默通知，只在应用进程存活时更新。进程退出后无法接收远程推送。
- 远程浏览器已在局域网下联调，通过官方中转显示画面仍待真机复验，详见[浏览器复验记录](docs/remote-browser-check.md)。
- 「任务」和「产物」以查看为主，暂不支持在客户端修改 PR。Bot 工具的增删、配置和登录需要在电脑端完成。

## 从源码构建与测试

首次检出时，将根目录的 [build-profile.example.json5](build-profile.example.json5) 复制为 `build-profile.json5`。已有本地配置时保留原文件。用 DevEco Studio 打开项目并同步依赖，在 `File → Project Structure → Signing Configs` 配置调试签名后运行 `entry`。可参考[华为真机调试说明](https://developer.huawei.com/consumer/cn/doc/harmonyOS-faqs/app-debugging-faq-0005/)。

项目目标为 HarmonyOS 26.0.0（API 26）。下面的 Windows 示例使用 DevEco Studio 26，在未配置签名的工程中串行构建 Debug HAP。运行时按提示输入 DevEco Studio 的安装目录。

```powershell
$devEco = Read-Host 'DevEco Studio 安装目录'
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

- [协议与配对流程](docs/protocol-checklist.md) · [Orca 接口对照与验收清单](docs/week4-contract-and-device-checklist.md) · [界面设计与分轮验收](docs/ui-top-down-redesign.md) · [官方移动版功能差异记录](docs/official-feature-parity-gap.md)
- 欢迎[提交 Issue](https://github.com/real-LEONEAST/OrcaNext/issues/new/choose)。请说明版本、设备类型和复现步骤，提交前去掉配对码、密钥和私人会话信息。
- 本项目采用 [MIT License](LICENSE)，随附的上游素材、图标及第三方组件保留各自许可证。
