# Rust 存储能力

适用范围：`crates/vault_storage/src`。

## Pre-Development Checklist

- 确认调用方需要的原子文件操作及错误回执，沿入口追到应用层事务。
- 改动保存或恢复时查 [安全保存合同](../../../../docs/specification/typed-safe-save-contract.md) 与 [备份和恢复生命周期](../../../../docs/specification/backup-restore-lifecycle.md)。

## Quality Check

- 核对原子发布、失败后状态及重试语义。现有业务决定继续归共享 Rust 应用流程。
- 参照 [共享指南](../../guides/index.md) 组织改动与审查证据。
