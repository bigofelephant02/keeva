# 恢复副本认证 typed 合同（A-05ba）

> **历史记录。** 本文保留旧流程或旧版本的证据，不作为当前产品范围、开发任务或验收依据。现行范围见 [V1 规格](../../specification/Keelune_V1_SPEC.md#v1-明确不做)。

Flutter负责输入、确认和交互；Rust负责恢复认证、候选和所有业务门禁；Swift仅借目录与接纳opaque request。主ABI18，FRB协议2，RecoveryCopyScopePort1。

原记录身份和fingerprint来自既有Rust观察结果，Swift原样绑定，Dart不能提供hash。关联原件固定source epoch/generation；脱离原件仅允许空host。使用mutation scope，因为认证前必须先收敛中断事务。平台回调同线程同步且恰一次，KDF期间不持namespace锁。

Flutter在申请scope前生成attempt；丢失scope/prepare回执仍可精确关闭未确认候选。密码直接经FRB进入Zeroizing。prepare回执必须匹配host/source/registration/request/revision；平台adopt成功后Rust confirm转移ownership。任一await后的撤销阻断继续，失败精确cancel。已确认request不因scope关闭被误删；lock/shutdown清理服从既有epoch规则。

Swift旧prepareRecoveryCopy及Native产品prepare包装删除，旧C包装只在内部harness。saveRecoveryCopy/checkRecoveryCopy/openSavedRecoveryCopy/cancelRecoveryCopy仍待迁，不宣称整条恢复副本流程已typed。安全输入、书签和文件面板是保留的平台能力。

证据：evidence/typed-recovery-copy-auth-2026-11-01/。168 Native、66 Foundation、964 Flutter与严格Clippy/analyze通过；实际Release65两种来源共18观察、4独立完整比较通过。KDF并发迟到撤销由Rust确定性测试覆盖，并未冒充GUI故障验收。完整V1仍30/37、7项开放。
