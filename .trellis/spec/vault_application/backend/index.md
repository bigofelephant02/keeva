# Rust 业务流程

适用范围：`crates/vault_application/src`。

## Pre-Development Checklist

- 先按 [产品规范](../../product/index.md) 确认功能范围与用户可见承诺。
- 从共享应用入口定位业务状态、权限、重试和失败收尾的决定点。
- 会话与自动填充可从 `lib.rs` 和 `autofill.rs` 追踪；跨层改动对照 [第一原则](../../guides/architecture-boundaries.md)。
- 改动具体 Rust 实现时以当前源码和本次调用链为依据，并遵循共享架构原则。

## Quality Check

- 核对锁库、切库和目标变化后的在途结果，以及 UI 或平台替换是否需要重写业务。
- 参照 [共享指南](../../guides/index.md) 组织改动与审查证据。
