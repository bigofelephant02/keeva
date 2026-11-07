# ADR 020：借用目录句柄的合成存储事务

日期：2026-10-21。状态：接受 Rust 适配器与合成故障恢复验证；Swift authority/发布撤销接线及产品保存仍待验收。

## 决策与边界

从 ADR 007 的路径 fixture 抽出私有共享事务引擎，由 Directory 适配器提供 IO。路径与 FD 适配器使用相同的版本观察、备份、intent、发布、不确定结果及恢复协议，避免维护两套恢复状态机。Domain/Application 的 StorageProvider 不变，Native ABI 保持 v5。

新增 FdFixtureState / FdFixtureProvider，仅在 vault_storage 的 dev-fixtures feature 下编译。rustix 1.1.5 为可选依赖，安全调用 openat/statat/renameat/linkat/unlinkat/fsync；crate 继续 forbid(unsafe_code)。默认 Native 依赖图不含 vault_storage。

FdFixtureState 只保存目录 dev/inode 和有界版本观察表，不保留/复制 FD，也不持有路径或 Native capability。每次同步操作由调用者重新 bind 一个 BorrowedFd，provider 的 Rust 生命周期受该 FD 借用约束；同一 state 跨借用保留版本，另一 state 的版本不被接受。调用者仍负责使借用期间的平台授权有效；Rust 的借用类型本身不证明 OS scope 或 grant 未撤销。

初始化要求私有 0700 目录、既有合成 marker 的精确内容与目录同步支持。marker 是防止误用的开发护栏，不是安全授权凭证。所有名字来自受限平面 locator；打开 regular file 时使用 NOFOLLOW/CLOEXEC/NONBLOCK，避免符号链接与 FIFO 阻塞。读入同时校验 descriptor 前后与相对 named stat、长度和完整加密摘要，最多 32 MiB。所有文件 IO 相对借用目录，不使用路径回退或 /dev/fd。

目录改名后，FD 仍指向原目录，因此本适配器仍操作该目录而不跟随旧路径的新目录。这是 FD 本身的语义；不能替代 ADR 019 中 Native 对 named identity、scope、generation 的检查。

## 保存与恢复

共享协议保持 ADR 007 语义：锁、条件版本观察、临时完整快照、独立复制备份、105 字节 intent、最后复查、原子 rename 或 create-only link、文件/目录同步、确认与清理。发布后的错误继续报告 CommitUncertain。未知外部内容不被恢复覆盖；坏 intent/备份保留现场。

条件覆盖仍只保证 CooperatingWriters。最后复查与 rename 之间不配合协议的外部 writer 仍有竞争窗口。进程 SIGKILL 不是硬件断电，也不证明 F_FULLFSYNC 或文件提供商行为。

## 验证

- 原路径适配器 9 项回归保持通过；新增 FD 9 项测试覆盖重新绑定、不同 state/目录拒绝、未标记/非私有/非目录拒绝、目录改名后仍使用确切 FD、相同字节原子替换与原地修改冲突、路径穿越/symlink/FIFO 拒绝、8 个注入错误阶段、不确定结果、最后复查时的外部修改与恢复证据、实际 POSIX 写权限拒绝、备份恢复和坏 intent/备份保留。
- storage_fault_harness 同时执行 path/FD × create/replace × 8 阶段，共 32 个真实 SIGKILL 点。验证子进程持锁排他、重启后的完整旧/新加密库或未发布的不存在状态、保留旧备份，以及恢复快照经 Rust KDBX 解锁。只使用 make_fixture 生成的临时合成库；这不是条目修改后的独立客户端保真验收。
- 常规 Foundation 包含上述测试、默认 Rust 45、开发存储 18、vendor 3、fmt/Clippy/release、Swift 静态/动态 ABI v5 和既有只读/目录能力 harness。实际结果见 docs/f2-fd-transaction-evidence.json。

## 下一项

在独立开发桥中把 NativeWriteDirectoryLease 的同步 FD 借用接到此适配器，并让每个需要发布的短 namespace 操作经 publish 栅栏与 revoke 串行化。不能将整个 commit、批量写入、hash、fsync 或 Core 回调放到 Native grant mutex 内。Rust 还需最终 epoch/generation 与 CommitUncertain/恢复状态处理。

目前没有 Swift→Rust 写入桥、真实沙盒中的 Rust 保存、Core dirty/save/recovery、条目编辑或生产 writer。主应用仍只读、can_save=false，用户窗口与原 app build 未被操作或替换。
