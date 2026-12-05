# 鸿蒙离线通知

OrcaNext 的「设置 → 离线通知」按电脑启用，默认关闭。具有配对权限的自托管 Orca 主机可以装载本仓库的华为适配。手机通过现有端到端加密连接登记系统 Push Token，主机在 Orca 运行时将 Agent 提醒交给 Push Kit。手机应用处于后台或退出后，系统仍可显示通知。设备暂时断网时，华为按照消息有效期缓存。点按提醒后，应用重新连接电脑，再定位到原会话。 [华为通知消息与点击动作](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/push-send-alert/)

## 上游与系统要求

- 核对的 Orca 上游版本是 `37fbe430bcf771beef5f3eca2c4a12670139fa4d`。`notifications.registerPush` 和 `notifications.testPush` 使用传输层确认的已配对手机身份。注册契约只允许 `ios` 和 `android`，官方移动端上传原生 APNs 或 FCM Token，网关也只配置了这两个提供方。Relay 在会话建立后转发加密帧。原版主机没有华为发送通道，设置将显示未安装兼容适配。 [RPC 实现](https://github.com/stablyai/orca/blob/37fbe430bcf771beef5f3eca2c4a12670139fa4d/src/main/runtime/rpc/methods/notifications/notifications.ts) · [Token 契约](https://github.com/stablyai/orca/blob/37fbe430bcf771beef5f3eca2c4a12670139fa4d/src/shared/notifications/mobile-push-contract.ts) · [官方移动端](https://github.com/stablyai/orca/blob/37fbe430bcf771beef5f3eca2c4a12670139fa4d/mobile/src/notifications/push-registration/push-token.ts) · [推送网关](https://github.com/stablyai/orca/blob/37fbe430bcf771beef5f3eca2c4a12670139fa4d/cloud/apps/push/src/delivery/push-dispatcher.ts) · [Relay](https://github.com/stablyai/orca/blob/37fbe430bcf771beef5f3eca2c4a12670139fa4d/cloud/apps/relay/src/connections/splice-forwarder.ts)
- 端侧使用 HarmonyOS SDK 自带的 `@kit.PushKit` 和 `@kit.NotificationKit`。仓库最低兼容 API 13，目标是 API 26，仓库签名配置为空。检查第三批基线已有的签名 Debug HAP，包名为 `dev.orcanext.mobile`，模块没有外部依赖，包内也没有 Push Kit 导入或 AGC 配置文件。旧包需要替换为包含本次代码的 HAP。签名关联的项目和 Push Kit 权益需由项目方另行核验。 [获取 Push Token](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/push-get-token/)
- 由 AGC 项目持有者或获授权的成员登记 `dev.orcanext.mobile`，为项目开通 Push Kit，并在同一项目的 API Console 创建可调用 Push Kit 的服务账号密钥。在开发阶段可使用关联了该应用并开通 Push Kit 的调试签名和已登记的真机。发布包需要开通后申请的发布 Profile 和发布签名。华为文档说明 HarmonyOS NEXT 无需在应用内配置公钥指纹或 OAuth Client ID。 [开通推送、调试与发布签名](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/push-config-setting/) · [服务账号与 JWT](https://developer.huawei.com/consumer/en/doc/harmonyos-guides/push-jwt-token/)
- 正式 Agent 提醒使用 `WORK` 工作事项提醒。用 `work` 模式前，请确认应用获得了这项通知消息自分类权益，并且用例符合 AGC 的批准范围。`test` 模式只发送手动测试消息，适合先验证项目、签名和服务账号。华为文档当前将 Phone、Tablet 和 PC/2in1 的数据处理位置设在中国内地。 [自分类权益](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/push-apply-right/) · [推送接入与数据处理位置](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/push-config-setting)

## 在自托管电脑上部署

在独立的官方 Orca 源码检出中安装兼容补丁和两个模块文件。补丁接入 Orca 已认证的手机 RPC、设备注册表和运行时通知事件，复用 Orca 的直连或 Relay 连接。适配在 Orca 进程内运行，使用 Node 自带模块，也无需额外的入站端口。请在可运行上游桌面开发版的机器上操作。

以下 PowerShell 示例从本仓库根目录执行。目标路径为新目录。

```powershell
$adapter = (Resolve-Path 'host/harmony-push').Path
$orcaSource = 'C:\src\orca-harmony-push'
git clone -c core.autocrlf=false https://github.com/stablyai/orca.git $orcaSource
git -C $orcaSource switch --detach 37fbe430bcf771beef5f3eca2c4a12670139fa4d
git -C $orcaSource apply --check "$adapter\upstream.patch"
git -C $orcaSource apply "$adapter\upstream.patch"
Copy-Item -LiteralPath "$adapter\harmony-push.mjs", "$adapter\harmony-push.d.mts" `
  -Destination "$orcaSource\src\main\runtime\push"
```

在 Git 工作区之外创建仅 Orca 运行账户可读写的目录。将同一 AGC 项目的真实 `projectId` 和服务账号密钥文件路径填入本地配置。`stateFile` 的父目录需已存在。状态文件由主机原子写入，保存每台已启用手机的推送地址和有效期，以及点按后还原会话所需的编号映射。每个运行实例使用各自的状态文件。以下为占位值，调试时使用 `test`。

```json
{
  "mode": "test",
  "projectId": "REPLACE_WITH_AGC_PROJECT_ID",
  "serviceAccountFile": "C:\\private\\orca-push\\service-account.json",
  "stateFile": "C:\\private\\orca-push\\state.json"
}
```

在主机启动进程的环境中指定配置文件路径。未设置该变量时适配关闭。主机需能通过 HTTPS 访问 `push-api.cloud.huawei.com:443`，系统时钟需准确，以便生成 V3 接口使用的 PS256 JWT。开发启动示例使用上游指定的 Node 24 和仓库固定的 pnpm。使用已有上游构建流程打包时，给所启动的 Orca 进程传入相同环境变量。 [V3 鉴权与请求格式](https://developer.huawei.com/consumer/en/doc/harmonyos-references/push-scenariozed-api-request-struct/)

```powershell
Set-Location -LiteralPath $orcaSource
corepack pnpm install --frozen-lockfile --child-concurrency=1
$env:ORCANEXT_HARMONY_PUSH_CONFIG = 'C:\private\orca-push\config.json'
corepack pnpm dev
```

在这个 Orca 实例中为手机创建直接配对，连接后进入「设置 → 离线通知」，对应电脑选择「启用」，并允许系统通知。受委派的手机和 Bot 分享连接没有这项登记权限。点击「发送测试通知」可验证华为是否受理。首次登记成功只代表电脑保存了推送地址。华为成功响应也只表示受理，送达请在系统通知中心确认。 [华为服务响应码](https://developer.huawei.com/consumer/en/doc/harmonyos-references/push-scenariozed-api-response/)

正式启用时，将有 `WORK` 权益的项目改为 `work` 并重启主机。在客户端前台，Agent 提醒继续由 Orca 的订阅和重新连接补取显示。在应用后台或退出时，让电脑产生一条 Agent 完成或需要操作的事件，核对系统通知、冷启动和热启动点击。手机无网可在一天的推送缓存内恢复网络后验收。需要处理配置和权限时，设置会分别显示电脑未配置、设备未授权、通道失败和华为拒绝。

## 隐私与关闭

主机把 Push Token 作为投递地址发给华为。通知内容仅含固定的通用提醒和随机编号，工作区、会话、机器名称和聊天内容留在现有的 Orca 加密连接内。点按时，只有当前仍登记的原配对设备可以向主机解析对应会话。主机不在日志中输出私钥、Token 或华为原始报文。

手机关闭时会请求主机删除登记。电脑离线时显示等待关闭，并在重连时补办。设备从 Orca 主机撤销配对后，适配立即拒绝之后的发送与路由查询。登记至多有效七天，在连接的手机再次打开应用时续期。已经交给华为的通知可能仍在通知中心，或在缓存期内送达。主机停机或持续断网期间产生的失败依赖现有会话补取恢复，适配会对临时发送故障尝试一次重发。

## 本地验证

```powershell
npm --prefix tests ci --ignore-scripts
Set-Location tests
node --import ./register.mjs --test --test-concurrency=1 integration.test.mjs relay.test.mjs
```

本地验证包括向固定上游版本应用补丁、加密 WebSocket 模拟主机，以及独立的本地 HTTP 华为模拟端点。测试验证了 PS256 签名、登记状态、未适配主机的兼容判断、消息脱敏、编号解析、Token 更新、重复事件、临时失败重发、拒绝、注销和登记过期。完整的上游桌面包构建、新 HAP 构建与签名、真实 AGC 权益、华为云受理及真机通知仍需分别验收。
