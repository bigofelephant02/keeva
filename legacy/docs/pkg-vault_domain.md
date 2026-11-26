# vault_domain

范围：`crates/vault_domain/src`。依赖只有 serde、zeroize 与哈希库。

- 职责：与传输无关的错误类型、受限 UI 投影，以及纯领域规则（`group_edit.rs`、`input_policy.rs`、`structural_undo.rs`、`totp.rs`）。
- 禁止：依赖其他 vault_* crate、FRB、C ABI、KDBX 库或任何 OS/IO；投影中携带密码、字段明文或完整模型。
- 入口：`lib.rs`。新增类型要能被不同 UI 和平台原样复用。
