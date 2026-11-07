# ADR 027：解锁共享有预算的不可变源快照

日期：2026-10-22。状态：Core 定向测试及完整 Foundation 回归通过。F2 总关卡仍未放行。

## 问题与决策

ADR 026 为缓存及待发布密文收费，但原 unlock_source 经 StorageProvider.read_snapshot 克隆整份 Vec。这些解码输入副本没有沿用缓存 reservation；同一源的多个并发解码还会各自复制最多 32 MiB。仅限制解锁数量不足以解释这部分实际生命周期。

ReadOnlySource 改为保存 Arc<CachedSnapshot>，其中同时持有 owned EncryptedSnapshot 与字节 reservation。Core source 解锁只在短暂 source mutex 内克隆 Arc，然后在锁外把只读切片借给 codec。没有完整密文 Vec 复制，不持 source／host mutex 执行 KDF 或建模。

同一快照的并发解码共享一个 Vec 和一份 capacity 费用。刷新替换产生新不可变快照；老工作继续读取自己的旧快照，旧 reservation 也继续存在。获得独立视图后立即释放解码工作对 provider 的引用，避免旧工作无意义地保留 provider 后来换入的新缓存。因此旧新快照同时存在时共同占 256 MiB 同映像池，直到各自真实最后一个 owner 退出，而不是刷新／clear／source revoke 时提前归还。缓存结构仍保证先释放 Vec 再释放 reservation。

模型交付仍按原 ticket／source epoch／host generation 检查。旧快照可安全完成正在运行的 codec 调用，但不能在刷新、缓存失效、锁定或撤销之后交付成功结果。Arc 的共享不提供可变访问；其内部 snapshot 和 reservation 字段私有，没有 Debug／序列化或跨 ABI 交付。

通用 StorageProvider 的 owned read_snapshot 合同保持原有 Vec 复制语义，避免改变其他适配器的所有权合同。ReadOnlySource 本身是 crate-private，产品 Core 的 source 解锁只使用内部借用视图，不将该私有 provider 交给外部调用者。通用 owned StorageProvider 副本、MemoryStorage、外部借入字节及 Native 读取缓冲区仍不在此共享池证明范围；没有把移除 Core 的副本扩展宣称为任意 provider 的副本预算。

Domain/Application 无平台／第三方 codec 类型依赖；Native ABI v5、错误码、C header 与产品界面不变。产品真实覆盖和测试／调试入口继续关闭。

## 实际验证

两个新增回归分别证明：

1. 两个并发借用得到同一个 Arc／缓冲区；替换后新视图读取新字节，旧视图仍读取原字节；持有旧／新视图时，replace／clear 不会提前归还预算，最后一个 owner 退出后才可重新使用额度。外来 locator／空缓存拒绝。
2. 四个真实 Core unlock_source 工作暂停于 codec 中，收到的输入指针都等于原缓存指针。刷新与 source revoke 在解码退出前完成；provider 的新缓存及时释放而旧视图预算仍占用，旧工作最终均返回 StaleEpoch；实际工作退出后全部容量可复用。测试在断言前释放暂停，避免锁回归把测试永久挂住。

既有缓存失败恢复、迟到解码、source 刷新、权限撤销和保存状态测试同时通过。Application 共 40 项定向测试通过，日志 `target/f2-source-snapshot-views-tests.log`。完整 Foundation 命令不变，最终日志 `target/f2-source-snapshot-views-foundation.log`，汇总 `docs/f2-source-snapshot-views-evidence.json`。

这项变化不改变磁盘格式或密码学路径，不能作为新的独立格式／实际 OS 授权矩阵验收。后续继续常驻明文模型、历史、SavePlan／codec 编码中间资源预算与设备峰值测量；真正中途取消 KDF、OS 权限变化和产品保存／恢复交互仍待验收。
