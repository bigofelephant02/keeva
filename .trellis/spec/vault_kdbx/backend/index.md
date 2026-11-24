# KDBX 格式适配

适用范围：`crates/vault_kdbx/src`。

## Pre-Development Checklist

- 确认格式与会话数据映射归属，产品兼容行为以 V1 产品规范为准，当前实现以源码为准。
- 从 `lib.rs` 和 `session_codec.rs` 追踪格式接线。产品兼容承诺见 [V1 产品规范](../../product/v1.md)。

## Quality Check

- 按用户授权开展验证；使用的验证材料不得包含真实凭据或用户密码库。
- 参照 [共享指南](../../guides/index.md) 组织改动与审查证据。
