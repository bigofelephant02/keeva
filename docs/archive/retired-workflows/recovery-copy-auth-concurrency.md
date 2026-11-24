# 恢复副本认证与发布并发门禁

> **历史记录。** 本文保留旧流程或旧版本的证据，不作为当前产品范围、开发任务或验收依据。现行范围见 [V1 规格](../../specification/Keelune_V1_SPEC.md#v1-明确不做)。

本切片只修正Core私有恢复副本准入，非完整typed迁移。原件关联与脱离原件的恢复副本共用现有SaveAsPlan；普通副本和手动备份门禁保持原合同。

- 恢复副本认证必须在host没有其他在途解锁时开始。自己的KDF permit持续覆盖认证、模型释放及候选预算/分配，最终校验前只释放自身permit，避免误拒自身。
- plan最终接受、候选访问、目标创建/核对与完成都拒绝其他在途认证；关联原件时同时拒绝同源恢复清理票据，继续校验epoch/generation、原件状态及竞争会话。脱离原件的plan仍要求host无源/会话，不能在host重用后发布。
- 门禁在Core短namespace闭包前重复检查；失败不执行目标命名空间操作。复用现有锁定/取消和预算，不增加密码/模型/文件路径出口或新的覆盖写入路径。

3个新增Core测试组覆盖真实unlock permit、真实退休票据、受控codec阻塞期间竞争与锁定，以及plan创建后的新源/新会话。定向5项与完整Foundation66/严格全特性Clippy通过，179.546秒；证据见evidence/recovery-copy-concurrency-2026-11-01/。Core受控codec/envelope测试不是完整KDBX互操作或实际GUI证明。

Swift恢复副本认证、目标协调及记录管理仍待迁移；不能据本修复将这组业务标记完成。旧C prepare在认证前的私有事务结算也必须在后续typed迁移中放入明确的mutation能力，不能借只读RecoveryReadScope悄悄写入。
