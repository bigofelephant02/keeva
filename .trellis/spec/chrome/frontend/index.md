# chrome（浏览器扩展）

范围：`apps/chrome`（Manifest V3，权限 `activeTab`、`scripting`、`nativeMessaging`）。

- 职责：`worker.js` 观测主文档并通过 native messaging 与应用通信；`choose.html`/`choose.js` 呈现账号选择。
- 禁止：在扩展里实现账号匹配或填充规则（由 `crates/vault_native/src/chrome_autofill.rs` 与 `vault_application/src/autofill.rs` 决定）。
- 行为以 [V1 规格 §4.6](../../product/v1.md) 为准。
