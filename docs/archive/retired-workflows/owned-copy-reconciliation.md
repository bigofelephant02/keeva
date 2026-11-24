# 同候选复制结果核对（A-05be）

> **历史记录。** 本文保留旧流程或旧版本的证据，不作为当前产品范围、开发任务或验收依据。现行范围见 [V1 规格](../../specification/Keelune_V1_SPEC.md#v1-明确不做)。

复制/备份真实成功而调用方没有收到结果时，Rust已处于Created。typed manual/session/recovery run(reconcile:true)现在先将同一plan标为需要重新核验，然后必须取得完整平台租期、对同一目录/文件名读取并核验完整目标；不能直接凭缓存Created返回成功。原request/purpose/revision/source epoch/generation以及最终发布门禁保持。ABI19不变。

SaveAsDestination只使用recover_create_only(name,candidate)。同一事务锁内、任何清理/恢复动作前，intent及intent_new必须scope相同、old=None、new hash匹配当前加密候选，现存new/target必须逐字及长度相同；拒绝异候选、旧replace/restore事务及异常侧文件，不动其数据。随后复用原Transaction.recover。核对可能清理本次未发布的stage/intent，并非纯只读；它不会发布新候选。目标缺失只返回ReadyToCreate，新的create仍需用户明确重试。

一般replace恢复仍使用原recover，未改变原库崩溃恢复合同。未知/不完整且不能证明归属的残留保留并拒绝处理，不能为减少操作而删掉其他数据。

证据：evidence/owned-copy-reconciliation-2026-11-01/。Storage18、Native copy-product177、Foundation66（230.782s，含严格Clippy及Swift合同）和24配置独立完整保真通过。真实Rust成功回执视作丢失后重验、目标篡改/锁定、source/detached和foreign sidefiles已覆盖；未把测试视作桌面GUI注入丢回执或完整G-01验收。
