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

每个阶段单独提交，阶段结束时检查脚本的违规计数只能下降。

### 阶段 0：门禁基线（只加检查，不改行为）

- 扩展 `scripts/check_first_principle.py`：
  - 对 Swift Runner 和 `lib/platform/` 做禁用词检查，覆盖方法名、通道方法、存储属性、参数；
  - 检查禁用调用：`kl_scoped_*`、对 epoch/generation 的比较；
  - 端口配置只允许出现能力清单条目。
- `config/first-principle-platform-ports.toml` 改成两张表：`[capabilities]` 放清单内条目，`[exemptions]` 放现有违规，每条写明归属阶段。脚本对豁免表只报告、不拒绝；豁免表新增条目时拒绝。
- 产出：违规基线数字，后续每阶段对照。
- 实现：豁免基线单独放在 `config/first-principle-platform-exemptions.toml`，用 `--freeze-platform` 生成，用 `--platform-report` 统计。系统编辑命令（copySelection 等）不算违规。
- **基线（2026-11-25，a8ff0c1e 之后）**：40 个文件，产品概念命名 362 个，`kl_scoped_*` 调用 26 处，epoch/generation 比较 65 处。CoreBridge.swift 一个文件占 99 个命名、23 处调用、35 处比较。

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
3. 删除对应的 Swift 方法、Dart 通道文件和豁免条目。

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

- 检查脚本 0 违规，豁免表为空。
- 全部能力通过合约测试。
- FakePlatform 跑通 4.1–4.7 和阶段 5 的流程。
- 沿调用链书面回答“换 UI 是否重写业务”“加平台是否复制流程”，两个答案都应为“否”。
- 本地 Release 构建，交给用户验证。

## 风险

- **ABI 面大改**：每阶段同时增加新入口、删除旧入口，不保留双路径。
- **macOS 安全作用域的线程和生命周期约束**：beginAccess/endAccess 必须成对，执行器按 Rust 下发的释放指令执行。shutdown 时由 Rust 统一下发释放。
- **一步一往返的延迟**：允许一次 Step 携带多条互不依赖的 Effect。
