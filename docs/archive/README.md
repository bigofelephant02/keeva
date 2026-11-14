# 历史决策与验证证据

本目录保留早期架构决策和独立技术验证材料。版本、能力、验收结论和命令只对应当时源码，不作为当前开发指令。

- [架构决策记录](adr/README.md)
- [早期独立架构评审](architecture/independent-review-2026-10-20.md)及[评审证据](architecture/review-evidence-2026-10-20.json)
- [KDBX 互操作验收材料](kdbx-acceptance.md)
- 同目录的 `f2-*`、`macos-*` 和 `foundation-evidence.json` 保存相应探针及验证结果。

任务表、进度日志、实施计划、交接和实现状态快照已按用户要求删除。旧版本内容需要追溯时查 Git 历史，不另建归档副本。

部分退役功能合同原地保留并标注历史，例如 [手动备份](../specification/manual-backup-contract.md)、[备份浏览](../specification/typed-backup-browser-contract.md)、[普通另存](../specification/save-as-request-boundary.md) 与 [恢复副本](../specification/typed-recovery-copy-execution-contract.md)。读取它们不意味着重新启用这些功能。

现行要求从 [文档入口](../README.md) 查阅，设计评审使用 [统一 H5](../design/reference/keelune-review.html)。
