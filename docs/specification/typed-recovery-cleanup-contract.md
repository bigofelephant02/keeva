# 已保存恢复记录的类型化清理

属于 A-05，依据规格 §7 的失败恢复与 §13.4 职责边界。已保存的候选可能仍留有冗余加密恢复记录，打开时自动归档后继续普通解锁，不能要求用户理解内部记录、重复确认或重新输入密码。本流程不删除加密归档、不修改密码库内容、不更改凭据。

## 业务与平台边界

Flutter 请求精确 selection 的 `prepareCleanupRecoveryScope`，Native 只恢复已持久化的同目录授权、提供 owned vault/recovery 两目录 scope。类型化 `cleanup_saved_recovery(host_handle, source_handle, registration)` 在同一 Rust HostRegistry 中执行，返回 host/source/registration/source_epoch，稳定错误枚举不带内部路径/字段。

Core 先为源申请独占 retirement ticket，拒绝活动会话、读取在途及重复 ticket。普通/恢复解锁均在开始及接受时检查此 gate；结束或取消只推进该源 epoch，撤销此前已开始但尚未接受的 KDF。epoch 耗尽时保留 gate 拒绝解锁，直到系统锁定/关闭撤销，不能溢出后释放给旧结果。存储读取、hash、完整密文比较都在 Core 锁外；只有封印的 namespace publication 在 Core 生命周期锁内执行。

Rust 在任何文件恢复或草稿归档前比较授权目录中的原文件与 Core 缓存的完整密文，缓存落后直接 Conflict，不归档。存在活动草稿时必须是 AlreadySaved 并匹配精确 fingerprint；事务恢复及归档后原文件全文仍不变。已无活动记录只在同源无会话、原文件完整核对后安全幂等完成。scope 外层失败、重复执行或迟到撤销如已可能发布则 CommitUncertain，不自动重试。所有 scope 返回并复核后才完成 ticket，回执携新源 epoch；缓存已经过完整比较，因此不需要让 Swift 再重建业务快照。

Flutter 校验回执并关闭确切 scope，只有当前操作与 selection 未变才继续普通 typed 解锁；失败保留输入并呈现原有可操作提示。旧 Swift `cleanupSavedRecovery` 业务路由删除；旧 `retireSavedRecovery` 仅为历史 C ABI 验证迁至 foundation/harness/legacy_saved_recovery_cleanup.swift，Runner 工程不编译该文件，不能作为产品回退。没有新增 C ABI，仍为14。

## 当前验证

Rust local-product124项串行、7组新增cleanup/并行KDF/撤销/缓存旧值测试，以及Application78（含epoch耗尽不释放gate）通过；strict workspace/all-features Clippy、Foundation66阶段通过。Flutter235定向、全量840和analyze通过，Release57最低系统版本、构建与严格签名通过。历史四凭据C合同仍经独立harness验证，但不替代新typed ticket测试。

隔离57通过实际修改名称并保存，自然留下AlreadySaved记录，无需故障注入或重放。正常退出后冷开、输入既有合成凭据，typed清理归档后继续普通解锁，显示Saved Before Cleanup，无额外内部记录提示；活动记录已无、加密归档与原记录exact、原文件密文完全不变。再正常退出冷开成功，文件/归档仍不变。2产物完整KeePass Canonical及独立重存、KeePassXC当前附件字节/全部历史和加密参数比较通过，基线是清理前文件，不冒称新的写入兼容性矩阵，normalizer未变。

证据在evidence/typed-cleanup-2026-11-01/；内部脚本scripts/verify_typed_recovery_cleanup_gui.py只操作固定marker/源hash工作区，fixture/helper未进入用户应用。只使用合成库/既有合成凭据，没有真实库或新凭据操作。所有异常并非全部实机注入；完整视觉/VoiceOver/P0/安全性能/发布关卡仍开，父A-05未关闭。固定顶层30/37完成、7项未完成。
