# 显式放弃修改的类型化迁移（A-05bg）

> **历史记录。** 本文保留旧流程或旧版本的证据，不作为当前产品范围、开发任务或验收依据。现行范围见 [V1 规格](Keelune_V1_SPEC.md#v1-明确不做)。

此切片属于既有A-05，不新增V1顶层任务。基线是Keelune_V1_SPEC.md、AGENT_HANDOFF.md及architecture-boundaries.md。

## 用户操作

仍只在可能丢失内容时要求确认。确认前固定待放弃内容见证；取消只释放临时能力，不锁库、不丢弃修改。无法准备放弃见证时，普通恢复、保存、取消仍可用，仅放弃不可用。脱离原件的流程不提供放弃，因此不提前准备放弃票据；选择恢复副本时再准备认证所需见证。没有新增检查、归档或确认内部状态的用户步骤。

## Rust 状态源

主ABI21、FRB协议2，复用RecoveryMutationScopePort1。Swift提供真实私有目录借权与source定位；Rust prepare观察完整恢复信封并持有fingerprint，只返回opaque整数ticket。prepare允许沿原合同修复内部事务，因此不是A-05bf列表的纯只读查询。Swift产品prepareDiscard/discard和discardChoice已删除；旧C观察仍由尚待迁移的openRecovery使用，旧retire包装仅内部harness使用。

确认绑定HostCursor和generation。执行在同一Core生命周期锁下核对并撤销旧sources/sessions，随后仅用新cursor/generation发布精确fingerprint归档；新修改、后续锁定、关闭或撤权阻断迟到操作。原密码库不参与该归档I/O。prepare/cancel/execute及恢复副本取票据互斥；同票据不能并发执行两次。替换后的恢复记录不能被旧确认归档。

取消与scope关闭不触发业务删除。最多16个host注册，每host一个scope；替换和host清理撤销旧scope，保留在途owned callback直至返回。回调必须原线程恰好一次。C输出失败清零，copy认证注册失败会注销已创建scope。

恢复副本认证通过kl_recovery_copy_scope_register_discard在Rust内部读取同一opaque确认，不再把指纹交Swift或Dart。认证/执行仍沿原recover-copy合同，不能因此声称完整detached与目标故障矩阵通过。

## 结果与平台展示

执行结果同时给出revoked和稳定错误，因为归档失败时旧会话也可能已经撤销。Swift只接受C getter证明的原ticket执行撤销，再核对原平台generation/session清除展示，不再次lock、不影响后来解锁的会话。FRB回执丢失或元组损坏时，Flutter自动尝试一次同owner的撤展示证明，随后报结果不明，绝不自动重做放弃。

所有Flutter入口均在finally释放owner。设置重新载入仍在准备前后检查原revision，普通恢复/取消不消费放弃票据。平台文件定位与书签保留，密码库业务只在Rust。

## 验证状态

本次测试和构建的最终结果将在progress.md与evidence/typed-explicit-discard-2026-11-01/逐项记录。尚未做Release70真实确认/取消/故障及独立客户端组合验收；代码和单测不能关闭A-05/B-06/G-01。正式65不自动更新。
