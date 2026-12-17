# 签名、安装与实况窗权益

> 核对日期：2026-12-15。适用于本机 DevEco Studio `26.0.0.865`、HarmonyOS SDK `26.0.0.105`。

> **改包名提示（2026-12-15）**：应用包名已改为 `com.leoneast.orcanext`（AGC 登记见 [实况窗申请记录](liveview-agc-submission/README.md)）。改包名后旧 Profile 会让 `SignHap` 报 `00303074 Configuration Error`（bundleName 与 Profile 不一致）。已在 DevEco Studio 对新包名重新自动签名（Profile 于 15:09 更新），`devecocli build` 已通过。换机器或换设备时需再次自动签名；命令行 `devecocli signature generate` 需先 `devecocli auth login`。

## 1. 为什么命令行构建没有签名

`build-profile.json5` 里 `app.signingConfigs` 为空时，`hvigor` 只产出 `entry-default-unsigned.hap`，真机无法安装。DevEco 的「自动签名」是 IDE 功能：勾选后要把签名配置写进工程并让 product 引用它，才会参与构建。

本次排查时，本机已有自动签名材料：

- `C:\Users\xuyus\.ohos\config\default_OrcaNext_*.p12`（密钥库）
- `...cer`（调试证书）
- `...p7b`（Provisioning Profile，含 `dev.orcanext.mobile` 和已登记设备）
- `keyAlias: debugKey`

但工程里的 `signingConfigs` 仍是空数组，所以 CLI 构建一直不签名。

## 2. 正确配置方式

### 方式一：DevEco Studio 自动签名（推荐）

1. 登录华为开发者账号。
2. 打开 `File → Project Structure → Signing Configs`。
3. 勾选 `Automatically generate signature`，按提示同意，点击 `Apply / OK`。
4. IDE 会写入 `app.signingConfigs`，并在 product 上加 `"signingConfig": "default"`，同时把当前连接的设备登记进 Profile。
5. 直接点 `Run`：IDE 会构建签名包并安装。

> 注意：自动签名会改写 `build-profile.json5`。如果工程已用 Git 管理，提交前确认不要把密码字段带进仓库。

### 方式二：命令行生成

先登录（`devecocli auth login` 会提示改在 DevEco Code 内登录），再执行：

```powershell
devecocli signature generate
devecocli build
devecocli run --skip-build --device <设备序列号>
```

`signature generate` 会自动生成材料并把配置写进工程。

### 方式三：手工写入已有材料

如果本机已有 `.p12/.cer/.p7b`，可在 `build-profile.json5` 写入：

```json5
"signingConfigs": [
  {
    "name": "default",
    "type": "HarmonyOS",
    "material": {
      "certpath": "C:\\Users\\<用户>\\.ohos\\config\\default_<工程>_<哈希>.cer",
      "keyAlias": "debugKey",
      "keyPassword": "<DevEco 加密后的值>",
      "profile": "C:\\Users\\<用户>\\.ohos\\config\\default_<工程>_<哈希>.p7b",
      "signAlg": "SHA256withECDSA",
      "storeFile": "C:\\Users\\<用户>\\.ohos\\config\\default_<工程>_<哈希>.p12",
      "storePassword": "<DevEco 加密后的值>"
    }
  }
]
```

并给 product 加 `"signingConfig": "default"`。密码字段是 DevEco 用本机材料加密后的字符串，不能换机器复用，也不要手工伪造明文。

## 3. 安装与产物

```powershell
devecocli build
devecocli run --skip-build --device 192.168.3.16:45441
```

- 签名产物：`entry/build/default/outputs/default/entry-default-signed.hap`
- 无签名产物：同目录 `entry-default-unsigned.hap`
- `*.hap` 已被 `.gitignore` 忽略。

真机安装要求设备已登记在该 Profile 的 `device-ids` 中。换设备时，重新执行一次自动签名。

## 4. 安全约定

- **不要提交** `build-profile.json5` 中的 `keyPassword` / `storePassword`、`.p12`、`.p7b`、`.cer`。
- 本机已对 `build-profile.json5` 设置 `git update-index --skip-worktree`，本地签名配置不会进入提交。需要修改该文件并提交其他字段时，先执行 `git update-index --no-skip-worktree build-profile.json5`，提交后再重新设置。
- 调试证书有有效期（个人账号通常 14 天到 1 年），过期重新签名覆盖安装即可保留数据。

## 5. AGC 权益与实况窗

**AGC 是 AppGallery Connect**，华为开发者控制台，用来管理应用、签名 Profile、Push Kit、实况窗等开放能力。

实况窗（Live View）不是装上 SDK 就能用，需要先在 AGC 申请「实况窗服务」权益：

1. 登录 AppGallery Connect，选择「开发与服务」。
2. 选择项目和目标应用。
3. 进入「项目设置 → 开放能力管理」，点击「实况窗服务」的「申请」。
4. 按模板提交场景类型、场景描述和设计附件；官方说明约 **5 个工作日**出结果。
5. 通过后到「证书、APP ID 和 Profile」重新生成 Profile 并下载，发布时打入应用包。
6. 如果要通过云端推送更新实况窗，还需要先开通「推送服务」权益；调测阶段要把设备加入白名单。
7. 完成调测后，还需申请**正式权限**，经过设计规范与体验评审。

调测阶段要把实况窗真正显示出来，需要同时满足：实况窗服务权益（已批）、重新生成且包含 `com.huawei.service.liveView.entry` 能力的 Profile、已开通推送服务并关联调试证书指纹、把设备 Push Token 加入调测设备白名单、系统实况窗开关打开。公开分发的正式权限仍需方案评审与测试验收。

## 6. 实况窗降级方案

OrcaNext 的实况窗数据源与通知、角标共用同一份 Agent 活动数据，降级不影响主流程：

1. 启动时检测系统能力与权益；创建实况窗失败时捕获异常，不阻塞页面。
2. 无权益/不支持时，自动改用**本地系统通知 + 应用角标 + 应用内状态条**。
3. 有权益时展示「运行中 / 待审批」，任务结束后自动收起。
4. 无论走哪条路径，点击都能定位到对应主机和会话。

这样即使 AGC 权益未批，Agent 提醒仍然可用；权益通过后只替换展示层，不改业务数据。

已实现的位置：`entry/src/main/ets/app/AgentLiveView.ets`。调测签名没有权益时，首次创建会收到 `1003500005` 并锁定为「未获实况窗权益」，不会反复请求系统；设置页会显示该状态。当前 `SCENE_EVENT` 已与获批场景一致为 `PROGRESS`，并按系统校验要求提供 `ProgressLayout.nodeIcons` 与 `ProgressCapsule.icon`（rawfile 图标）。进度目前仍是临时估算值，正式权限申请前需改为真实步骤进度。
