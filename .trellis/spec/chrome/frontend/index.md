# Chrome 扩展

适用范围：`apps/chrome`。

## Pre-Development Checklist

- 从 `choose.js` 和 `worker.js` 分别追踪账号呈现与主文档观测。
- 打开 [V1 规格 §4.6](../../../../docs/specification/Keelune_V1_SPEC.md) 和 [Rust 自动填充入口](../../../../crates/vault_native/src/chrome_autofill.rs)。

## Quality Check

- 候选策略和一次性授权归 Rust；浏览器重新核对标签页、文档及表单，填入后交由用户提交。
- 参照 [共享指南](../../guides/index.md) 组织改动与审查证据。
