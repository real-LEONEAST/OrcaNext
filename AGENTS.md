# OrcaNext Agent Guidelines

本文件用于约束参与 `OrcaNext` 开发的协调者、Codex、Pi 及其他自动化代理。

## 1. 项目定位与架构边界

- **项目目标**：HarmonyOS NEXT 原生 Orca 移动伴侣客户端（ArkTS / ArkUI）。
- **参考上游**：`stablyai/orca`（MIT 协议，官方移动版位于 `mobile/`，采用 WebSocket RPC + Curve25519 端到端加密，支持 `orca://pair?code=...` 配对）。
- **开源边界**：
  - 核心工程与协议层保持纯 MIT、干净可开源。
  - 将“底层连接方式”抽成可插拔通道层，优先实现 **LAN 局域网直连** 与 **Orca 官方 Relay**。
  - 后续可选的 **UU 端口映射 P2P 隧道模块**（参考同级目录 `../UUHarmony`）必须与核心层解耦，不污染核心 MIT 模块。

## 2. 开发与协作规则

- **严格按阶段推进**：每次只执行用户明确指定的当前阶段任务，不擅自扩大范围或自动进入下一阶段。
- **本机资源限制**：开发机为 Windows 16GB 内存，执行大型编译或构建时必须控制并行度，避免 OOM 或系统卡死。
- **环境安全约束**：
  - 不重装系统/开发工具，不清理全局缓存。
  - 不自动操作用户的日用手机（`hdc` 安装/调试真机前需明确确认）。
  - 严禁提交任何签名证书、私钥、Token 或本地敏感配置（`*.p12`、`*.p7b`、`*.cer`、`*.key`、`.env*` 等）。
  - 推送 GitHub 前必须先与用户确认仓库可见性（私有/公开）与推送范围。
- **编排清理**：若通过 Orca 编排派发 Codex，任务完成后顺手执行 `codex archive` 归档临时会话。

## 3. 本机 HarmonyOS 工具链路径（已核验）

命令行下 `hvigorw` / `ohpm` / `hdc` 默认未加入全局 `PATH`，构建或检查时请显式使用以下路径并设置环境变量：

- **DevEco Studio**：`D:\Program Files\Huawei\DevEco Studio`（版本 `26.0.0.865`）
- **SDK 根目录（`DEVECO_SDK_HOME`）**：`D:\Program Files\Huawei\DevEco Studio\sdk`
- **HarmonyOS SDK 版本**：`HarmonyOS 26.0.0`（API 26，`26.0.0.105`）
- **内置 Node**：`D:\Program Files\Huawei\DevEco Studio\tools\node\node.exe`
- **ohpm**：`D:\Program Files\Huawei\DevEco Studio\tools\ohpm\bin\ohpm.bat`
- **hvigorw**：`D:\Program Files\Huawei\DevEco Studio\tools\hvigor\bin\hvigorw.bat`
- **hdc**：`D:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe`
- **JBR Java**：`D:\Program Files\Huawei\DevEco Studio\jbr\bin\java.exe`

## 4. 汇报规范

- 面向用户统一使用通俗易懂的中文，**结论先行、少用黑话**。
- 所有改动必须基于实际核对与验证证据，不臆测结果。
- 每次汇报末尾固定包含三项：**已完成**、**未完成**、**下一步建议**。
