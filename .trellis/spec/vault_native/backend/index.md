# Rust 原生与 Flutter 桥接

适用范围：`crates/vault_native/src`。

## Pre-Development Checklist

- 定位 API、FRB 或 C ABI 的正式入口，核对数据类型转换与生命周期。
- 参照 [FRB 共享主机](../../../../docs/specification/frb-shared-host.md) 和 [桥接变更](../../guides/cross-layer.md)。macOS 系统能力在 `apps/desktop/macos/Runner` 接线。
- 解锁和编辑授权接线遵守 [会话生命周期](../../vault_application/backend/session-lifecycle.md)。

## Quality Check

- 业务授权、撤销及失败收尾可追到共享 Rust；平台接线只装配系统能力。
- 参照 [共享指南](../../guides/index.md) 组织改动与审查证据。
