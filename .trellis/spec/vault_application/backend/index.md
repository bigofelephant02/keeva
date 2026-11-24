# Rust 业务流程

适用范围：`crates/vault_application/src`。

## Pre-Development Checklist

- 从共享应用入口定位业务状态、权限、重试和失败收尾的决定点。
- 会话与自动填充可从 `lib.rs` 和 `autofill.rs` 追踪；跨层改动对照 [第一原则](../../guides/architecture-boundaries.md)。
- 改动解锁、会话接纳、写入授权或保存接续时，查 [会话生命周期](session-lifecycle.md)。
- 改动普通保存或自动备份时，查 [安全保存合同](safe-save.md) 和 [备份事务](backup-transaction.md)。

## Quality Check

- 核对锁库、切库和目标变化后的在途结果，以及 UI 或平台替换是否需要重写业务。
- 参照 [共享指南](../../guides/index.md) 组织改动与审查证据。
