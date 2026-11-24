# Rust 原生与 Flutter 桥接

适用范围：`crates/vault_native/src`。

## Pre-Development Checklist

- 定位 API、FRB 或 C ABI 的正式入口，核对数据类型转换与生命周期。
- 沿实际调用链审查桥接，确保业务流程留在共享 Rust，平台接线只提供系统原子能力。
- 产品行为依据 [产品规范](../../product/index.md)，会话及撤销边界结合当前 Rust 调用链审查。

## Quality Check

- 业务授权、撤销及失败收尾可追到共享 Rust；平台接线只装配系统能力。
- 参照 [共享指南](../../guides/index.md) 组织改动与审查证据。
