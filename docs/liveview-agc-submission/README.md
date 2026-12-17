# OrcaNext 实况窗服务申请记录

> 整理与提交日期：2026-12-15。用途：记录本次在 HarmonyOS 开发者中心（原 AppGallery Connect，AGC）实际提交的申请、回执、附件和后续待办。

> 2026-12-17 更新：实况窗、Push 与角标代码已从应用移除；本目录仅保留 AGC 申请历史记录。

## 1. 审批状态：已通过（调测权益），待申请正式权限

- **平台入口**：HarmonyOS 开发者中心 → 应用管理 → OrcaNext → 基础信息 → 开放能力管理 → 开放能力申请 → 实况窗服务 → 申请。
- **申请能力**：实况窗服务（Live View Kit）。
- **应用名称**：OrcaNext。
- **业务场景**：进度类型（PROGRESS）。
- **提交时间**：2026-12-15 10:54（Asia/Shanghai）。
- **平台状态**：审核通过（调测权益，2026-12-16 09:20:09 更新）。
- **受理单号**：`461323199070383015`。
- **获批通知**：2026-12-16 收到华为邮件，已开通实况窗功能入口；需先添加调测设备联调，再提交现网截图申请正式权限。
- **回执证据**：[AGC 申请回执截图](<./AGC_实况窗申请回执_461323199070383015.png>)。

> 已获得“服务权益 / 调测权益”，不等于公开分发的“正式权限”；正式权限仍需方案评审与测试验收。

## 2. 应用登记信息

本次核对时，账号 `LEONEAST`（主账号、个人开发者、已实名认证）下没有 OrcaNext。按工程原包名 `dev.orcanext.mobile` 新建 APP ID 时，平台提示：

> 应用包名已存在，建议更换包名。若确认包名归您所有，且未在华为开发者联盟提交过，请通过互动中心-业务使用咨询提单咨询。

确认该提示后未生成 APP ID。经确认改用新包名后，在开发者中心新建并成功登记：

| 字段 | 实际值 |
| --- | --- |
| 应用名称 | OrcaNext |
| 应用包名 | `com.leoneast.orcanext` |
| APP ID | `6917624500891684140` |
| 所属项目 | OrcaNext |
| 项目 ID | `101653523866168055` |
| 应用类型 | HarmonyOS 应用 |
| 应用分类 | 应用（AI Agent 移动伴侣，工具类） |
| 支持设备（登记） | 手机 / 平板 / PC/2in1 |
| 开发者账号 | LEONEAST（已实名认证） |
| 登记日期 | 2026-12-15 |

工程内已同步修改：

- `AppScope/app.json5`：`bundleName` 由 `dev.orcanext.mobile` 改为 `com.leoneast.orcanext`。
- `tests/agent-liveview.test.mjs`：测试上下文中的包名同步为新包名。

验证：`node --import ./tests/register.mjs --test --test-concurrency=1 tests/agent-liveview.test.mjs`，5 项全部通过（仅验证现有实况窗逻辑；未执行完整构建与真机测试）。

## 3. 本次提交内容

### 3.1 业务场景

仅选择「进度类型（PROGRESS）」，未选择计时（TIMER）或其他场景。

原因：OrcaNext 展示的是用户主动发起的 AI Agent 任务的真实步骤进度，不是倒计时、详情页计时或运动计时；等待审批 / 回答时进度保持，结束后立即收起。华为官方场景说明中，进度类型适用于用户手动开启的任务进度提醒及 AI 任务、工具类应用。原内部讨论的 TIMER 方案已废弃，不用于本次提交。

### 3.2 平台表单提交的场景描述（401 / 512 字）

```text
接入场景：OrcaNext 是 AI Agent 移动伴侣，用户将手机与自己的电脑配对后，可在应用内主动新建或继续编码、测试等 Agent 任务。本申请为进度类型实况窗，用于在任务执行期间展示步骤进度与等待处理状态，不用于计时或营销。展示时机：用户在前台主动发起或恢复带步骤计划的 AI 任务且至少 1 个任务运行时创建；任务结束、取消、失败、用户停止或达 8 小时上限时立即收起。展示节点：①启动（进度 0%，胶囊“执行中”）；②执行中（按 Agent 真实完成的步骤数/总步骤数更新进度）；③等待处理（审批或回答请求时进度保持不变，标题改为“Agent 等待你处理”，胶囊“待处理 N 件”）；④处理后恢复执行；⑤全部结束收起。仅端侧本地更新，同一时刻只保留 1 个实况窗；进度只来自真实任务回报，不展示代码、文件名或聊天内容。当前为申请阶段，UX 目标形态见附件，获批后完成实现、真机联调与验收。
```

### 3.3 上传的附件

| 表单位置 | 上传内容 | 说明 |
| --- | --- | --- |
| 举证材料（必填，应用内场景的功能截图） | [OrcaNext_实况窗举证材料.zip](<./OrcaNext_实况窗举证材料.zip>) | 压缩包内含详细业务场景说明 Word、应用内场景截图 JPG、UX 设计图 JPG；平台已显示文件名，文件检查通过并随申请提交。 |
| UX 设计图（页面标为选填，申请规则写明申请阶段必填 jpg） | [OrcaNext_实况窗UX设计图.jpg](<./OrcaNext_实况窗UX设计图.jpg>) | 平台已显示缩略图并随申请提交。 |

已勾选开发者声明确认：承诺仅在获批业务场景范围内使用开放能力，严格遵守实况窗设计规范，如有违规接受平台管控。

## 4. 材料文件清单

- [OrcaNext_实况窗业务场景说明.docx](<./OrcaNext_实况窗业务场景说明.docx>)：正式申请 Word，9 页。包含申请信息、业务场景、PROGRESS 接入方案、状态节点、UX 说明、特殊场景、获批后的验收计划、附件清单、声明及附录设计图。已转换为 PDF 页面渲染核对版式。
- [OrcaNext_实况窗UX设计图.jpg](<./OrcaNext_实况窗UX设计图.jpg>) / PNG：2000×2140，约 0.52 MB。运行中（35%）与等待处理（60%）的 ProgressLayout 卡片、ProgressCapsule 进度胶囊、锁屏卡片、状态节点和特殊场景约束。图面明确标注“设计示意 · 目标形态 · 非真机验收截图”。
- [OrcaNext_应用内场景截图.jpg](<./OrcaNext_应用内场景截图.jpg>) / PNG：2000×1600，约 0.21 MB。由现有手机端演示界面合成：工作区有运行中任务、用户主动新建 Agent 会话、待处理请求；图面注明演示数据。
- [OrcaNext_实况窗举证材料.zip](<./OrcaNext_实况窗举证材料.zip>)：实际上传到“举证材料”的压缩包，内含最终 Word、应用内场景截图 JPG、UX 设计图 JPG。
- [AGC_实况窗申请回执_461323199070383015.png](<./AGC_实况窗申请回执_461323199070383015.png>)：提交后“互动中心 → 服务申请”的页面截图，显示单号、处理中、申请内容与附件缩略图。

## 5. 重要说明与后续待办

1. **本申请是申请阶段材料，不是已验收的实况窗上线证明。** 业务场景描述、Word 与设计图均明确：当时为申请阶段 / 开发中版本。当前已在调测设备上完成 PROGRESS 实况窗首次真机验证，但正式权限尚未申请。
2. **代码与方案对齐情况**：`entry/src/main/ets/app/AgentLiveView.ets` 已使用 `PROGRESS` 事件 + `ProgressLayout` + `ProgressCapsule`，单实例 ID 保持 7311，空闲时 `keepTime=0` 收起。调测中发现系统强制要求 `ProgressLayout.nodeIcons`（2~5 个 rawfile 图标）与 `ProgressCapsule.icon`，已补充 `liveview_node_start.png`、`liveview_node_finish.png`、`liveview_capsule.png`。进度仍为按运行/待处理数量估算的临时值，尚未接入真实步骤计划/步骤进度。
3. **获批后的签测**：已完成新调试 Profile（`OrcaNext-liveview-debug`）、推送服务开通、中国数据位置、调试证书指纹关联、调测设备白名单；在 Mate 80 Pro Max 真机验证到通知中心卡片「Agent 正在运行 / 2 个运行中」、状态栏胶囊与进度节点图标。仍待验证：等待处理状态、锁屏、点击后会话内容同步、系统开关关闭 / 未获权益降级、8 小时上限。
4. **验收材料**：按华为要求提交每个状态节点的真机卡片、胶囊、锁屏截图与展示时机说明，替换本次申请阶段的设计示意；现有真机截图保存在本机 `.cache/liveview-evidence/`（含真实主机名和会话标题，提交前需脱敏）。正式权限还需配合方案评审与测试验收。
5. **旧文档与旧包名**：`docs/liveview-entitlement-application.md` 是早期 TIMER 底稿，已被本次提交取代；`docs/signing.md` 中出现的 `dev.orcanext.mobile` 是改包名前的历史记录（原 `docs/harmony-push.md` 已随 Push 代码移除）。旧 TIMER 示意图已从本目录移除，避免误用。
6. **未做事项**：真实步骤进度尚未接入；正式权限尚未申请；应用尚未提交 AppGallery；未做 git commit 或 push。

## 6. 获批后落地记录（2026-12-17）

| 项目 | 结果 |
| --- | --- |
| 开放能力审批 | 实况窗服务 · 审核通过（2026-12-16 09:20:09 更新） |
| 新 Profile | 新建 `OrcaNext-liveview-debug`（调试，`com.leoneast.orcanext`，含 MateBook Pro S 与 Mate 80 Pro Max，有效期至 2027-12-15）；能力包含 `com.huawei.service.liveView.entry`；已下载并接入本机 `build-profile.json5`（不入库） |
| 推送服务 | 已开通；项目数据处理位置设为「中国」；APP ID 已关联调试证书 SHA256 指纹 `41:29:C9:4A:4D:12:56:56:6D:0C:50:8F:1C:9A:6A:6F:10:1E:B8:8D:53:77:62:D2:61:83:BA:D2:4A:B5:8B:AF` |
| 调测设备 | 推送服务 → 配置 → 实况窗 → 调测设备管理中添加 Mate 80 Pro Max（按 Push Token 登记，别名 Mate 80 Pro Max）；添加时间 2026-12-17 09:47:58，状态「生效中」，有效期至 2027-03-17 |
| 代码修复 | `ProgressLayout` 增加 `nodeIcons`（rawfile：`liveview_node_start.png`、`liveview_node_finish.png`）；`ProgressCapsule` 增加 `icon`（rawfile：`liveview_capsule.png`）；修复系统 401 参数校验错误 |
| 真机验证 | Mate 80 Pro Max（0.1.1 调试包）通知中心显示「Agent 正在运行 / 2 个运行中」实况窗卡片，状态栏胶囊出现，进度条与节点图标正常；系统日志确认 `StartLiveView` 成功 |
| 单元测试 | `node --import ./tests/register.mjs --test --test-concurrency=1 tests/agent-liveview.test.mjs` 5 项通过（已更新 PROGRESS、nodeIcons、capsule.icon 断言） |
| 未完成 | 真实步骤进度仍为估算值；等待处理状态、锁屏、特殊场景与 8 小时上限未验证；正式权限未申请 |
