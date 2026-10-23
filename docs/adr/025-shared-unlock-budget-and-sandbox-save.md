# ADR 025：跨 host 解锁准入与真实沙盒保存验收

日期：2026-10-22。状态：共享解锁数量限制及真实沙盒合成保存两阶段验收通过，F2 总关卡未放行。

## 共享实际工作预算

ADR 024 的四个名额只约束单个 CoreHost。多个 host 可以各自排队，在 codec 的全映像串行 KDF 门前累积大量工作。Application 现为默认创建的所有 CoreHost 共享一个 UnlockBudget：同一 Application 库映像最多 16 个真实解锁工作，同时保留每 host 四个工作及 64 会话预留上限。

默认 CoreHost 构造从 OnceLock 取得同一 Arc；没有产品开关或可绕过共享池的公开构造函数。测试可以在模块内部注入独立小池，避免并行测试相互挤占限额。池仅持原子计数与限额，不持密码、快照、模型、任务队列或平台对象。

先在 host 状态锁下检查本地限制，再原子预留共享名额；超额在 provider 快照复制／codec 调用前返回既有 ResourceLimit。完整 UnlockPermit 共同持有本地和共享名额，直到同步工作实际返回；lock_all、shutdown、host 注册表移除只撤销交付，不能提前归还共享名额。Drop 先归还本地计数，再释放共享 token，不引入另一把全局 mutex 或反向锁顺序。

Native ABI v5、错误码及 C header 不变，CoreHost 是 opaque 对象。未新增产品编辑／写入或测试／调试入口，未操作用户的应用窗口或真实库。

新回归让两个不同 host 各自暂停两个真实 codec 工作，直接和 source 入口混用，确认任何 host 的第五个总工作均被拒绝；关闭其中一个 host 后，仍运行的工作继续占用共享池。旧 host 的迟到结果拒绝，另一个 host 的结果仍有效；所有工作实际返回后，以及错误凭据返回后，名额恢复可用。另验证两个默认 host 确实指向同一个池。

这是同一 Rust 库映像内的数量限制，不能把静态／动态链接的多个 image 或其他进程当作同一个共享池。codec 的 KDF 执行仍串行；本次不实现中途强制终止 KDF，不代表常驻模型、缓存、历史或编码中间缓冲区的全局字节预算通过。

## 真实 App Sandbox 验收

使用独立 `verify_mac_core_save.py` 的 prepare/select/restore/collect，构建 Swift 6 helper，ad-hoc 签名启用 App Sandbox、user-selected read-write 和 app-scope bookmarks。系统面板只选择脚本新建的私有合成目录；开发桥仅接收固定文件名和公开合成凭据。

两次独立进程均通过：

1. 启动时尚未使用 bookmark，真实创建文件被 OS 拒绝，证明不是普通路径写入权限。
2. 首次进程由 NSOpenPanel 显式选择；第二次退出再启动，仅凭已存 bookmark 恢复实际 scoped/coordinated 目录权限。
3. Rust Core 真实解锁、修改、准备、条件原子保存、完整旧密文备份及重开通过，目标密文确实改变。
4. 带未保存修改撤销 Native capability，Core 在撤销返回前失效，旧能力不能继续准备保存。
5. 显式恢复新的原生授权，在同一仍解锁模型上重新授权，保留 dirty 后完成保存，再创建新 Core 重开；锁定后的旧操作拒绝。

初次通过后又使用本次共享池改动后的构建完整执行两阶段，最终结果均 passed。证据为 `docs/f2-core-save-sandbox-evidence.json`，原始结果位于 `target/mac-core-save/evidence.json`。helper 内部操作不输出字段、XML 或完整投影；bookmark 留在独立测试 container，未进入仓库证据。

这是实际 OS sandbox 选择／冷启动恢复、真实 FD IO 与显式应用注册表撤销，不是 OS 外部移除权限的自动侦测，也不是 Developer ID／Credential Provider 签名验证。未进行物理断电／满盘／网络卷／非配合外部 writer 的原子 CAS 验证。两阶段只使用固定 password 合成样本；四凭据及丰富历史附件的联合／独立证据仍分别以 ADR 023 的范围记录，不混称一次实际沙盒全矩阵。

## 回归与下一项

常规 `KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml --offline' python3 scripts/verify_foundation.py` 通过：默认 Rust 63（Application 34 / KDBX 28 / Native 1）、开发存储 18、开发 KDBX 29、vendor 补丁 4、独立桥 2；fmt、Clippy、release、生产依赖／符号隔离、32 点 SIGKILL、Swift 静态／动态 ABI v5、原生能力与 36 点联合取消／恢复全部通过。日志 `target/f2-cross-host-admission-foundation.log`，汇总见 `docs/f2-shared-unlock-evidence.json`。

下一项为常驻模型、缓存、历史及编码中间字节预算和实际峰值／耗时测量，随后补 OS 权限变化、产品 dirty／冲突／恢复交互及生产保存资格。实际沙盒通关不自动开放真实用户数据库覆盖写入。
