# OrcaNext 协议清单

## 参考基线

本文与 [功能差距清单](official-feature-parity-gap.md) 使用同一参照：上游 `stablyai/orca`（MIT）发布版 `v1.4.304`（提交 `4bc25c26e6925c18d440acee96522eb1917e4468`，2026-12-10）；本仓库 `7222d71`（2026-12-06）。正文的源码链接固定在上一次完整审计提交 `8fc0b6ee2fe5ee559959a41541b233b6ff7e32db`（2026-12-04），便于复现；协议若有变更，以新一轮巡检结果为准。[当前基线][upstream]

本文的 MVP 指完成配对、确认桌面在线、浏览仓库与工作区，以及订阅选中工作区的会话标签更新。各节末尾列出关键文件。

## 1. 配对

- 桌面生成 `orca://pair?code=<base64url>`。`orca` 是 scheme，`pair` 是 host，`code` 是 UTF-8 JSON 的无填充 Base64URL 编码。扫码、粘贴和深链接最终解析同一载荷。上游还接受 `orca://pair/#<code>` 等旧 fragment 形式和直接粘贴裸配对码。
- 解码时限制输入与配对码长度，按查询规则取出 `code`，将 `-`、`_` 转回标准 Base64 字符并补足填充，解出字节后按 UTF-8 解析 JSON，再校验配对载荷。配对码上限为 `128 * 1024` 字符，完整输入多留 `1024` 字符。`parsePairingUri` 兼容旧 fragment 和裸码。`parsePairingOffer` 保留经校验的 Relay 邀请及路由供后续使用。
- 配对载荷的 `v` 固定为 `2`。`endpoint` 是桌面公告的直连地址，`deviceToken` 是首次桌面鉴权凭证，`publicKeyB64` 是要固定的桌面 Curve25519 公钥。可选字段为 `pairedDeviceId`、`scope`（`mobile` 或 `runtime`）和 `hostDescriptor`。LAN 应使用手机可达的 `ws://` 或 `wss://` 地址与实际端口。
- 可选 `relay` 仅用于移动配对。字段为 `v: 1`、`directorUrl`、`cellUrl`、`assignmentEpoch`、`relayHostId`、`inviteToken`、`inviteExpiresAt`、`e2eeFraming: 2`。两个 URL 是规范 HTTPS origin。`relayHostId` 和 `inviteToken` 分别为 16 和 43 个 Base64URL 字符，`inviteExpiresAt` 是 Unix 毫秒时间戳。此分支要求 `publicKeyB64` 是规范标准 Base64，解码后恰为 32 字节。
- 用户确认后，上游在可用候选通道上完成 E2EE 鉴权，再用 `status.get` 验证路径。桌面公告 `pairing.ticket-exchange.v1` 时，手机生成 24 个安全随机字节，编码为 48 位小写十六进制，通过 `pairing.exchangeTicket({ deviceToken })` 提交，成功返回 `{ deviceId }`。首次用新 token 鉴权成功后，桌面废弃旧票据。上游在能力缺失或交换失败时保留原 token。
- Relay 首次使用 `inviteToken` 建立外层连接，内层仍使用 `deviceToken`。上游先写配对恢复日志，再以 `pairing.provisionRelay({ reqId, newResumeTokenHash })` 安装手机生成的续连凭证散列。散列为 token 字符串 UTF-8 字节的 SHA-256，再编码为无填充 Base64URL。通过 `pairing.getEndpoints({ installReqId: reqId })` 取得 `installStatus.state: 'committed'` 并核对安装回执后，保存续连凭证和路由。断线恢复以 resume token 接入，按 `pairing.getEndpoints({ resumeConfirmReqId })` 读取 `resumeConfirmation`。轮换安装可以附带 `expectedCurrentHash`，用同一 `reqId` 核对提交状态。
- 持久化本地 `hostId`、名称、`endpoint`、固定的 `publicKeyB64` 和可选 Relay 路由。`deviceToken` 与 Relay 的 `current`、`grace`、`pending` 续连凭证进入系统安全存储，同时保存各自适用的版本、过期时间和请求标识。邀请有效期内的待处理凭证也进入安全存储，配对提交后清除。会话私钥、派生密钥和计数器只存在于当次连接。上游使用 `expo-secure-store`，HarmonyOS 可评估 Asset Store Kit 或用 HUKS 管理加密存储密钥。

源码：[移动端解析][mobile-pair]、[桌面编码][pair]、[配对载荷 schema][offer]、[确认后的流程][pair-flow]、[移动端票据交换][ticket]、[桌面票据交换][desktop-ticket]、[Relay RPC schema][relay-credential]、[主机档案][profile]、[Relay 凭证存储][relay-storage]、[续连确认][resume]。

## 2. 端到端加密

### 直连旧格式

桌面长期保存 Curve25519 密钥对，客户端在每条物理连接上生成临时 32 字节公私钥对。手机发送明文 `{ type: 'e2ee_hello', publicKeyB64 }`，桌面回复 `{ type: 'e2ee_ready' }`。两端用 `nacl.box.before(peerPublicKey, secretKey)` 派生共享密钥，手机用配对时固定的公钥。

加密后的 `e2ee_auth` 携带 `deviceToken`，桌面返回加密的 `e2ee_authenticated`。加密正文用 `nacl.box.after`，即 XSalsa20-Poly1305。字节信封为 `24 字节随机 nonce || 16 字节 MAC || 密文`，文本 WebSocket 帧用标准 Base64 承载整个信封，二进制帧直接承载字节。新版直连优先尝试 v2。按上游策略允许与老桌面使用旧格式，已通过 v2 鉴权的桌面公钥需要记住版本并拒绝降级。

### v2 格式

1. `e2ee_hello` 带 `v: 2`、`clientPublicKeyB64`、`clientNonceB64`、`capabilities` 和 `context`。`e2ee_ready` 带 `desktopPublicKeyB64`、回显的 `clientNonceB64`、`desktopNonceB64`、`selection` 和相同 `context`。两个 nonce 各 32 字节。`context` 绑定 `protocol: 'orca-mobile-e2ee'`、`initiator: 'mobile'`、`responder: 'desktop'` 与 `transport: 'direct' | 'relay'`，Relay 还绑定 `relayHostId`。移动端核对桌面公钥、上下文、nonce 和算法协商结果。
2. HKDF-SHA256 的输入是 `nacl.box.before` 的 32 字节**预计算密钥**，包含 Curve25519 协商与 NaCl 的 HSalsa20 步骤。`salt` 为 SHA-256(`"orca-mobile-e2ee/v2/salt\0" || clientNonce || desktopNonce`)，`info` 为 `"orca-mobile-e2ee/v2/session\0" || SHA-256(transcript)`。`transcript` 按源码规定的顺序编码字段名与字段值，每项用大端 32 位长度标记。派生 96 字节，顺序分成移动端到桌面、桌面到移动端的密钥及 `sessionId`，各 32 字节。
3. 手机发送加密的 `{ type: 'e2ee_auth', v: 2, transcriptHashB64, deviceToken }`。桌面验证后以加密的 `{ type: 'e2ee_authenticated', v: 2, transcriptHashB64 }` 回显握手摘要。双方以成功打开对端加密帧确认密钥。Relay 使用 v2，外层转发字节。
4. 方向和载荷类型各占一字节，移动端到桌面与文本各为 `0`，桌面到移动端与二进制各为 `1`。各方向计数器从 0 开始，跨文本和二进制帧递增，接收方严格核对下一值。42 字节头为 `sessionId[32] || direction[1] || kind[1] || counter[8，大端]`。
5. `xsalsa20-poly1305` 是未声明 cipher 时的默认值。`nonce` 为 `sessionId 前 12 字节 || 2 || direction || kind || 0 || counter[8，大端]`，帧为 `nonce || secretbox(42 字节头 || payload)`。若客户端声明支持 `aes-256-gcm` 且桌面选择它，帧为 `IV[12] || tag[16] || ciphertext`，以 42 字节头为 AAD。IV 为 `sessionId 前 2 字节 || 2 || (direction << 1 | kind) || counter[8，大端]`。两种 v2 密文均以文本帧的标准 Base64 或二进制帧的原始字节发送。

源码：[NaCl 旧格式][legacy]、[客户端握手与确认][handshake]、[直连版本策略][direct-policy]、[桌面鉴权][channel]、[v2 握手契约][v2-contract]、[桌面 v2 会话][desktop-v2]、[密钥派生][keys]、[帧编码][frames]、[AES-GCM 字节顺序][gcm]、[上游 v2 测试向量][fixtures]。

### HarmonyOS NEXT API 26 实现评估

| 路径 | 可行性与验证项 |
| --- | --- |
| 原生 Crypto Architecture Kit | 本机 SDK 声明提供 `createRandom`、`createKeyAgreement('X25519')`、`createKdf`（HKDF）和 `createCipher`（含 AES-GCM 所需的 `GcmParamsSpec`）。可用原生安全随机数，评估用原生 X25519 后补兼容的 HSalsa20，再做 HKDF。须验证 32 字节公钥导入导出、字节序、标签拆装和上游测试向量。该 SDK 声明未列出 NaCl 所需的 XSalsa20-Poly1305。 |
| JS/TS 库与 ArkTS 封装 | 阶段 2 优先验证经过审计、许可证兼容的 NaCl 库（上游用 TweetNaCl）。使用原生安全随机数，封装 `box.before`、`secretbox` 和 Base64/UTF-8 处理。库应在 API 26 上实测编译、字节互操作和性能，尤其是第三方 JS 接入、`Uint8Array`/`ArrayBuffer` 边界与大端计数器。初期实现 XSalsa20 路径即可对齐默认套件。AES-GCM 可后续协商接入。 |

阶段 2 通过 Crypto Architecture Kit 获取随机数，用 TweetNaCl.js 1.0.3 的 Curve25519 和 XSalsa20-Poly1305，以及 noble-hashes 2.4.0 的 SHA-256 和 HKDF。TweetNaCl 的封装改为 ESM，并移除浏览器和 Node 的随机数初始化。noble-hashes 保留 ESM 发布包中 SHA-256 和 HKDF 使用的模块。两个库的原始许可证随源码保存。阶段 2 仅协商默认 XSalsa20 套件。

## 3. WebSocket RPC

**建立连接**

- LAN 连接配对载荷中的 `endpoint`，随后开始上述 E2EE 握手。只有收到经解密和验证的 `e2ee_authenticated` 才发布 RPC 已连接状态。遇到认证拒绝需区分凭证失效和旧桌面拒绝 v2 hello。直连的 `4001` 要结合握手阶段判断。
- 官方 Relay 连接 `wss://<cell-host>/v1/connect/<relayHostId>`。外层使用 `Authorization: Bearer <invite 或 resume token>`，并兼容首帧 `{ type: 'relay-auth', v: 1, mode: 'connect', credential }`。native WebSocket 可同时携带 `x-orca-e2ee-hello`（v2 hello 的 UTF-8 JSON 经 Base64URL 编码）。收到成功的 `relay-hello` 后确认 `credentialKind` 为 `invite` 或 `resume`，读取 `leaseExpiresAt`。仅当 `e2eeHelloForwarded` 未置位时补发 `e2ee_hello`。收到了外层 hello 后仍需要完成桌面 E2EE 鉴权。
- Relay 拨号失败时，邀请使用 `directorUrl` 的 WebSocket，通过首帧 `relay-auth` 查询。续连使用 HTTPS `POST /v1/resolve`。Director 返回同一 HTTPS origin 和同一 `assignmentEpoch` 时，可以沿用原分配重拨。节点主动发来的 `relay-moved` 需要提高 epoch，同 epoch 换地址与旧 epoch 都应拒绝。更新后的路由会在拨号前保存。恢复时按关闭码区分凭证失效、桌面离线、节点切换和短时限流。

上游固定提交与当前 `main`（`fa71d2f0d1e935b1a6fa96435b61f7a001db1fc2`）均同时尝试 LAN 与 Relay，配对总限时为 25 秒，邀请路由查询单次为 5 秒。已配对的续连验证单次为 12 秒，HTTPS 路由查询在超时后从 5 秒延长到 10 秒。Director 确认原分配时，配对停顿至少 250 毫秒再重拨，续连通常也会重拨原节点。 [上游配对限时][pair-timeout]、[候选恢复][pair-relay-recovery]、[续连查询][resume-director]、[续连验证][relay-establish]、[路由回退][route-fallback]

OrcaNext 的自动模式先试 LAN，失败后转入 Relay。为慢网分别预留节点拨号 25 秒、Director 查询 15 秒和桌面握手 20 秒。配对时验证桌面状态最多等 30 秒，遇到短时故障最多再试两轮，已配对主机在短时故障后继续后台重连。公网中转沿用系统代理和证书验证。HTTPS 查询禁止重定向，界面使用固定文案和诊断码。

**加密前的 JSON 帧**

| 类型 | 最小字段与语义 |
| --- | --- |
| 请求 | `{ id, deviceToken, method, params? }`，`id` 为字符串。上游物理发送器追加设备 token。桌面以已认证会话解析身份，拒绝用请求字段替换凭证。 |
| 成功响应 | `{ id, ok: true, result, _meta? }`，通常含 `_meta.runtimeId`。 |
| 失败响应 | `{ id, ok: false, error: { code, message, data? }, _meta? }`。 |
| 订阅推送 | 沿用请求 `id`，一个订阅可收到多个 `{ id, ok: true, streaming: true, result }`。`result.type` 随方法定义，如 `session.tabs.subscribe` 的 `snapshot`、`updated`、`end`。释放按订阅方法规定传入对应标识。 |
| 等待保活 | `{ _keepalive: true }` 用于长请求的等待提示。WebSocket 控制帧 ping/pong 由通道处理。 |

**保活与重连**

直连桌面默认每 15 秒发送 WebSocket ping，连续 3 次未见活跃证据后清理连接。移动端另以加密的 `status.get({ probe: true })` 进行活跃性探测，常规探测超时 8 秒。直连从 0.5 秒退避至 60 秒，频繁失败后放慢至 90 秒，部分路径还有独立的休眠策略。Relay 传输重试有抖动，常规上限 30 秒，明确离线和限流条件用各自策略。应用回前台或网络变化可以触发探测或重新拨号。重连重新鉴权并按方法恢复所需订阅。旧连接的未确认写请求可能已生效，应报告投递结果不明。

**MVP 方法**

| 用途 | RPC |
| --- | --- |
| 确认鉴权后的连通性、读取桌面状态和能力 | `status.get`，保活时使用 `{ probe: true }` |
| 换取设备专用 token | `pairing.exchangeTicket`，以服务端公告能力为条件 |
| Relay 安装、恢复确认和轮换 | `pairing.provisionRelay`、`pairing.getEndpoints` |
| 浏览桌面仓库与工作区 | `repo.list`、`worktree.list` |
| 列出和跟踪选中工作区的会话标签 | `session.tabs.list`、`session.tabs.subscribe`、`session.tabs.unsubscribe`，使用 `worktree` 选择器，取消单条订阅时附上对应的 `subscriptionId` |

官方移动端在鉴权后还用 `runtime.clientCapabilities.update({ clientCapabilities })` 公告客户端支持的能力。实现时只公告客户端已经能处理的特性。 [客户端能力协商][client-capabilities]

源码：[直连拨号与鉴权][direct-socket]、[Relay 接入][relay-link]、[外层 schema][relay-hello]、[Director 路由][director]、[Relay 关闭码][relay-close]、[RPC 帧类型][rpc-wire]、[桌面分发][dispatch]、[RPC 等待帧][rpc-envelope]、[桌面心跳][heartbeat]、[移动端探测][liveness]、[直连退避][retry]、[Relay 退避][relay-retry]、[status.get][status]、[repo.list][repo]、[worktree.list][worktree]、[会话标签接口][tabs]、[取消订阅][unsubscribe]。

**阶段 3 会话内容与发送**

| 用途 | 上游 RPC | 客户端接口 |
| --- | --- | --- |
| 读取结构化聊天历史 | `agentSession.history({ sessionId, direction, cursor?, limit? })`。结果内含 `ok` 和 `page`，重置时同样带一页历史。 | `readChat` |
| 跟踪结构化聊天 | `agentSession.subscribe({ sessionId })`。事件包括 `snapshot`、`batch`、`reset`、`end`。取消用 `agentSession.unsubscribe({ sessionId, subscriptionId })`，其中 `subscriptionId` 为当前连接的订阅请求 ID。 | `subscribeChat`，返回带 `unsubscribe()` 的句柄 |
| 发送结构化聊天文本 | `agentSession.send({ envelope, body })`。从历史页或订阅取运行代次 `fence`，用它生成包含 `expectedRuntimeFence`、操作 ID 和规范 JSON SHA-256 摘要的信封。 | `prepareChatMessage` 后调用 `sendChat`，保留操作 ID 便于核对结果 |
| 读取 PTY 历史或屏幕 | `terminal.read({ terminal, cursor?, limit?, screen? })`。从标签取 `terminal` 句柄，结果在 `terminal` 字段内。 | `readTerminal` |
| 跟踪 PTY 输出 | `terminal.subscribe({ terminal })` 兼容 JSON 输出，接收回放、`data` 和 `end`。取消用 `terminal.unsubscribe({ subscriptionId: terminal, requestId })`。设备视口绑定需实现上游二进制终端子协议。 | `subscribeTerminal`，返回带 `unsubscribe()` 的句柄 |
| 写入 PTY | `terminal.send({ terminal, text?, enter?, interrupt? })`。将 `send.accepted` 与 `bytesWritten` 用于反馈。 | `sendTerminal` |

标签用 `worktree` 选择器，优先传 `id:<工作区 ID>`，以便按当前物理连接的请求 ID 精确取消订阅。普通 RPC 的未确认写入在断线后由界面提示投递结果未知，重连只恢复订阅。结构化聊天使用 `agent-session.structured.v1` 和 `agent-session.structured.claude.v1`，首个标签请求前通过 `runtime.clientCapabilities.update` 公告。源码见 [结构化历史与发送][agent-session]、[聊天订阅][agent-subscribe]、[终端读取][terminal-read]、[终端订阅][terminal-subscribe] 和 [终端发送][terminal-send]。

界面可从 UIAbility 的共享 LocalStorage 取得 `orcaClient`。调用 `parsePairing` 预览配对目标，确认后调用 `pair`；已保存的主机用 `listHosts` 与 `connect(hostId)`。使用 `observeConnection` 读连接状态，业务 RPC 从 `rpc` 属性取得。主机非凭证字段和按公钥记忆的 v2 鉴权版本存于 Preferences，设备 token 存于 Asset Store。超出单条 Asset 上限的凭证按字节分片。 [Asset Store 大小与属性][asset-add]

## 4. 可插拔通道

`Transport.ets` 定义 `connect(listener)`、`send(frame)` 和 `close()`。`TransportListener` 接收文本或 `ArrayBuffer` 帧、关闭码和可选错误通知。适配器先注册监听，再打开连接并按顺序交付帧。`connect` 成功表示传输可用，协议层再确认 E2EE 与 RPC 就绪。组装处注入通道工厂，默认使用 `TransportType.LAN`（`lan`）。

- **LAN** 直接用 `@kit.NetworkKit` 的 `webSocket` 连接 `endpoint`，转发文本和二进制帧。阶段 2 在此处核对本地网络权限、实际桌面监听地址和防火墙。 [HarmonyOS WebSocket API][hmos-ws]
- **官方 Relay** 由适配器处理外层鉴权、路由、关闭码和租约信号。配对/会话逻辑管理凭证的安装与轮换，E2EE 层接收经过校验的 Relay 路由上下文。LAN 与 Relay 共用 E2EE 和 RPC 编解码。
- **UU P2P 扩展** 可以在独立可选模块里建立映射并返回可达端点，复用直连协议及 `transport: 'direct'` 上下文。由外部装配注入 `Transport` 实现或设置直连端点。隧道配置、鉴权、生命周期、专有依赖和资源归扩展模块，核心层保持 MIT。

阶段 2 的测试覆盖配对 token 再登录、v2 两个方向的帧计数、二进制帧、降级拒绝、活跃探测和订阅重连。字节基准来自固定提交的 [v2 测试向量][fixtures] 与 [帧编码][frames]。联调通过本机回环 WebSocket 和 HarmonyOS API 测试替身执行，鸿蒙网络与凭证接口由 HAP 编译验证。

[mobile-pair]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/pairing/pairing.ts
[pair]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/shared/remote-runtime/pairing/pairing.ts
[offer]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/shared/remote-runtime/pairing/mobile-relay-pairing-offer.ts
[pair-flow]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/pairing/pre-profile-pairing-coordinator.ts
[ticket]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/pairing/pairing-ticket-exchange.ts
[desktop-ticket]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/main/runtime/rpc/server/pairing/pairing-ticket-exchange.ts
[relay-credential]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/shared/remote-runtime/relay/mobile-relay-credential-contract.ts
[profile]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-catalog/host-profile.ts
[relay-storage]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/host-credentials/mobile-relay-credential-bundle.ts
[resume]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/transport/relay/mobile-relay-resume-confirmation.ts
[legacy]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/transport/encryption/e2ee.ts
[handshake]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/shared/remote-runtime/e2ee/paired-e2ee-client-handshake.ts
[direct-policy]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/shared/remote-runtime/e2ee/paired-e2ee-framing-policy.ts
[channel]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/main/runtime/rpc/mobile/e2ee/e2ee-channel.ts
[v2-contract]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/shared/remote-runtime/e2ee/mobile-e2ee-v2-contract.ts
[desktop-v2]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/main/runtime/rpc/mobile/e2ee/mobile-e2ee-v2-desktop-session.ts
[keys]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/shared/remote-runtime/e2ee/node/mobile-e2ee-v2-node-key-schedule.ts
[frames]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/shared/remote-runtime/e2ee/mobile-e2ee-v2-framing.ts
[gcm]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/shared/remote-runtime/e2ee/node/paired-e2ee-node-primitives.ts
[fixtures]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/shared/remote-runtime/e2ee/mobile-e2ee-v2-fixtures.ts
[direct-socket]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/transport/rpc/rpc-client-socket-session.ts
[relay-link]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/transport/encryption/mobile-relay-e2ee-link.ts
[relay-hello]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/shared/remote-runtime/relay/mobile-relay-phone-protocol.ts
[director]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/cloud/apps/relay-edge/src/director.ts
[relay-close]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/shared/remote-runtime/relay/mobile-relay-close-codes.ts
[rpc-wire]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/transport/rpc/rpc-wire-types.ts
[dispatch]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/main/runtime/rpc/server/runtime-rpc-websocket-dispatch.ts
[rpc-envelope]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/shared/remote-runtime/rpc/runtime-rpc-envelope.ts
[heartbeat]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/main/runtime/rpc/transports/websocket/remote-runtime-server-heartbeat.ts
[liveness]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/transport/rpc/rpc-session-liveness-watchdog.ts
[retry]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/transport/rpc/rpc-client-reconnect-schedule.ts
[relay-retry]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/transport/relay/mobile-relay-retry-delays.ts
[status]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/main/runtime/rpc/methods/host-management/status.ts
[repo]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/main/runtime/rpc/methods/projects/repo.ts
[worktree]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/main/runtime/rpc/methods/workspaces/worktree-catalog-methods.ts
[tabs]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/main/runtime/rpc/methods/session-tabs/session-tabs.ts
[unsubscribe]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/main/runtime/rpc/methods/session-tabs/session-tabs-unsubscribe.ts
[client-capabilities]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/transport/connection/mobile-runtime-client-capabilities.ts
[agent-session]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/main/runtime/rpc/methods/structured-sessions/structured-agent-session.ts
[agent-subscribe]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/main/runtime/rpc/methods/structured-sessions/subscriptions/structured-agent-session-subscribe-method.ts
[terminal-read]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/main/runtime/rpc/methods/terminal/terminal-query-methods.ts
[terminal-subscribe]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/main/runtime/rpc/methods/terminal/terminal-subscribe-method.ts
[terminal-send]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/main/runtime/rpc/methods/terminal/terminal-send-method.ts
[asset-add]: https://developer.huawei.com/consumer/en/doc/harmonyos-guides/asset-js-add/
[upstream]: https://github.com/stablyai/orca/commit/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db
[pair-timeout]: https://github.com/stablyai/orca/blob/fa71d2f0d1e935b1a6fa96435b61f7a001db1fc2/mobile/app/pair-confirm.tsx
[pair-relay-recovery]: https://github.com/stablyai/orca/blob/fa71d2f0d1e935b1a6fa96435b61f7a001db1fc2/mobile/src/pairing/pairing-relay-candidate.ts
[resume-director]: https://github.com/stablyai/orca/blob/fa71d2f0d1e935b1a6fa96435b61f7a001db1fc2/mobile/src/transport/relay/mobile-relay-resume-director.ts
[relay-establish]: https://github.com/stablyai/orca/blob/fa71d2f0d1e935b1a6fa96435b61f7a001db1fc2/mobile/src/transport/relay/mobile-relay-session-establisher.ts
[route-fallback]: https://github.com/stablyai/orca/blob/fa71d2f0d1e935b1a6fa96435b61f7a001db1fc2/mobile/src/transport/relay/mobile-relay-director-fallback.ts
[hkdf-doc]: https://github.com/openharmony/docs/blob/master/en/release-notes/OpenHarmony-v5.0.0-release.md
[hmos-ws]: https://developer.huawei.com/consumer/en/doc/harmonyos-references/js-apis-websocket/
