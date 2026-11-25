# 平台层原子化能力重构

## Goal

平台层（Swift Runner + Dart `lib/platform/`）只提供依赖操作系统的原子能力；业务编排、epoch/generation 判定、应用数据与策略全部归 Rust core，文案与展示状态归 UI。用户价值：换 UI 不重写业务；加 Windows/Linux 只实现能力清单，不复制产品流程（见 [架构边界](../../spec/guides/architecture-boundaries.md)）。

## Background（已确认事实，来自只读扫描）

平台实际用到的 OS 能力约 10 类：

| # | 原子能力 | OS API | 当前所在 |
|---|---|---|---|
| 1 | 选文件/目录 | NSOpenPanel/NSSavePanel | QR 读取、备份目录、打开/新建库 |
| 2 | 安全作用域授权 | bookmark、start/stopAccessingSecurityScopedResource | CoreBridge、QR 读取 |
| 3 | 按 fd 读写 | open/fstat/renameat | CoreBridge |
| 4 | 剪贴板 | NSPasteboard、changeCount | 剪贴板、QR 读取 |
| 5 | 安全输入框 | NSSecureTextField | NativeSecureInput |
| 6 | 图片二维码识别 | CIDetector | NativeQRCodeImageReader |
| 7 | 系统事件（锁屏/睡眠） | NSWorkspace 通知、DistributedNotificationCenter | AppDelegate |
| 8 | 窗口与菜单 | NSWindow/NSMenuItem/NSEvent | AppDelegate、MainFlutterWindow、SettingsWindowHost |
| 9 | 对端进程签名校验 + Unix socket | SecCode、audit_token、sockaddr_un | ChromeAutofill |
| 10 | 系统打开 URL | NSWorkspace.shared.open | ChromeAutofill |

平台侧越界问题：

- **P1 CoreBridge.swift（>2000 行，最严重）**：持有业务状态 vaultURL、selectionID、creationSelection、openCandidate、unlockFileScope、editingAuthorizationSelection、recoveryCleanupCapability、quickUnlockPresentation、entryActionStamp、closePending、workspacePresented；epoch 126 次、generation 52 次；约 25 个 `kl_scoped_*` 调用编排 selection begin/publish/activate/revoke/finish。具体锚点：
  - generation/epoch 判定：:1431 `isCurrent()`、:1607 `attachmentSessionIsCurrent`、:1660 附件导出 `isCurrent()`、:2099 `checkCurrent()`
  - 流程编排：:1532 `perform(_ step:)`；新建 :1398/:1418/:1451/:1462/:1596；编辑授权 :1275/:1357/:1373；附件 :1615/:1651；解锁四步、revokeUnlocked、清理恢复 scope
  - 产品决策：:1228 `requestClose(conflictExit:)`、:1215 `commandIsEnabled`（及 CommandAvailability.swift）、:1220 `requestQuickUnlockEvent`、:1206 `requestEntryCommand(recycle:)`；openPreparedWebsite、clearSensitiveClipboard、clipboardNoticeSeconds
  - 应用数据：legacyFileReferences、windowPaneWidths、navigationLocation、entryMetadata、vaultMetadataDirectory；:1715 `initializeVaultHost`
  - 文案：historyUndoTitle/historyRedoTitle（"撤销"/"重做"）
- **P2 AppDelegate.swift / MainFlutterWindow.swift**：recycleSelection、redoEditing、entryCommandWindow、vaultMenuTarget、terminationPending —— 菜单知道 vault/条目/回收站。
- **P3 SettingsWindowHost.swift**：backupLocation（22 次）、backupLocationTicket、preferenceReceipt、quickUnlockAvailable、savePreferences、quickUnlockAction —— 备份/偏好流程在平台。
- **P4 ChromeAutofill.swift**：socket 与签名校验合格；但持有 session token、generation 快照并处理 fill 请求（会话逻辑）。
- **P5 Dart `lib/platform/`**：按业务流程切通道（vault_unlock_access、vault_creation_access、editing_authorization_access、recovery_directory_access、safe_write_access、rust_workspace_metadata、rust_recent_vaults、quick_unlock_presentation、vault_navigation_store）；逻辑密度高：macos_services 45、macos_secure_input 41、protected_clipboard 25、contracts 18、safe_write_access 15、vault_unlock_access 14、session_lock_events 12、editing_authorization_access 11。
- **P6 文档**：architecture-boundaries.md 中"适配层持有…资源生命周期"未说明谁决定生命周期；"平台核对系统所有权后执行清理"让平台做判断；缺可执行检验标准与能力清单。ui-standard.md:47 与 AGENTS.md 方向正确。

可保留：reopenFileReference、release/retainFileReference（仅句柄管理）、requestQuit、requestAction（快捷键上报）、NativeSecureInput focus/blur/replace、QR 图片选取/粘贴（改通用名）。

## Requirements

- R1 文档：architecture-boundaries.md 补充平台能力清单、禁用词表（vault、unlock、attachment、creation、recovery、epoch、generation…）与禁止持有的状态；生命周期与有效性由 Rust 通过不透明 token 决定；剪贴板改为"按 token 清除"原子操作。
- R2 平台接口按能力命名（pickFile/pickDirectory、grant/releaseScope、openFd/atomicReplace/fileIdentity、clipboard write/clearIfToken/changeCount、secureField、decodeQR、systemEvents、menu/window 命令转发、peerVerify、openURL），不保存业务状态与 generation/epoch。
- R3 Rust core 接管 selection、新建、解锁、恢复、编辑授权、附件导出、备份设置、偏好、迁移、epoch/generation 判定、关闭拦截决策、菜单可用性来源。
- R4 UI（Flutter）接管撤销/重做等文案与展示状态。
- R5 ChromeAutofill 会话状态移入 core，平台只留 socket + 签名校验 + openURL。
- R6 未实现能力在接入点标记 TODO 并明确报错，不降级、不伪造成功。

## Acceptance Criteria

- [x] AC1（R1）文档含能力清单与禁用词/禁用状态表（已在 architecture-boundaries.md 落地）。
- [ ] AC2（R2）Swift Runner 与 Dart `lib/platform/` 中方法名、参数、存储字段不出现禁用词（按 [测试规则](../../spec/guides/testing-rules.md) §6，静态检查暂由代码审查把关）。
- [ ] AC3（R3）平台层不再调用 `kl_scoped_*` 编排接口、不比较 epoch/generation。
- [ ] AC4（R2/R6）每项原子能力有合约测试（Rust，`crates/vault_platform_contract`，见测试规则 §6）；新增平台仅需实现清单。
- [ ] AC5 沿调用链回答"换 UI 是否重写业务"与"加平台是否复制流程"，两者均为否。
- [ ] AC6 ABI 变更同步 C header、Swift harness、错误映射与生命周期合同；lock/shutdown 后在途结果仍服从 epoch 撤销（判定在 Rust）。

## Out of Scope

- 新增 Windows/Linux 实现。
- UI 视觉改动、V1 产品范围变化。

## Open Questions（阻塞规划）

- Q1 本父任务的交付切分方式（见对话）。
