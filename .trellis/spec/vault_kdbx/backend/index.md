# KDBX 格式适配

适用范围：`crates/vault_kdbx/src`。

## Pre-Development Checklist

- 确认格式与会话数据映射归属，写入变化先核对互操作和故障恢复合同。
- 从 `lib.rs` 和 `session_codec.rs` 追踪格式接线。参照 [写入与恢复验收](../../../../docs/specification/A04-write-recovery-acceptance.md)。

## Quality Check

- 只用合成 fixture 验证；发布路径保留格式约束、字段与历史数据保真。
- 参照 [共享指南](../../guides/index.md) 组织改动与审查证据。
