# 类型化恢复列表（A-05bf）

> **历史记录。** 本文保留旧流程或旧版本的证据，不作为当前产品范围、开发任务或验收依据。现行范围见 [V1 规格](../../specification/Keelune_V1_SPEC.md#v1-明确不做)。

产品基线仍为Keelune_V1_SPEC.md与architecture-boundaries.md。此切片只迁恢复列表，不关闭打开恢复、放弃或完整恢复副本验收。

## 状态与边界

Flutter调用queryRecoveryCatalog，Rust独占分类、分页、加密恢复信封验证和pending来源识别。Swift仅列举受限文件定位、借出真实只读能力，并接纳Rust成功结果对应的选择。产品旧recoveryDrafts路由和Swift分类循环删除，不保留fallback。主ABI20，FRB协议2，RecoveryReadScopePort1不变。

C注册复制最多20个非零唯一source ID与受限basename；注册绑定host/registration/generation及来源拓扑，generation0有效。查询前清除旧成功缓存，最终lease/epoch检查通过才发布。C selection_ids只返回当前成功投影ID；Swift不信任Dart传回ID。结束调用必须匹配attempt/selection/原scope，迟到结束不能关闭新scope。host清理和锁定撤销在途结果，callback按原线程恰好一次释放。

## 真正只读

不调用旧observeRetirement：它会修复事务并创建锁。新存储检查不创建锁、不发布/修复事务、不执行KDF或解密模型。全量信封读取先付预算，读取前后检查目录身份、权限与pending stat。校验仅证明恢复信封/source一致，不证明主密码或KDBX内容可解密。

真实事务文件是目录全局.keeplune-transaction.new/.intent/.intent-new/.backup-new/.restore。Rust从有效pending信封识别来源；intent-only借已有候选或受限8192项active/backup扫描定位并校验scope/source。无法识别时返回稳定RecoveryRequired，不隐藏潜在修改。active缺失时可读backup，损坏记录显示unavailable；用户选择后走尚待迁移的fresh openRecovery重新检查，不能把旧open的修复副作用算作列表行为。

首页补充pending；满20候选时消费19个并为pending留位，next=19，即使平台原next为空也不漏最后候选。后续页抑制重复pending。offset推进按消费定位数，而非过滤后行数。当前页选择缓存不超过20，上一页重新读取。单页隐藏无用分页按钮。

## 验证与限制

证据目录evidence/typed-recovery-catalog-2026-11-01/记录Native192、严格Clippy、Foundation66（242.947秒）、Swift6、Flutter1038/analyze和最后分页调整后的45定向测试。首次失败与修复均保留，未将首次失败写成通过。

隔离签名Release69从全新容器实际验证空列表、有效与损坏记录并存、有效记录进入恢复验证、冷启动仅pending记录可见。每次列表查询前后全体文件hash/命名空间一致、无事务锁；没有凭据输入或原文件读取。fixture仅复制此前合成恢复记录，不接触真实库。主程序text及Flutter framework与冻结source构建等价，临时app已正常退出注销移Trash，合成文件和容器保留，正式65未更新。

不覆盖完整恢复认证、detached恢复副本与目标故障矩阵。交互简化继续遵守interaction-simplification.md：内部核对和安全收尾自动完成，不将工程验证步骤变成产品用户步骤。V1固定30/37、7未完成。
