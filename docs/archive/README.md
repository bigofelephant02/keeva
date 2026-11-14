# 早期决策与验证档案

这里保存 V1 基线确立前后的早期开发材料。文件中的版本、能力、验收状态和命令对应当时的源码。现行要求、任务和实际进度见 [V1 规格](../specification/Keelune_V1_SPEC.md)、[任务清单](../specification/TASKS.md) 和 [实际进度](../specification/progress.md)。

- [架构决策记录](adr/README.md)
- [早期独立架构评审](architecture/independent-review-2026-10-20.md)及[评审证据](architecture/review-evidence-2026-10-20.json)
- [早期开发计划](development-plan.md)和[进度快照](progress.md)
- [macOS 试用计划](macos-trial-plan.md)和 [KDBX 验收清单](kdbx-acceptance.md)

同目录的 `f2-*`、`macos-*` 和 `foundation-evidence.json` 是对应的历史验证报告。归档沿用原有文件间的相对布局，方便循着 ADR 和验收清单查找证据。

## V1 开发交接快照

- [架构边界与迁移记录快照](specification-history/architecture-boundaries.md)
- [旧任务表与验收证据](specification-history/TASKS.md)
- [旧开发交接与逐次实施记录](specification-history/AGENT_HANDOFF.md)
- [2026-11-02 的实现快照](specification-history/current-implementation.md)

部分退役流程合同原地保留并标记为历史，以保全既有引用。例如 [手动备份](../specification/manual-backup-contract.md)、[备份浏览](../specification/typed-backup-browser-contract.md)、[普通另存](../specification/save-as-request-boundary.md) 与 [恢复副本](../specification/typed-recovery-copy-execution-contract.md)。当前范围从 [文档入口](../README.md) 查阅。

旧 [Flutter 设计交接](../design/FLUTTER_DESIGN_HANDOFF.md)、[Flutter 工作台](../../tools/design_gallery/README.md)、[验收队列](../specification/next-acceptance-queue.md) 和 [系统阻断记录](../specification/blocked-acceptance.md) 原地标注历史用途。后续设计只维护 [统一 H5](../design/reference/keelune-review.html)。
