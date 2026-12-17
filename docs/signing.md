# 签名与安装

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

## 5. 已移除的系统集成

实况窗、华为推送（Push Kit）、离线推送适配、复制 Push Token 与应用角标已于 2026-12-17 从应用代码中移除；当前只保留「系统通知」开关、本地系统通知及应用内状态。调试 Profile 中的实况窗能力声明不再被应用使用。
