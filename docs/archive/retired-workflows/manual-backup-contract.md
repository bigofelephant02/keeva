# 手动备份与窗口编辑标记边界

> **历史记录。** 本文保留旧流程或旧版本的证据，不作为当前产品范围、开发任务或验收依据。现行范围见 [V1 规格](../../specification/Keelune_V1_SPEC.md#v1-明确不做)。

2026-11-01，A-05al，main ABI12，local ABI1和scope ABI2保持。

删除Swift CoreBridge.hasDirtyEdits（revision/saved_revision/phase推断）和手动备份在选择文件前后的两处dirty判断。Swift只传递备份用途、用户选址权限及操作结果。普通Save As编排仍待后续迁移，不能称整个文件切换流程已迁完。

Flutter在打开系统选址前读取typed原子状态，冻结revision/session/source/operation，dirty或needsRecovery提供用户说明；不以canSave为必要条件，干净库可在未授予原文件覆盖权限时创建备份。Swift不能在选址后重新采样备份revision，Rust是最终权威。

Rust prepare_manual_backup要求会话revision等于saved_revision，匹配ledger全部Clean；Encoding/Prepared/Saving/Conflict/RecoveryRequired/Uncertain/ReopenRequired及Dirty均拒绝。准备前后、候选借用、发布fence、完成和重复完成均复核。成功保留原会话，不归档草稿、不标记保存、不改原文件。普通Save As仍允许携带未保存修改。C kl_manual_backup_prepare失败清零输出，复用原copy生命周期/错误映射/close撤销；所有lock/shutdown旧generation门禁保留。

窗口documentEdited是展示位：Rust dirty或Flutter表单修改，严格source/session绑定，失配/clear撤销；不可授权任何写操作。Flutter异步发布前冻结上下文并复核，Native不读取本地存储phase计算窗口状态。

验证：Core两项新增策略测试含八种同revision阶段/发布与重复完成，以及普通dirty SaveAs仍可用；Native C无效输出矩阵扩展。四凭据Swift实际归档harness新增干净备份新host重开/原会话保留与真实修改后拒绝、无目标文件。Foundation首次local-write特性组合暴露cfg遗漏，修正后68阶段通过；不是跳过失败。Flutter命令展示位测试首次未pump就断言失败，补状态发布等待后8项通过；原编辑/命令232项通过。最终Flutter全量770/analyze通过；Release43严格签名/部署检查通过。隔离43实际系统保存面板及合成目录选址、备份成功后原会话保持解锁、锁定/正常退出进程消失通过；KeePassXC独立db-info重开通过、原合成cipher hash不变。窗口编辑标记仅widget/严格平台展示测试验证，未另作GUI断言；VoiceOver不冒称通过。证据evidence/manual-backup-2026-11-01/。

A-05仍开放；固定30/37完成、7未完成。其余打开/创建/草稿/另存/备份管理等Swift业务编排继续逐段接管并删除。
