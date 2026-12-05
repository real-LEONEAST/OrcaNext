<div align="center">
  <img src="AppScope/resources/base/media/app_icon.png" width="88" height="88" alt="OrcaNext 图标">
  <h1>OrcaNext</h1>
  <p>在鸿蒙手机、平板和 MateBook 上接手电脑里的 Orca Agent 任务。</p>
  <p>
    <a href="https://github.com/real-LEONEAST/OrcaNext/releases/latest">下载最新版本</a> ·
    <a href="#快速开始">配对与安装</a> ·
    <a href="docs/official-feature-parity-gap.md#v010-对齐情况">功能对照</a>
  </p>
</div>

OrcaNext 是使用 ArkTS 和 ArkUI 开发的 HarmonyOS NEXT 客户端，参考上游 [stablyai/orca](https://github.com/stablyai/orca) 的移动版。工作区和 Agent 运行在配对电脑上。设备通过局域网直连或 Orca 官方中转连接，配对后的数据采用端到端加密。

## 快速开始

1. 在电脑上运行 [Orca](https://github.com/stablyai/orca/releases)。在电脑 Orca 的设置里打开移动端配对。
2. 从 [GitHub Releases](https://github.com/real-LEONEAST/OrcaNext/releases/latest) 下载 v0.1.1 的无签名 HAP 和 `SHA256SUMS.txt`。真机安装需要与目标设备匹配的调试签名。
3. 在 OrcaNext 空首页点「扫码配对」或「粘贴」，确认电脑后点「配对并连接」。已配对时从首页右上角的加号添加其他电脑。
4. 局域网直连要求设备与电脑网络互通。配对码带官方中转时，可以在电脑卡片的菜单中选「自动」「仅局域网」或「仅中转」，也可以在这里打开「连接诊断」。

项目最低兼容 HarmonyOS 5.0.1（API 13），使用 API 26 构建。部分功能取决于桌面 Orca 版本、使用的 Agent 和设备能力。

**校验下载。** 在下载目录运行 `Get-FileHash -Algorithm SHA256 -Path .\OrcaNext-*-unsigned.hap`，将结果与 `SHA256SUMS.txt` 中同一文件名对应的值比较。

**签名并安装。** 从源码运行时，用 DevEco Studio 打开仓库并连接真机，在项目结构的「签名配置」中生成或配置调试签名，再运行 `entry`。若已准备好适用的调试签名材料，也可使用 SDK 的 `hap-sign-tool.jar sign-app` 给下载的 HAP 签名，再用 `hdc install` 安装签名后的包。[华为真机调试说明](https://developer.huawei.com/consumer/cn/doc/harmonyOS-faqs/app-debugging-faq-0005/) · [华为命令行签名说明](https://developer.huawei.com/consumer/cn/doc/harmonyOS-guides/ide-command-line-building-app/)

## 主要功能

- **远程接手 Agent**。创建工作区和会话，审批、回答提问、停止生成，查看多台电脑的活跃对话。支持续接的主机可继续中断的任务。
- **聊天与文件**。支持消息排队和发送结果确认、附件与图片粘贴、斜杠命令及 @ 引用。工具活动和文件变更可折叠。也可以查看工作区文件、Git 改动和 GitHub PR 检查。
- **Bot、用量与自动化**。搜索并打开 Bot 对话，查看任务项、群聊及自动化执行情况，按电脑查看 Codex、Antigravity 等账号用量。
- **终端与浏览器**。兼容主机上可创建和管理终端，宽窗可同时显示两个终端。支持在设备上查看和操作桌面 Orca 内置浏览器。

## 界面截图

以下是在 Mate 80 Pro Max 和 MateBook Pro S 上实拍的 v0.1.0 界面，电脑、工作区和会话均使用演示数据。

| 手机工作区 | 手机 Agent 会话 |
| --- | --- |
| <img src="docs/screenshots/phone-workspaces.png" width="270" alt="手机上按项目展示工作区、Agent 会话和运行状态"> | <img src="docs/screenshots/phone-session.png" width="270" alt="手机上显示完整对话、工具活动和文件变更摘要"> |

**MateBook 宽屏工作区与文件变更**

![MateBook 上并排显示导航、工作区和 Agent 会话，聊天中展开三个示例文件变更](docs/screenshots/matebook-workspace.png)

## 已知限制

- Mate 80 Pro Max 已实测从空首页扫码到成功配对。空首页直接粘贴已通过模拟验证，仍待真机复验。
- 内置浏览器已通过局域网联调，经官方中转显示浏览器画面仍待真机复验。[浏览器复验记录](docs/remote-browser-check.md)
- 华为后台通知默认关闭。启用需要开通 Push Kit、配置匹配签名，并在兼容的自托管 Orca 主机上部署适配。[鸿蒙离线通知说明](docs/harmony-push.md)
- 各模块已实现的范围与待复验项见 [v0.1.0 功能差异清单](docs/official-feature-parity-gap.md#v010-对齐情况)。

## 从源码构建

使用 DevEco Studio 打开仓库并同步依赖，选择 `entry` 运行配置。已验证的工具链为 DevEco Studio `26.0.0.865` 和 HarmonyOS SDK `26.0.0.105`。

Windows 下可在项目根目录构建 Debug HAP。将下例中的安装路径改为本机路径。

```powershell
$devEco = 'D:\Program Files\Huawei\DevEco Studio'
$env:DEVECO_SDK_HOME = "$devEco\sdk"
$env:JAVA_HOME = "$devEco\jbr"
$env:Path = "$devEco\tools\node;$env:JAVA_HOME\bin;$env:Path"

& "$devEco\tools\ohpm\bin\ohpm.bat" install --all
& "$devEco\tools\hvigor\bin\hvigorw.bat" assembleHap --mode module -p product=default -p module=entry@default -p buildMode=debug --no-daemon --no-parallel
```

无签名产物位于 `entry/build/default/outputs/default/entry-default-unsigned.hap`。调试证书、私钥和签名配置请保存在本地。

使用 Node.js 22.15 或更新版本运行自动化测试。

```powershell
npm --prefix tests ci
npm --prefix tests test
```

## 开发文档与许可

- [协议与配对流程](docs/protocol-checklist.md)
- [界面设计与分轮验收](docs/ui-top-down-redesign.md)
- [官方移动版功能差异](docs/official-feature-parity-gap.md)

项目采用 [MIT License](LICENSE)。随附的上游素材、图标与第三方组件保留各自的许可证。
