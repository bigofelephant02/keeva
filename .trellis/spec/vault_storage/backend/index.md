# vault_storage

范围：`crates/vault_storage/src`。依赖全部为可选 feature。

- 职责：存储适配器——原子替换与事务（`transaction.rs`、`fd_directory.rs`）、授权目录写入（`authorized/`）、备份、恢复（`recovery/`）、快速解锁存储。默认 Native 构建没有本地写入器，IO 权限由调用方持有。
- 禁止：决定业务下一步；绕过原子发布直接覆盖目标文件；fixture（`fixture.rs`、`fd_fixture.rs`、`acceptance_probe.rs`）进入用户构建。
- 入口：`lib.rs`、`transaction.rs`。
