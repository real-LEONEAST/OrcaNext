# 发布与上架清单（OrcaNext）

> 适用于第 5 批「分发与门禁」。账号、资质与签名材料由项目方提供，不进入仓库。

## 1. 每次发版必须通过

1. `npm --prefix tests test` 全部通过。
2. `devecocli build`（签名包）成功。
3. 真机冒烟：首次启动隐私页、配对、打开会话、发送消息、系统通知点击。
4. 产物：`entry/build/default/outputs/default/entry-default-signed.hap`，记录版本号与 SHA-256。

## 2. CI 门禁

`.github/workflows/build.yml` 需要一台安装 DevEco Studio 与 HarmonyOS SDK 的 self-hosted runner（标签 `harmonyos`），并设置仓库变量 `DEVECO_SDK_HOME`。CI 只做构建与测试，不自动发布。

首次配置：

- 在 runner 安装 DevEco Studio 26.0.0 与 HarmonyOS SDK 26.0.0。
- 把 `ohpm`、`hvigorw` 加入 runner 的 PATH。
- 在 GitHub 仓库 Settings → Variables 添加 `DEVECO_SDK_HOME`。
- 推送后确认 Actions 绿灯；失败时先修构建，不跳过测试。

## 3. Release 内容

- 签名 HAP。
- `SHA256SUMS`。
- 更新说明：新增功能、已知问题、最低系统版本。
- 重签安装说明（见 `docs/signing.md`）：换证书后需卸载重装，或使用相同包名与签名覆盖安装以保留数据。

## 4. AppGallery 上架交付物

| 交付物 | 负责人 | 状态 |
| --- | --- | --- |
| 隐私政策 URL（与设置页文案一致） | 项目方 | 待提供 |
| 用户协议 URL | 项目方 | 待提供 |
| 权限用途说明（麦克风、生物识别） | 开发 | 已写入 `string.json` |
| 商店截图（需演示数据脱敏） | 开发 | 待演示模式完成后生成 |
| 应用图标与启动图 | 设计 | 已有 |
| 应用分类与年龄分级 | 项目方 | 待填写 |
| 签名证书与 Profile | 项目方 | 已有调试材料，发布证书待申请 |
| 实况窗权益与正式权限 | 项目方 | AGC 审核中 |
| 备案/资质材料 | 项目方 | 待提供 |

## 5. 发布前检查命令

```powershell
npm --prefix tests test
devecocli build
devecocli run --skip-build --device <设备序列号>
```

## 6. 回滚

- 保留上一版 HAP 与校验文件。
- 若新版本出现阻断问题，先撤回 Release，再按上一版签名包覆盖安装。
- 涉及协议变更时，同时检查桌面 Orca 的最低版本要求。
