# OrcaNext

面向 **HarmonyOS NEXT** 的原生 Orca 移动伴侣客户端（ArkTS / ArkUI）。

## 项目简介

`OrcaNext` 参考开源上游 [`stablyai/orca`](https://github.com/stablyai/orca)（MIT 协议）的官方移动客户端（`mobile/`），旨在为鸿蒙 NEXT 设备提供原生、低延迟、端到端加密的 Orca 桌面端远程伴侣体验。

通过扫码或粘贴 `orca://pair?code=...` 配对码绑定桌面 Orca。客户端采用 WebSocket RPC 与 Curve25519 端到端加密，提供局域网直连和 Orca 官方中转两种通道。

## 界面与功能

- 多台已配对电脑可同时在线。首页显示每台电脑的连接状态和通道，工作区与 Bot 对话页可直接切换电脑。
- 工作区支持按仓库筛选和实时搜索分支、名称与路径。会话页可切换 Agent 对话和终端。
- 对话支持 Markdown、行内代码、可横向滚动和复制的代码块，以及可展开的工具调用、思考、单文件变更和附件详情。输入区支持附件、模型、权限、上下文用量和设备支持时的离线中文语音输入。
- 终端支持三档字号、`Ctrl+C`、`Tab`、`Esc` 和本地清屏。
- 设置提供外观、电脑连接偏好、连接诊断和版本信息。诊断可按电脑查看、复制和重新连接，每台电脑在当前运行期间最多保留最近 30 条脱敏连接事件。
- 支持为已部署华为适配的自托管电脑启用离线通知。功能默认关闭。 [开通条件与部署说明](docs/harmony-push.md)
- 主题可选跟随系统、浅色或深色。手机使用单列，宽窗口在满足短边条件时可并排显示列表和详情，进一步加宽时显示独立导航栏。工作区和 Bot 对话列表会突出当前详情对应的行。

## 当前进度

- [x] 阶段 0：初始化本地 Git 仓库（`main` 分支）、基础规范与本机 HarmonyOS 工具链核验。
- [x] 阶段 1：完成[最小协议清单](docs/protocol-checklist.md)与 HarmonyOS NEXT 空壳，已验证未签名 Debug HAP。
- [x] 阶段 2 · 完成局域网配对、端到端加密、RPC 与主机凭证存储，已通过上游向量、本地 Mock 和 Debug HAP 构建。
- [x] 阶段 3 · 完成电脑配对和管理、项目与工作区浏览、实时对话和终端界面。
- [x] 阶段 4 · 接入 Orca 官方中转，支持按电脑选择连接方式。
- [x] 阶段 5 · 完成多电脑同时在线、原生界面重构与 MIT 开源版收口。
- [x] 界面 Round 1 · 重构导航、宽屏布局、系统避让与工作区首读。
- [x] 界面 Round 2 · 重构会话、Markdown、Bot 只读详情和终端。
- [x] 界面 Round 3 · 调整折叠卡、对比度和宽屏选中态，完善配对恢复、加载骨架、无障碍和脱敏连接诊断。真机终验单独记录。 [三轮实施与验收记录](docs/ui-top-down-redesign.md)

## 使用说明

1. 用 DevEco Studio 打开仓库根目录并同步依赖，选择 `entry` 运行配置。项目最低兼容 HarmonyOS 5.0.1（API 13），构建 SDK 为 API 26。
2. 本地运行前，在 DevEco Studio 为目标设备配置调试签名。仓库的签名配置为空，命令行生成的是未签名 HAP。个人证书、私钥和签名设置应保存在本地。
3. 在桌面 Orca 的设置中打开移动端配对。在 OrcaNext 点「扫码配对」或「粘贴配对码」，也可以打开配对链接。确认电脑地址和官方中转支持情况，可填写备注名，然后点「配对并连接」。桌面设备或相机不可用时可直接粘贴。
4. 局域网直连需要客户端能访问电脑提供的地址。配对码支持官方中转时，可在电脑卡片选择「自动」「仅局域网」或「仅中转」。
5. 点击电脑进入工作区，或从「Bot」入口打开对话。打开工作区后，用顶部标签切换 Agent 对话和终端。
6. 在设置或电脑更多菜单里打开「连接诊断」。报告仅含连接状态、偏好、通道、时间、阶段、耗时和固定诊断码，可用「复制脱敏诊断」导出。

## 本地开发环境

本机已核验环境：
- **IDE**：DevEco Studio `26.0.0.865`
- **SDK**：HarmonyOS SDK `26.0.0`（API 26，`26.0.0.105`）
- **开发语言**：ArkTS / ArkUI

在项目根目录用 PowerShell 构建 Debug HAP。

```powershell
$devEco = 'D:\Program Files\Huawei\DevEco Studio'
$env:DEVECO_SDK_HOME = "$devEco\sdk"
$env:JAVA_HOME = "$devEco\jbr"
$env:Path = "$devEco\tools\node;$env:JAVA_HOME\bin;$env:Path"

& "$devEco\tools\ohpm\bin\ohpm.bat" install --all
& "$devEco\tools\hvigor\bin\hvigorw.bat" assembleHap --mode module -p product=default -p module=entry@default -p buildMode=debug --no-daemon --no-parallel
```

构建产物位于 `entry/build/default/outputs/default/entry-default-unsigned.hap`。

## 自动化测试

在项目根目录使用 Node.js 22.15 或更新版本运行。测试覆盖加密协议、配对与凭证删除、多电脑连接、脱敏诊断、对话消息合并、Markdown 和结构化消息、主题对比度、选中态与布局、终端输出缓冲和错误提示。测试直接加载参与 HAP 构建的 ArkTS 代码，使用本地 WebSocket 和系统 API 的测试替身。协议向量来自协议清单固定的上游提交。

```powershell
npm --prefix tests ci
npm --prefix tests test
```

## 开源协议

核心代码采用 [MIT License](LICENSE)。连接通道通过接口接入，仓库提供局域网直连与 Orca 官方中转实现。随附的 TweetNaCl.js 和 noble-hashes 保留各自的许可证。
