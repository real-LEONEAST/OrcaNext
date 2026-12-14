<div align="center">
  <img src="AppScope/resources/base/media/app_icon.png" width="88" height="88" alt="OrcaNext 图标">
  <h1>OrcaNext</h1>
  <p>在鸿蒙手机、平板和 MateBook 上接手电脑里的 Orca Agent 任务。</p>
  <p>
    <a href="https://github.com/real-LEONEAST/OrcaNext/releases/latest">下载最新版本</a> ·
    <a href="#快速开始">配对与安装</a> ·
    <a href="docs/official-feature-parity-gap.md#当前对齐情况">功能对照</a>
  </p>
</div>

OrcaNext 是使用 ArkTS 和 ArkUI 开发的 HarmonyOS NEXT 客户端，参考上游 [stablyai/orca](https://github.com/stablyai/orca) 的移动版。工作区和 Agent 运行在配对电脑上，手机通过局域网直连或 Orca 官方中转连接，配对后的数据端到端加密。

## 快速开始

1. 在电脑上运行 [Orca](https://github.com/stablyai/orca/releases)。在电脑 Orca 的设置里打开移动端配对。
2. 从 [GitHub Releases](https://github.com/real-LEONEAST/OrcaNext/releases/latest) 下载无签名 HAP 和校验文件。
3. 在空首页点「扫码配对」或「粘贴」，确认电脑后点「配对并连接」。已配对时从首页右上角添加其他电脑。
4. 局域网要求手机与电脑网络互通。配对码带官方中转时，可在电脑卡片菜单中选「自动」「仅局域网」或「仅中转」，也可打开「连接诊断」。

最低兼容 HarmonyOS 5.0.1（API 13），使用较新的 HarmonyOS SDK 构建。部分功能取决于桌面 Orca 版本、使用的 Agent 和设备能力。

真机安装需要与设备匹配的调试签名：用 DevEco Studio 打开仓库并配置调试签名，或使用 SDK 的 `hap-sign-tool.jar` 给下载的 HAP 签名后再用 `hdc install` 安装。

## 主要功能

- **远程接手 Agent**：创建工作区和会话，审批、回答提问、停止生成，查看多台电脑的活跃对话。
- **聊天与文件**：消息排队、发送回执、附件与图片、斜杠命令和 @ 引用；查看工作区文件、Git 改动和 PR 检查。
- **Bot、用量与自动化**：Bot 对话、群聊与任务项，按电脑查看账号用量，管理自动化任务。
- **终端与浏览器**：创建和管理终端，宽窗显示两个终端；查看并操作桌面 Orca 内置浏览器。

## 界面截图

界面在 Mate 80 Pro Max 和 MateBook Pro S 上实拍，电脑、工作区和会话使用演示数据。

| 手机工作区 | 手机 Agent 会话 |
| --- | --- |
| <img src="docs/screenshots/phone-workspaces.png" width="270" alt="手机上按项目展示工作区、Agent 会话和运行状态"> | <img src="docs/screenshots/phone-session.png" width="270" alt="手机上显示完整对话、工具活动和文件变更摘要"> |

**MateBook 宽屏工作区与文件变更**

![MateBook 上并排显示导航、工作区和 Agent 会话](docs/screenshots/matebook-workspace.png)

## 已知限制

- 内置浏览器已通过局域网联调，经官方中转显示画面仍待复验。[浏览器复验记录](docs/remote-browser-check.md)
- 华为后台通知默认关闭，启用需要 Push Kit 权限、匹配签名和兼容的主机适配。[鸿蒙离线通知说明](docs/harmony-push.md)
- 各模块已实现的范围与待复验项见 [功能差异清单](docs/official-feature-parity-gap.md#当前对齐情况)。

## 从源码构建

用 DevEco Studio 打开仓库并同步依赖，选择 `entry` 运行配置。Windows 下也可在项目根目录构建 Debug HAP（把路径改为本机安装位置）：

```powershell
$devEco = 'D:\Program Files\Huawei\DevEco Studio'
$env:DEVECO_SDK_HOME = "$devEco\sdk"
$env:JAVA_HOME = "$devEco\jbr"
$env:Path = "$devEco\tools\node;$env:JAVA_HOME\bin;$env:Path"

& "$devEco\tools\ohpm\bin\ohpm.bat" install --all
& "$devEco\tools\hvigor\bin\hvigorw.bat" assembleHap --mode module -p product=default -p module=entry@default -p buildMode=debug --no-daemon --no-parallel
```

无签名产物位于 `entry/build/default/outputs/default/entry-default-unsigned.hap`。调试证书、私钥和签名配置只保存在本地。

使用 Node.js 22.15 或更新版本运行自动化测试：

```powershell
npm --prefix tests ci
npm --prefix tests test
```

## 开发文档与许可

- [协议与配对流程](docs/protocol-checklist.md)
- [签名、安装与实况窗权益](docs/signing.md)
- [上游协议巡检记录](docs/upstream-protocol-patrol.md)
- [后续开发路线图](docs/roadmap-2026q4.md)
- [与 PodPilot 的对比](docs/podpilot-comparison.md)
- [界面设计与分轮验收](docs/ui-top-down-redesign.md)
- [官方移动版功能差异](docs/official-feature-parity-gap.md)

项目采用 [MIT License](LICENSE)。随附的上游素材、图标与第三方组件保留各自的许可证。
