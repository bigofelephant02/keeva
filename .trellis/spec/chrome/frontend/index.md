# Chrome 扩展

适用范围：`apps/chrome`。

## Pre-Development Checklist

- 从 `choose.js` 和 `worker.js` 分别追踪账号呈现与主文档观测。
- 打开 [V1 规格 §4.6](../../product/v1.md) 和 [Rust 自动填充入口](../../../../crates/vault_native/src/chrome_autofill.rs)。

## Quality Check

- 账号匹配与填充行为以 [V1 产品规范 §4.6](../../product/v1.md) 为准；实现以当前扩展和 Rust 调用链为准。
- 参照 [共享指南](../../guides/index.md) 组织改动与审查证据。
