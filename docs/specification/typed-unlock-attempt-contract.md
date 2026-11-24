# 普通解锁 attempt 所有权合同（A-05bn）

现行开发规则见 [Trellis 会话生命周期](../../.trellis/spec/vault_application/backend/session-lifecycle.md)。下文保留当时的实现与验收记录。

## 要解决的用户行为

解锁完成但跨语言响应未抵达时，取消、锁定、切库或关闭必须回收本次未接纳的明文会话。不得重复验证主密码来猜测结果，不要求用户理解恢复记录、token或授权状态。只读与未选择保存目录同样适用。

## 边界

Native prepare先登记Rust opaque attempt，再取得可选写入grant；客户端预先已知ticket，所以prepare响应丢失仍可精确结束该choice。注册捕获host Arc/source epoch/generation，受全局64个及每host/source替换约束。Flutter typed unlock必须传attempt，产品不存在无attempt调用旁路。

Rust状态为Ready→Running→Receipt→Claimed，失败或取消终止，不重跑同attempt的KDF。KDF不持attempt mutex；取消在途工作后，迟到成功结果由精确token关闭。返回DTO前Rust持有receipt，Native activate使用相同attempt和exacttoken原子claim；claim与close竞争只可能一方保有结果。claim后的平台接纳失败走epoch-exact close，不触碰其他会话。

Native choice close先结束编辑scope再结束unlock attempt；已claim的正常session不由attempt关闭。host lock/destroy/panic/source变化撤销相应attempt。首次FRB成功响应丢失且Dart没有token时，finally仍以已知ticket结束Native choice；不捏造token、不全host lock。恢复记录解锁有独立合同，本切片不将其故障验收标为通过。

C主ABI25（FRB协议2不变），新增register/claim/close与epoch-exact session close。Swift只管理平台choice和能力生命周期，不解释密码库业务状态。

## 验证状态

- PASS：Native typed_unlock 11项，包括新增6项attempt回归：成功丢响应/只读无grant、非阻塞在途取消/不伤其他会话、重复和失败不重复codec工作、foreign tuple与claim/close竞争、替换/排队锁定/源变化、fallback取消与destroy。
- PASS：Flutter全量1162、定向100、analyze；新增11项普通attempt形状和未知响应清理回归。
- PASS：严格workspace/all-targets/all-features Clippy、Swift旧接口负编译隔离。
- PASS：Foundation66，243.299s。
- PASS：签名Release76实机首次无grant解锁、首次目录授权保存、锁定重解锁、冷启动解锁及再次保存，无重复目录面板；两次保存均经KeePass完整Canonical比较/重存再比较及XC读取原件与重存件。条目内容保持。
- PASS：源码冻结、source/helper签名及主text/Flutter产物等价；正常退出注销移Trash，仅清应用包，合成库/容器保留，正式65未变。
- NOT TESTED：桌面故障注入模拟FRB丢响应；本切片此故障由Rust真实会话测试及Flutter适配器测试证明，不能声称完整桌面故障验收。

证据：[typed-unlock-attempt-2026-11-01](evidence/typed-unlock-attempt-2026-11-01/)。

固定V1仍30/37完成、7未完成；本切片归原A-05生命周期，不改变顶层总项或9入口分母。
