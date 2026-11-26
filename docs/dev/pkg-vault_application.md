# vault_application

范围：`crates/vault_application/src`。只依赖 `vault_domain`。

- 职责：会话所有权与全部业务流程——保存（`save/`）、新建（`creation.rs`）、备份（`backup/`）、快速解锁（`quick_unlock/`）、回收站恢复、附件、自动填充匹配（`autofill.rs`）、密码生成、TOTP。业务的授权判定、重试、撤销与失败收尾在这里决定。
- 禁止：依赖 Flutter、FRB、C ABI、KDBX 编解码或操作系统 API（见 `lib.rs` 模块注释）；把决定推给 UI 或平台。
- 入口：`lib.rs`（会话与 epoch/generation 撤销）、`events.rs`、`storage.rs`（存储端口）。
