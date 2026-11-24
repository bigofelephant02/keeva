# 备份恢复的会话与发布合同

对应规格 §6.2、§6.3 以及 TASKS F-03 / A-04。本切片只验证合成库，不放行真实用户文件覆盖写入。

## 已修复的故障

基线 084072d 在 Core 已锁定后仍能通过旧 local context 恢复并替换目标。合成负向 harness 的拒绝断言失败，文件比较另证实实际发生替换；不是仅从代码推测。结构化记录见 `backup-restore-lifecycle-evidence.json`。

Core 现在先为 Clean、已保存且无冲突的 binding 预留独占 restore ticket，记录 token/generation/source epoch/authority/revision/attempt。复用 Encoding 表示短暂独占准备，不新增 ABI 枚举值。恢复期间普通编辑、保存及另一恢复均不能通过。认证和大文件 IO 不持 Core mutex；每次封闭目录命名空间动作按 Core→Native 顺序复核。锁定、shutdown、权限撤销/重新授权、source 刷新使旧 ticket 失效；失败释放自己的 reservation，迟到 worker 不得关闭后续新会话。

私有路径与新增 `kl_local_restore_backup_scope` 共用恢复实现。scoped ABI 的两个目录范围仅同步借用，不复制或保留 FD；默认 reader 归档不导出该写入入口，qualified 归档仍受原有写入资格限制。ABI 主版本10/local版本1和现有结构布局保持不变。

## 快照与失败语义

恢复先认证所选备份，再核对当前文件与 Core 已保存基线一致，创建当前密文的恢复前保护点，然后通过有版本检查的原子 provider 替换目标。份数 0 拒绝；份数 1 时所选输入在替换成功前暂时钉住。失败可以留下多一份已加密保护点，保留重试输入；只有成功替换后才应用常规轮换。索引临时文件用唯一 create_new 名称，未知旧 `.tmp` 不删除。

文件可能已经替换的错误保留 COMMIT_UNCERTAIN，包括 Rust 成功后 Native 外层授权检查失败、恢复后无法重新打开文件。产品关闭旧投影并要求重新打开核对，不再声称原文件没有改变。CoreBridge 在 worker 内构造/清除密码 Data，避免排队前被外层 defer 清空。

备份列表、密码输入、验证结果及确认弹窗按具体 route 跟踪，锁定/撤销时移除这些 route，不误关闭别的界面。迟到校验结果检查操作代次和源选择，不能在锁定后重新显示备份详情。实际隔离 Release 已验证保存、校验、恢复和重开认证；完整原生窗口矩阵及 VoiceOver 仍需单独验收。

## 验证与范围限制

`python3 scripts/verify_restore.py --transport private` 和 `--transport scoped` 各覆盖14个场景：正常、不同备份密码、错误密码、损坏备份、只读原目录、已锁定、外部替换、恢复中锁定/shutdown/撤销、Rust成功后Native撤销、份数1成功/失败、份数0拒绝。成功及已发布不确定结果由 KeePassXC 独立重开。竞争 harness 用实际 Core 撤销及屏障，仅用于同步测试；Native scope backend 为合成实现，不能等同真实 App Sandbox。

Core local-write 96项、backup-store 17项以及 preferences相关17项测试已通过。最终全量结果以对应版本原始报告为准，不以开始运行替代通过。

未完成：真实 Sandbox及provider冷恢复、外部备份位置设置/持久授权、已由当前Release GUI复现的已保存恢复草稿与主动回滚旧版本的交互故障、完整GUI矩阵和VoiceOver验证。后续必须专门验证草稿，不得为了恢复而无条件删除它。F-03、A-04及发布关卡保持未完成。

后续 F-03l 已补三目录恢复接口与精确草稿归档；旧路径/双目录恢复符号改为拒绝，当前合同见 [backup-restore-saved-drafts.md](backup-restore-saved-drafts.md)。本文件保留 F-03k 的验证范围与当时复现记录。

## 跨平台备份事务与回归

Windows 备份位置、活动租约和取消保留规则使用共享 Rust `SelectionState`，正式保存及高风险修改接入同一个 Application 备份事务。Unix 与 Windows 适配器只提供有界读取、暂存后原子发布、删除、同步和租约核验；不得重新实现每日复用、索引、轮换或失败后续处理。`backup_recovery.shared` 中的精确用例在两平台执行，原有 17 组基线不减少。Windows 正式保存回归必须直接调用正式 API，保留不可用目录阻断写入、原文件与恢复草稿不变、目录恢复后的重试成功及真实备份密文核对，不能用测试能力的成功替代正式接线。

备份协调器、选择状态和 Windows 能力实现只使用标准 Rust Future 与普通业务模型；FRB DTO 在接口层转换。源码门禁拒绝这些正式模块直接引用 FRB future 或 UI 传输类型，测试执行器的独立导入除外。该机械检查不替代完整调用链审查。
