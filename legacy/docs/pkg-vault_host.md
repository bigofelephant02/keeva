# vault_host

范围：`crates/vault_host/src/lib.rs`。依赖 `vault_application`、`vault_domain`。

- 职责：C ABI 与 FRB 两条桥共用的主机注册表，持有会话实例的生命周期。
- 禁止：写业务规则或平台调用；为某一条桥单独复制会话逻辑。
- 入口：`lib.rs`。
