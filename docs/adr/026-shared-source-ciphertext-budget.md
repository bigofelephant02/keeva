# ADR 026：按实际生命周期归还的共享源密文字节预算

日期：2026-10-22。状态：Core 定向测试与完整 Foundation 回归通过。常驻明文模型及编码中间预算继续待验收。

## 问题与决策

单个 host 的 64 MiB source 缓存上限不能限制多个 host 的累计缓存；限制解锁工作数量也不能防止刷新在预算耗尽后先复制大文件再拒绝。授权撤销／source 删除还可能发生在工作已经持有 provider Arc 之后，此时从注册表删除并不等于实际缓存已经释放。

Application 增加同一库映像共享的 256 MiB CacheBudget，仅用于 ReadOnlySource 的缓存与已预留待发布密文。原每文件 32 MiB、每 host 64 MiB 限制保留。默认 ReadOnlySource 从同一个 OnceLock 取得 Arc；生产无自定义预算开关，Domain/Application 不引入第三方 codec 或原生类型。

source_read_publish 在首次验证 ticket／本地预算后，先原子预留共享空间，再在 host 锁外复制。最终仍核对 ticket、epoch、host 生命周期与本地预算；失败返回既有 ResourceLimit 或撤销错误，不发布新版本、不清理原缓存来伪造成功。

缓存保存 owned reservation，按 Vec capacity 计费，不以逻辑 len 代替实际请求容量。旧缓存与新缓存替换期间同时占额度：新候选不能预支旧缓存尚未释放的额度。预算满时允许保守拒绝刷新，保留原始缓存及版本；调用者可以取消 pending read 或在资源释放后重试。

缓存对象先释放真实 Vec，再释放 reservation。删除 source／lock_all／shutdown 只释放其持有的引用；仍被在途工作持有的 provider 缓存继续占用额度，最后一个实际 owner 退出才归还。失败、错误池的 reservation、溢出和过大 capacity 均不会绕过检查。预算本身只持原子字节计数，不持快照、凭据、字段或任务队列。

开发保存完成／恢复也经过同一缓存预算。即使磁盘事务返回成功，缓存更新因预算失败仍保留 attempted identity 为 Uncertain，撤销过时缓存与旧模型；不能标记 saved。独立观察的恢复若确认候选并成功重新缓存，可更新基线，但不会复活旧 token。

## 实际验证

四项新增回归覆盖：

- 额度恰好用尽、usize 溢出拒绝、正确归还、外来池／不足 reservation 拒绝。
- 多个 provider 共用预算，替换需同时支付旧新缓冲区，失败保留旧字节；过量 Vec capacity 也被拒绝。
- 两个真实 CoreHost 的 source 缓存共享小型注入池：刷新返回 ResourceLimit，取消 pending 后原快照／版本仍在；另一 host 撤销 source 后，晚退 provider owner 仍占额度，实际释放后同一 ticket 可重试成功；shutdown 后仍持 provider 也不提前归还。
- 磁盘成功但共享缓存耗尽时保留 Uncertain／attempt，撤销旧模型；只在实际候选观察恢复后重建缓存，新解锁成功，旧 token 不复活。

Application 定向测试共 38 项通过，日志 `target/f2-cache-budget-tests.log`；完整 Foundation 命令仍为 `KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml --offline' python3 scripts/verify_foundation.py`，最终日志 `target/f2-shared-cache-foundation.log`，证据 `docs/f2-shared-cache-evidence.json`。Native ABI v5／错误映射不变，生产图仍无 writer，产品没有新增测试或诊断入口。

## 范围与后续

256 MiB 是缓存／已预留源发布缓冲区的请求容量预算，不是 RSS 或全进程峰值保证，不包括 allocator 内部开销。StorageProvider.read_snapshot 返回给解码工作的独立副本仍以 ADR 025 的最多 16 个同映像工作／每 host 四个约束，尚未计入同一个字节池；外部调用者借入缓冲区、Native 读取缓冲区、MemoryStorage、SavePlan、明文模型、历史以及 codec 编码中间缓冲区另行预算。不同 library image／进程不共享池。

本次未改密码学算法、KDF 上限、字段内容或历史保存语义，也未开放真实库覆盖。后续继续明文模型／历史／编码中间资源预算和设备峰值／耗时测量，再补 OS 权限变化和产品 dirty／冲突／恢复交互。已通过的实际沙盒、独立客户端和进程恢复仍按各自证据范围记录，不把数量／字节准入当作全部 F2 验收。

后续：ADR 027 已将产品 Core source 解锁改为共享有预算的不可变快照，移除整份密文副本；旧解码视图继续占预算，同时及时释放对 provider 新缓存的不必要引用。通用 owned StorageProvider 副本及其他缓冲区仍按原合同单独预算。
