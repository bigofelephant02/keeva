# vault_kdbx

范围：`crates/vault_kdbx/src`。依赖 `vault_domain`、`vault_application` 与 vendored `keepass`。

- 职责：KDBX 格式编解码，带头部、KDF 与载荷的上限保护（`*_budget.rs`）；写入安全检查（`write_safety.rs`、`write_keys.rs`）；会话数据映射（`session_codec.rs`）。
- 禁止：业务流程决定；读真实密码库；低成本 KDF 出现在 fixture 以外（`interop_fixture.rs`、`synthetic_edit.rs` 仅供测试）。
- 入口：`lib.rs`、`session_codec.rs`。产品兼容承诺见 [产品清单](../../docs/dev/product.md)。
