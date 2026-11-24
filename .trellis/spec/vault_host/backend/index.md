# Rust 主机装配

适用范围：`crates/vault_host/src`。

## Pre-Development Checklist

- 定位主机生命周期与能力接线，并追踪正式调用者。
- 从本 crate 公开入口追到 [应用层](../../vault_application/backend/index.md) 与 [原生桥接](../../vault_native/backend/index.md)。

## Quality Check

- 检查同一应用流程如何复用主机，平台资源释放与业务状态通过类型化回执连接。
- 参照 [共享指南](../../guides/index.md) 组织改动与审查证据。
