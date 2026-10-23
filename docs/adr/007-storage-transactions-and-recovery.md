# ADR 007：StorageProvider 能力、事务与恢复

日期：2026-10-20，2026-10-21 补只读能力交叉引用。状态：接受 ports 与合成本地事务验证；真实保存授权/协调及产品覆盖保存仍待验收。

## 范围与分层

Application 的 StorageProvider 只交换加密字节、opaque version、能力和状态错误。新增独立 `vault_storage` 适配器，Domain/Application 不依赖文件系统、libc、KDBX 或平台原生类型。版本 token 仅在当前进程/当前 provider 观察中有效；重开必须重新读取，不把数字当成持久化文件版本。MemoryStorage 也使用进程内唯一 token，避免其他 locator/provider 的初始版本被错误接受。

本轮本地写入代码仅存在于 `vault_storage --features dev-fixtures`。`FixtureWorkspace` 创建私有 0700 临时目录和固定开发标记；provider 持有目录生命周期，文件以 0600 创建，只接受受限的平面 `.kdbx` locator，拒绝目录穿越和符号链接。子进程只能重开已标记的 fixture 目录。默认 crate 无本地 writer，Native 生产依赖图不包含 `vault_storage`，未向产品 ABI 增加文件覆盖入口。

这不是 Apple bookmark/Android URI 的实现。真实文件仍需原生授权能力句柄与独立协调适配，不能把授权对象统一转换为普通字符串路径。

后续 ADR 013 已验证独立 Apple 只读文件能力、实际 App Sandbox bookmark/冷启动和读取协调；尚未接入本 Rust provider，不据此将开发事务变成有真实路径覆盖权限的生产适配器。

## 能力与条件提交

| 能力 | 合成本地适配器 |
|---|---|
| 同目录发布 | rename 替换；create-only 使用 hard link，已有目标不覆盖 |
| 条件替换 | **CooperatingWriters**：同一 locator 的参与者使用同一持久锁文件，尝试锁失败报告 Conflict |
| 外部变更检测 | 提交前重读并比较 SHA-256、dev/inode、尺寸、mtime/ctime；原地修改与外部原子替换均可检测 |
| 同步 | 文件 sync_all + 必要目录 sync_all；不支持同步的 fixture 目录不能成功创建/open provider |
| 断电持久性 | 未验证；SIGKILL 与 sync_all 测试不能证明硬件断电恢复，未宣称 F_FULLFSYNC/设备保证 |

标准文件锁和同目录替换不提供“文件仍等于 expected_version 才替换”的原子外部客户端 CAS。最后复查与 rename 之间，不配合协议的外部写入者仍可能修改文件。适配器明确降级为参与者协调，未把 advisory lock 当作 KeePassXC 等所有外部客户端一定配合。标准库语义参照 [Rust 1.92 File 锁与同步文档](https://doc.rust-lang.org/1.92.0/std/fs/struct.File.html)。真实路径的安全覆盖策略/原生协调验收仍未通过，不因此开放产品写入。

## 事务协议

同一 locator 持锁期间，最多接收 32 MiB 加密快照：

1. 对照当前 provider 已观察的 token 与完整文件标记；未知/过期 token、create-only 目标已存在均返回 Conflict。
2. 同目录创建 `.new`，写完整并同步；copy 旧快照到 `.bak-new`、同步并发布为 `.bak`，不以可被原地修改影响的硬链接作为备份。
3. 持久化 105 字节 intent（旧/新加密快照 SHA-256、存在性和记录校验和），同步文件后同目录发布，再同步目录。记录不含主密码、解密模型或字段。
4. 再次复查目标标记，然后发布 `.new`。发布调用后的不确定 I/O 错误、同步失败或观测变化返回 CommitUncertain，不报告已保存。
5. 确认目标是新快照、清理事务临时文件和 intent，再同步目录。旧备份保留到后续事务更新。清理 create-only 的临时硬链接会改变 ctime，因此返回 token 前重新观察最终文件。

StorageError 不携带底层 I/O 错误文本或路径：Unavailable 表示发布前失败；RecoveryRequired 表示必须先协调现场；CommitUncertain 表示可能已发布，不能直接重试或清除 dirty 状态。当前尚无产品编辑/dirty UI，未声称 dirty UI 流程已经验收。它是 Application 的 storage port 错误，不是 Native ABI v2 的新增错误码。

## 显式恢复

读取有 intent 的 locator 返回 RecoveryRequired，普通读操作不自动改写文件。`recover` 在同一协调锁下执行：

- 无 intent：只清理未发布的孤立临时文件；不删除最后备份。
- 目标等于 intent 新快照：确认已发布并清理事务；等于旧快照（包括创建前目标不存在）：确认未发布并清理。
- 替换意图存在、目标丢失：只有备份摘要匹配旧快照才以 create-only 恢复，禁止覆盖竞态中新出现的目标。
- 目标是未知外部内容：Conflict，保留目标、候选、备份和 intent；损坏 intent/备份返回 RecoveryRequired，不猜测或静默覆盖。

版本 stamp 在读前后和路径身份上复查。异常外部变化、安全范围或恢复记录错误不被当作保存成功。未来产品仍需要恢复候选选择、外部内容确认与 dirty 状态 UI。

## 已执行验证与剩余关卡

- 新的 9 项本地存储测试：创建/替换、陈旧/其他 provider token、两 writer 与外部编辑、锁排他、8 阶段失败状态、备份恢复/损坏拒绝、路径/符号链接/尺寸、实际目录权限拒绝、provider 生命周期。
- `storage_fault_harness` 对 create/replace 各 8 个阶段使用真正 SIGKILL，验证退出 signal=9、参与进程排他、重开与恢复。恢复结果为完整旧/新 KDBX，或创建尚未发布时的原始缺失；存在的恢复库经真实 codec 解锁、分页、锁定验证，旧备份字节一致。
- 常规 Foundation 同时检查默认 Native 图没有实验 writer，并继续跑 Rust、Clippy、release、Swift 两种链接。

磁盘满使用分段写入后的 StorageFull 故障注入，未执行物理满盘；目录权限拒绝为实际 chmod 后的文件系统错误。未做断电、网络卷、权限撤销/expired bookmark、真机、安全与性能审计；未经完整独立客户端 4.1 保真和真实路径协调，不满足 F2 放行，也不满足 macOS MVP 完成。
