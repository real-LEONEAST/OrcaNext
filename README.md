# OrcaNext

面向 **HarmonyOS NEXT** 的原生 Orca 移动伴侣客户端（ArkTS / ArkUI）。

## 项目简介

`OrcaNext` 参考开源上游 [`stablyai/orca`](https://github.com/stablyai/orca)（MIT 协议）的官方移动客户端（`mobile/`），旨在为鸿蒙 NEXT 设备提供原生、低延迟、端到端加密的 Orca 桌面端远程伴侣体验。

核心协议与能力方向：
- 支持扫码或粘贴 `orca://pair?code=...` 配对码绑定桌面端 Orca。
- 采用 WebSocket RPC + Curve25519 端到端加密通信。
- 底层连接通道抽象为可插拔架构，便于按网络环境切换最优链路。

## 架构规划（分阶段推进）

1. **核心层（纯 MIT、干净可开源）**
   - 抽象可插拔通道层（Transport Abstraction）。
   - 优先实现 **LAN 局域网直连** 与 **Orca 官方 Relay** 两种标准通道。
2. **可选扩展阶段**
   - 接入可选的 **UU 端口映射 P2P 隧道模块**（参考同级项目 `UUHarmony` 的端口映射方案），将桌面端 Orca（`127.0.0.1:6768`）直接映射进客户端，降低海外 Relay 延迟且无需额外后台保活。

## 当前进度

- [x] 阶段 0：初始化本地 Git 仓库（`main` 分支）、基础规范与本机 HarmonyOS 工具链核验。
- [x] 阶段 1：完成[最小协议清单](docs/protocol-checklist.md)与 HarmonyOS NEXT 空壳，已验证未签名 Debug HAP。
- [x] 阶段 2 · 完成局域网配对、端到端加密、RPC 与主机凭证存储，已通过上游向量、本地 Mock 和 Debug HAP 构建。
- [x] 阶段 3 · 完成电脑配对和管理、项目与工作区浏览、实时对话和终端界面。

## 第一版试用说明

1. 用 DevEco Studio 打开仓库根目录，等待依赖同步。选择 `entry` 运行配置和 API 26 的 HarmonyOS NEXT 模拟器或手机。
2. 使用 DevEco Studio 的签名配置为目标准备本地调试签名，再点击运行。仓库中的签名配置为空，命令行生成的 `entry-default-unsigned.hap` 是未签名产物。个人证书、私钥和签名设置请保留在本地。
3. 手机或模拟器需要能访问电脑 Orca 提供的局域网地址。打开桌面 Orca 的移动端配对界面，在 OrcaNext 点「+ 添加电脑」，扫描二维码或粘贴链接、裸配对码。检查显示的电脑地址，可填写备注名，然后点「配对并连接」。模拟器不支持扫码时可以手动粘贴。
4. 进入电脑的「项目与工作区」，按仓库筛选并打开一个工作区。切换顶部会话标签可阅读和发送对话消息，或查看终端输出、发送命令和中断当前命令。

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

在项目根目录使用 Node.js 22.15 或更新版本运行。测试覆盖加密协议、配对与凭证删除、对话消息合并、终端输出缓冲和错误提示。测试直接加载参与 HAP 构建的 ArkTS 代码，使用本地 WebSocket 和系统 API 的测试替身。测试向量来自协议清单固定的上游提交。

```powershell
npm --prefix tests ci
npm --prefix tests test
```

## 开源协议

核心代码采用 [MIT License](LICENSE)。随附的 TweetNaCl.js 和 noble-hashes 保留各自的许可证。
