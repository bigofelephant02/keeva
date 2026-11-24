# 普通另存候选版本与请求边界

> **历史记录。** 本文保留旧流程或旧版本的证据，不作为当前产品范围、开发任务或验收依据。现行范围见 [V1 规格](../../specification/Keelune_V1_SPEC.md#v1-明确不做)。

本文件保留 A-05aw 前置切片记录；普通另存现已由 A-05ax 完成 typed 迁移，当前合同与验收见 [typed-session-copy-contract.md](typed-session-copy-contract.md)。下文旧桥接说明属于当时状态。

## 当前行为

- Flutter `runSaveAs` 在打开系统文件面板前通过 `query_session_write_state` 读取 Rust revision，绑定原 selection/session/epoch/窗口操作代次。读取失败不打开面板。
- `expectedRevision` 只在本次另存开始时确定，检查及重试不重新读取。Swift 不再面板后调用 `kl_session_revision`；原 `kl_save_as_prepare` 仍由 Rust 验证该版本。
- Core `session_copy_identity` 只接受普通 Copy + Session，排除 ManualBackup/Recovery/DetachedRecovery。Native 在注册普通请求后再核验精确 owner/HostRegistry Arc/token/revision/候选生命周期，失败只撤销本次请求。
- 普通请求关闭时先从 Native 注册表精确移除，再尽力取消 Core plan；锁定已撤销候选也不会遗留 Native 请求。内部取消幂等，错误 owner/purpose 不触及其他请求。
- 锁定后 `kl_save_as_state` 仍可观察进度，但不能读取候选。不得以候选的 live-session 校验替代此历史合同。

## 验证与局限

- Flutter 定向 239 项、全量 908 项和 analyze 通过。新增两项分别验证检查沿用固定版本、状态读取失败不打开目标面板；既有取消/锁定/不确定结果/设置副本意图回归仍通过。
- Core 开启 local-write 的身份矩阵定向 1 项通过。首次未开特性的命令仅匹配 0 项，不作为证据。Native149、strict全特性Clippy、完整Foundation66（360.410s）通过；CoreBridge Swift语法检查通过。原始日志与时序见 evidence/save-as-request-boundary-2026-11-01/。
- 本切片没有改布局，没有宣称真实文件面板/完整另存故障 GUI 或 V1 验收通过。正式安装状态仍以 current-application-installation.json 为准。

## 后续完整迁移

仍需将 prepare/confirm/create/reconcile/finish 接入 typed Rust，Flutter 负责显式检查与文件切换，删除 Swift saveAs/checkSaveAs/completeSaveAs 业务编排。继续复用同一个 SaveAsPlan，不另建业务状态机。

归档重试必须复用现 finish proof/fingerprint：第一次 finish 可已关闭旧 session，后续失败重试不能再要求旧 session 活跃。RecoveryReadScope 承诺只读，不得用于归档。RestoreScope 虽不依赖旧 session，却同时借原文件 writer，会给只需私有恢复目录的收尾增加错误依赖；应提供窄的私有恢复目录 mutation capability，并同步 ABI/header/Swift harness/生命周期。完成后仍须有原host/source generation的窄发布门禁，拒绝新会话或新恢复工作竞争；不能因旧session已移除而省略撤销检查。锁内不做读取或hash，只执行短namespace发布。不得因此新增原文件覆盖路径。
