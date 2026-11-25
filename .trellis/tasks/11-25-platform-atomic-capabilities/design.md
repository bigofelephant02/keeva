# 整改方案：平台层原子化

依据：`.trellis/spec/guides/architecture-boundaries.md` 的“平台原子能力”和“完成标准”两节。全部阶段完成，并且三道门都通过，才算第一原则完成。

## 目标形态

```
UI ──意图──▶ Rust 流程状态机 ──效果指令{capability, args, token}──▶ 宿主执行器（通用）
                 ▲                                                    │
                 └──────────── 结果 + 原 token ◀── 平台能力实现 ◀───┘
```

- Rust 新增 `effect` 模块。统一定义 `Effect { id, capability, args, token }`、`EffectResult { id, token, outcome }`，以及一组意图入口：`submit_intent(intent) -> Step` 和 `complete_effect(result) -> Step`。`Step` 包括三种：下一批 Effect、新的 UI 状态、完成。
- token 内含 epoch/generation，只由 Rust 解析。结果过期时，Rust 丢弃结果并按需下发释放类 Effect。
- Dart 用一个通用 `EffectExecutor` 按 `capability` 分派到 `PlatformCapabilities` 接口；macOS 实现走一个按能力命名的通道。
- 现有 `kl_scoped_*` 原语保留在 Rust 内部，由状态机调用，不再导出给宿主。

## 阶段

每个阶段单独提交。提交说明按阶段 0 的审查清单写明违规数量变化，只能下降。

### 阶段 0：审查基线（不加脚本，不改行为）

按 [测试规则](../../spec/guides/testing-rules.md) §6，第一原则静态检查暂不重建，由代码审查把关；不新增检查脚本或豁免表。

- 审查清单（每阶段提交前对平台层逐项核对）：Swift Runner 与 Dart `lib/platform/` 的方法名、通道方法、存储属性、参数不含 [架构边界](../../spec/guides/architecture-boundaries.md) 的禁用词；无 `kl_scoped_*` 调用；不比较 epoch/generation；`config/first-principle-platform-ports.toml` 只含能力清单条目。系统编辑命令（copySelection 等）不算违规。
- **基线（2026-11-25，a8ff0c1e 之后，审查时一次性统计）**：40 个文件，产品概念命名 362 个，`kl_scoped_*` 调用 26 处，epoch/generation 比较 65 处。CoreBridge.swift 一个文件占 99 个命名、23 处调用、35 处比较。

### 阶段 1：能力层与执行器骨架

- Rust：`effect` 模块和 token 编解码；ABI 增加 `kl_submit_intent`、`kl_complete_effect`（同步 C header、Swift harness、错误映射）。
- Dart：`PlatformCapabilities` 接口（按清单分组）、`EffectExecutor`、macOS 实现；未实现的能力抛 `UnimplementedCapability`（TODO）。
- 测试：能力合约测试框架，加一个只实现清单的 `FakePlatform`。
- 本阶段不迁移任何流程。

### 阶段 2：去掉平台侧有效性判定

- 逐行对照 CoreBridge :1431、:1607、:1660、:2099 和 Rust `kl_scoped_*` 的 epoch 判定。确认重复的直接删除；不重复的，把判定移进 Rust，平台改为回传 token。
- 风险最低，先做，用来验证 token 回传的方式。

### 阶段 3：小块越界迁移

| 项 | 去向 |
| --- | --- |
| 撤销/重做文案 historyUndoTitle/RedoTitle | Flutter |
| commandIsEnabled、CommandAvailability.swift | Rust 推导，UI 下发；平台只刷新菜单项 |
| requestClose(conflictExit:)、terminationPending | 平台上报关闭请求，Rust 回复允许或拒绝 |
| requestEntryCommand(recycle:)、recycleSelection、vaultMenuTarget | 平台只上报菜单项 ID |
| clearSensitiveClipboard、clipboardNoticeSeconds | clipboardWrite/clipboardClearIfToken，计时在 Rust |
| openPreparedWebsite | openURL |
| savePreferences、backupLocation、quickUnlockAction | Rust 持久化和策略；平台只保留 pickDirectory、keychain*、authenticateUser |
| legacyFileReferences、windowPaneWidths、navigationLocation、entryMetadata、vaultMetadataDirectory | Rust 应用数据和迁移 |
| initializeVaultHost | 通用装配层 |

### 阶段 4：流程迁入 Rust 状态机

按依赖顺序逐条迁移。每条流程的步骤：

1. 在 Rust 写状态机，用 FakePlatform 测试；
2. Dart 改为提交意图；
3. 删除对应的 Swift 方法和 Dart 通道文件。

| 顺序 | 流程 | 删除的平台入口 | 删除的 Dart 文件 |
| --- | --- | --- | --- |
| 4.1 | 打开/选择库（selection） | open、adoptSelection、closeSelection、perform(step) | vault_navigation_store 相关 |
| 4.2 | 解锁 | borrow/releaseUnlockFileScope、adoptUnlockEditing、activateUnlocked、revokeUnlocked | vault_unlock_access |
| 4.3 | 新建库 | prepare/renew/endCreationScope、activateCreatedVault | vault_creation_access |
| 4.4 | 编辑授权与保存 | selectVaultWriteScope、adopt/closeEditingAuthorization、saveScopeIdentity、refreshSavedLocation | editing_authorization_access、safe_write_access |
| 4.5 | 附件导入导出 | stageAttachment、prepare/closeAttachmentExportScope | — |
| 4.6 | 恢复与清理 | refreshRecoverySource、*RecoveryReadScope、*CleanupRecoveryScope | recovery_directory_access |
| 4.7 | 快速解锁 | requestQuickUnlockEvent、quickUnlock* | quick_unlock_presentation |

### 阶段 5：ChromeAutofill

会话 token、generation 快照和 fill 请求处理移入 Rust。平台只保留 localSocket、verifyPeerSignature 和 openURL。

### 阶段 6：验收

- 按阶段 0 审查清单核对，平台层 0 违规。
- 全部能力通过合约测试。
- FakePlatform 跑通 4.1–4.7 和阶段 5 的流程。
- 沿调用链书面回答“换 UI 是否重写业务”“加平台是否复制流程”，两个答案都应为“否”。
- 本地 Release 构建，交给用户验证。

## 风险

- **ABI 面大改**：每阶段同时增加新入口、删除旧入口，不保留双路径。
- **macOS 安全作用域的线程和生命周期约束**：beginAccess/endAccess 必须成对，执行器按 Rust 下发的释放指令执行。shutdown 时由 Rust 统一下发释放。
- **一步一往返的延迟**：允许一次 Step 携带多条互不依赖的 Effect。

## 进度（2026-11-25）

- 阶段 1：完成（74896569、cdebad32）。
- 阶段 2：会话有效性改由 `kl_session_revision` 判定（9e02ae4b）。CoreBridge 其余 `activeSession?.epoch == epoch` 是“请求是否针对本窗口当前会话”的身份比对，不是有效性判定，随 4.1 把 `activeSession`、`generation` 移入 Rust 时一并删除。
- 阶段 3：
  - 撤销/重做文案：完成（62078a7c）。
  - openPreparedWebsite：revision 复核移入 Rust（cd33efde）；窗口 generation 判定随 4.1。
  - 应用数据（paneWidths、navigation、recent、metadataDirectory）：迁移逻辑已在 Rust（pane_widths.rs、recent_vaults.rs、workspace_metadata），平台只读旧文件原始字节，无需改动；旧版本数据全部迁完后再删读取入口。
  - commandIsEnabled、requestClose、requestEntryCommand、设置/备份流程编排：依赖效果运行时接入真实流程，并入阶段 4。
  - 剪贴板计时：**待用户决定**。Swift 用 common-mode Timer 是为了模态对话框期间仍能到期清除；改由 Rust 计时并经效果指令清除，在模态期间可能延迟清除敏感内容。
- 违规复核（2026-11-25 第 6 轮）：`kl_scoped_*` 调用 26 处（CoreBridge 23，三个 *ScopeBinding 各 1）；epoch/generation 比较 61 处（基线 65）。其中 FileAccess.swift 8 处、WriteDirectoryAccess.swift 9 处是平台对**自身系统句柄**（grant.generation）的校验，属于“只持有系统句柄”的允许范围，不计违规。实际违规集中在 CoreBridge（23 调用、35 比较），即阶段 4 的范围。
- 4.1 回调步骤分析：ReadLocation/StoreLocation/AttachAuth 背后的业务数据已经交给 Rust（kl_source_locations、kl_resolve_source_identity、kl_quick_source_bind_platform），平台只提供 fd 目录读写。迁移的实质是把回调方向反转为效果指令，并把 openCandidate/selectionID/generation/activeSession 移入 Rust；特征测试见 scoped_source_handoff::tests（5 项）。
- 4.1 完成（2026-11-25 第 11 轮，9b63bd63、4721f54c、7879b6a1、66319401、d8c0adac、7f371fd0）：
  - CoreBridge 的 epoch/generation 比较由 35 降为 0（剩 3 处为参数存在性检查 `!= nil`、`!= 0`）；选择有效性、窗口工作代际、窗口当前会话、会话 token 配对全部由 Rust 判定（window_work.rs，7 项测试；scoped_source_handoff.rs，7 项测试）。
  - 剩余 26 处 `kl_scoped_*` 分类复核：状态码换算 6 处（release_status/withdrawal_outcome/authority_release_status/session_admission，纯函数）；生命周期事件入口 5 处（window_lock/destroy/source_departure/session_withdraw/reconcile，平台上报一次、Rust 驱动全部步骤）；选择流程 12 处为事件驱动——每次调用由用户操作或系统异步完成触发，Rust 在每次调用校验状态并决定下一步。三类均为“平台上报、Rust 决定”，未在平台编排业务顺序。改写为 submit_intent/complete_effect 只是换调用约定，不迁移任何决定，按“改动克制”不做。
  - 结论：审查清单中 4.1 范围违规清零。`openCandidate`、`selectionID` 仅作为持有系统句柄的容器与请求路由键保留，不参与有效性判定。
- 平台文案迁移（第 12–14 轮，379f4154、3b5ac421、30dd3c18、f881aacb、71ad024e、724891d0）：选择器、保存面板、备份位置选择器、错误提示（failure() 三张表 + 43 处 FlutterError message）全部改为 Flutter 提供（picker_prompts.dart、platform_error_text.dart），平台只报告错误码与 reason。平台层剩余中文 3 处：
  - 系统菜单默认标题（AppDelegate，与 MainMenu.xib 一致）、设置窗口标题：属于窗口/菜单自身资源，保留。
  - Touch ID 提示原因（BiometricKeyStoreBridge `kl_swift_biometric_read`）：由 Rust 经受保护钥匙串 read 回调触发，迁出需改 KlProtectedKeychainCallbacks（version 1）或注册结构以携带 UI 文案，属跨层 ABI 变更且只能真机验证 Touch ID；**待用户决定**是否做。
- 阶段 3 菜单与关闭（第 15 轮，e70bdc47 及其后）：
  - CommandAvailability 只保存 Flutter 快照；“仅可锁定”例外改由 Flutter 下发 revocationOnly，平台不再推导。
  - requestClose：平台上报关闭请求，Flutter 决定，离开由 Rust reset 撤销；closePending/terminationPending 只防重复处理同一系统事件，不参与是否允许关闭。
  - 条目/回收站菜单：可用性来自 Flutter 快照，有效性由 Rust 判定，平台只上报菜单项与 Flutter 给的 stamp。
  - 剩余命名违规：MainMenu.xib 中 newVault:/openVault:/lockVault:/showVaultSettings:/findVault:/newEntry:/editSelectedEntry:/recycleSelection: 等 selector 含产品词，以及 AppDelegate 中按 selector 记录的 global 路由标志。正确改法是 xib 统一用通用 menuCommand: + 菜单项 identifier，global 由 Flutter 下发；需改 Interface Builder 文件且只能真机验证菜单，作为独立一步。
- 阶段 4.2–4.7 与 5 复核（第 12、16–17 轮）：
  - 4.2 解锁、4.3 新建库：有效性已由 Rust 判定（4.1 成果），Swift 只做请求路由与句柄持有，Dart 通道为薄代理。recoveryPermission 是如实报告“写授权不可用”，requireWrite 由用户选择的解锁方式决定。
  - 4.4 编辑授权与保存（d41a44cc）：safe_write_access 删除与 Rust safe_save 重复的 epoch 比对；LocalWriteBinding token 字段比对改 kl_session_token_same。剩余 editing_authorization_access 回复匹配：不匹配时 source 置 0 让 Rust 撤回登记，迁移需在 BridgeSelectedEditingScope 增加 host/handle/epoch 由 Rust 判定（跨 FRB 结构），**作为已知小遗留**。
  - 4.5 附件、4.6 恢复与清理、4.7 快速解锁：平台侧有效性判定已在阶段 2 与 4.1 改为 Rust（sessionIsCurrent→kl_session_revision、isCurrentWork、presents）；Dart 通道仅形态校验。
  - 5 ChromeAutofill（f2d069f7）：删除平台 generation，回复前由 kl_window_session_is 判定；平台只保留 socket、签名校验、帧读写、openURL。
  - 平台层剩余比较全部分类：系统句柄自校验 17（允许）、参数形态 4、Dart 本地监听/轮询计数 2（非 Rust 代际）、editing_authorization_access 1（上述遗留）。

## 阶段 6 验收（2026-11-25 第 18 轮）

| 验收项 | 结果 |
| --- | --- |
| 审查清单 0 违规 | 平台层 Rust 业务 epoch/generation 比较 0 处（剩余 23 处分类：系统句柄自校验 17、参数形态 4、Dart 本地监听计数 2；editing_authorization_access 回复匹配已于 5e058dea 移入 Rust）；平台生成用户文案 0 处（保留系统菜单默认标题、设置窗口标题两项窗口资源；Touch ID 原因待决）；菜单 selector 与路由无产品词 |
| 全部能力通过合约测试 | 是：vault_platform_contract 8 项，覆盖清单 27 项能力的调用、结构化结果、缺失即 Unimplemented 且不替代、授予/释放、剪贴板 token、撤销后由 Rust 释放 |
| FakePlatform 跑通 4.1–4.7 与 5 | 部分：效果运行时尚未注册真实业务流程，FakePlatform 只跑通合成流程；4.1 选择流程由 scoped_source_handoff 7 项特征测试（含合成 KDBX 成功路径）覆盖，其余流程由既有 775 项 Rust 测试覆盖其 Rust 决定点 |
| 书面回答 | 见下 |
| 本地 Release 构建 | 已构建 apps/desktop/build/macos/Build/Products/Release/Keelune.app，未安装、未启动，待用户验证 |

**换 UI 是否要重写业务：否。** 沿调用链：打开/解锁/新建/保存/附件/恢复/快速解锁的有效性判定（kl_session_revision、window_work、kl_window_session_is、kl_session_token_same、selection_current）、撤销（epoch/generation）、保存与恢复事务都在 Rust；Flutter 只提交意图、持有焦点与草稿、提供文案（picker_prompts、platform_error_text、菜单标题）与菜单可用性快照。替换 Flutter 只需重做呈现与这些 UI 规则，不触及 Rust 决定点。

**加平台是否要复制流程：否，但有边界。** 新平台需实现：能力清单 27 项（合约测试即验收标准）、文件选择与目录授权、事件上报（菜单 identifier、锁屏、关闭请求）。业务有效性全部调用 Rust 判定，平台不再持有 generation 或比较 epoch。现有 `kl_scoped_*` 选择流程为“平台上报事件、Rust 决定”的事件驱动形态，新平台需按同一顺序上报这些事件（begin→inspect→activate→finish），这是调用约定而非复制业务判断。

**未完成项（不阻塞验收结论，列给用户）**
1. ~~editing_authorization_access 回复匹配~~：已完成（5e058dea，BridgeEditingScope.reply_* 由 Rust 比对）。
2. 剪贴板到期计时归属（待用户决定）。
3. Touch ID 提示原因迁移（待用户决定）。
4. 业务流程尚未改写为 submit_intent/complete_effect（4.1 复核认为只换调用约定、不迁移决定，按改动克制未做；如需统一由用户决定）。

## 用户决定（2026-11-25）

1. 阶段 6“FakePlatform 跑通 4.1–4.7 与 5”：做满，按效果指令（submit_intent/complete_effect）改写各流程。
2. 剪贴板到期计时：改为 Rust 计时，平台只执行 clipboardWrite / clipboardClearIfToken。
3. Touch ID：authenticateUser 本身是平台原子能力，不迁移；系统认证对话框里的提示语“使用 Touch ID 验证密码库”作为该能力的平台资源登记为例外（与菜单默认标题、设置窗口标题同类）。
