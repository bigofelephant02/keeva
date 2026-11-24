# 普通解锁写入资格合同

现行开发规则见 [Trellis 会话生命周期](../../.trellis/spec/vault_application/backend/session-lifecycle.md)。下文保留当时的实现与验收记录。

## 2026-11-01：A-05bm 普通解锁写入资格统一 typed 授权

- 普通解锁复用现有目录grant与typed authorize→平台观察器接纳→confirm→Rust claim；无grant先正常解锁，首次保存时才请求目录。已授权库冷开不增加文件面板或重复KDF。删除产品kl_local_bind constructor与通用state()读取，旧入口仅内部harness编译。
- Rust receipt从pending转confirmed仍可撤销，claim在同生命周期锁验证精确token/writer/authority/source后一次消费；scope撤销回收未接纳的新writer，保留复用/dirty状态。客户端预先持有attempt，处理prepare/authorize/confirm/activate迟到或丢响应的精确清理。ABI24/FRB2。
- Native授权10项、Core原子交接1项、严格Clippy、Foundation66（282.720s）、Swift旧接口负编译隔离通过。Flutter全量1151、最终定向89及analyze通过；首次定向发现transport错误映射遗漏并修复。签名Release75/source guard通过。
- 隔离合成库实机首次保存授权一次，两次改名保存、两次冷解锁及锁定重解锁通过；第二次保存无面板。两原件/两独立重存件完整Canonical比较与KeePassXC读取通过。helper/source签名与Flutter产物一致，正常退出注销移Trash；密码库/容器保留、正式65未变。证据evidence/typed-unlock-writer-2026-11-01/。
- 未覆盖首次unlock成功但FRB响应丢失：客户端尚无token时需要attempt拥有的解锁receipt来精确回收，不能盲重试KDF或全host lock。明确列入A-05bn，原生命周期缺口，不增加顶层总项或9入口分母。完整故障验收仍未完成，固定V1 **30/37完成、7未完成**。
