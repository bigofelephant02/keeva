# 退役产品流程

此处保留退役流程的技术记录。现行产品范围见 [V1 规格](../../specification/Keelune_V1_SPEC.md#v1-明确不做)。旧文档正文里以 `evidence/` 开头的记录以 [原证据目录](../../specification/evidence/) 为基准。

## 普通另存与输出核对

- [普通另存候选版本与请求边界](save-as-request-boundary.md)
- [普通另存与文件切换的类型化合同](typed-session-copy-contract.md)
- [同候选复制结果核对（A-05be）](owned-copy-reconciliation.md)
- [输出结果自动核对（B-06ay）](output-auto-reconciliation.md)
- [输出任务的自动核对与一次重试](output-task-retry.md)
- [授权、备份和另存的任务流程简化](product-operation-simplification.md)

## 恢复副本与旧恢复选择

- [恢复副本认证与发布并发门禁](recovery-copy-auth-concurrency.md)
- [恢复副本认证 typed 合同（A-05ba）](typed-recovery-copy-auth-contract.md)
- [恢复副本执行 typed 合同（A-05bb，产品验收待补）](typed-recovery-copy-execution-contract.md)
- [类型化恢复列表（A-05bf）](typed-recovery-catalog-contract.md)
- [显式放弃修改的类型化迁移（A-05bg）](typed-explicit-discard-contract.md)

## 手动备份、浏览与恢复

- [手动备份与窗口编辑标记边界](manual-backup-contract.md)
- [手动备份切片验收（F-03f）](manual-backup-acceptance.md)
- [手动备份的类型化执行与检查](typed-manual-backup-contract.md)
- [类型化备份浏览与所见恢复合同](typed-backup-browser-contract.md)
- [类型化整库备份恢复](typed-backup-restore-contract.md)
