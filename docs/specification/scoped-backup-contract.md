# 授权目录备份存储与 ABI 合同

此切片为外部自动备份位置提供存储基础，不代表设置入口或外部目录恢复已完成。仍以 F-03 的完整范围验收。

## 目录与生命周期

BackupWorkspace 的私有目录由 Rust 自有目录 FD 固定，授权目录由 Native 在整个同步调用期间借用 FD 和 NamespaceFence。授权 FD 不复制、不保留、不解析成路径；Rust 验证目录类型/身份并在每次访问前检查作用域。索引重命名与清理只能执行同步封装的单个 namespace syscall，遵循既有 Native 发布锁；不能在发布回调内进行哈希、fsync、注册表重入或跨线程调度。

文件均通过 openat/statat/renameat/unlinkat 相对固定目录访问，读取 NOFOLLOW/NONBLOCK，并核对普通文件和有界大小。目录路径被替换不会把操作重定向到替代目录；被撤销的作用域不能读取、创建、发布或删除。每库独立索引、旧索引迁移和当前份数规则沿用 backup-isolation.md。

索引重命名尝试后失败、重命名后目录同步失败，或已发布后才发现撤销，结果为 COMMIT_UNCERTAIN，不降级为普通撤销。发布前可能留下加密 orphan；不得据此宣称没有写入，也不能盲目重试。先取得有效的新作用域检查索引。旧已索引备份仅在新索引持久后轮换，失败不提前删除它们。

## C ABI

只在 local-product 归档增加 kl_backup_scope_due/list/create/verify，复用 KlLocalScope 的完整 check/publish/io_denied 合同，不改变主 ABI10 或 local ABI1 的布局。C header 同步维护错误和生命周期说明；这些接口不写原密码库。

- due：输出 0/1，错误时清零。
- list：有界 JSON 数组，最多 64 KiB；scope 验证失败也清空输出长度。
- create：输入已有密文，最多 32 MiB；调用前必须提供至少 256 字节输出，容量不足在任何 IO 前拒绝，避免 mutating probe 重复创建。错误时长度清零。
- verify：显式密码认证后只返回库名称/条目数；最多 2 KiB，不返回字段或模型。Native 调用方仍须以窗口/操作 generation 拒绝锁定后的迟到显示。

作用域拒绝为 STALE_EPOCH、IO 为 STORAGE_UNAVAILABLE、损坏索引为 INVALID_DATABASE；已发生或不能排除索引发布时保持 COMMIT_UNCERTAIN。Native 外层协调器在 Rust 成功之后再失败，也必须保留不确定性，不能把先前成功改称取消。

## 验证

14 项存储回归包含私有路径兼容、借用目录被改名/替换、授权撤销、发布拒绝保留旧索引与轮换目标、发布后撤销的不确定结果、普通文件 FD/管道文件拒绝、跨库隔离、份数与旧索引迁移。3 项 ABI 测试覆盖输出容量预检无 IO、缺失回调、撤销时清空输出、名字隔离和 COMMIT_UNCERTAIN 不被撤销覆盖。storage/native 两组 all-targets Clippy -D warnings 通过。

`KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_scoped_backup.py` 构建新的默认只读归档和 local-product 归档，实际 nm 证明前者无这四个接口、后者存在；Swift 6 使用正式 withLocalDirectoryScope 调用创建/列表/校验、跨库/错误密码拒绝、Native 撤销，合成密文不变。fixture Scope backend 只在内部 harness，不能作为真实用户授权或 Sandbox 证据。

`python3 scripts/verify_restore.py` 再次验证既有私有目录五场景，成功结果由 KeePassXC 重开。全量 Foundation 原进程退出 0；它跨越工作树编辑，不是单一不可变提交的运行，最终新增发布后撤销场景由独立最终测试覆盖。证据 scoped-backup-evidence.json。

## 后续集成仍必须完成

外部目录的系统选择、持久写书签、取消/失效/撤销处理、冷启动恢复和真实 Sandbox 验证尚未实现。外部位置上的原库恢复必须有独立的借用目录入口，并验证 Core session/epoch、保存权限与 sealed publication fencing；不能把外部目录转成普通路径传给私有 restore 接口。完成这些后才接原生设置并执行实际用户流程验收。此切片没有放行真实用户库覆盖写入。
