# Keelune 文档入口

长期约定集中在三份文档。每项规则在所属文档维护，其他入口引用它。

| 核心 | 解决什么问题 | 入口 |
| --- | --- | --- |
| 第一原则 | Flutter、Rust、平台各自负责什么；新增平台如何复用产品流程 | [架构边界](../.trellis/spec/guides/architecture-boundaries.md) |
| UI 设计标准 | 信息层级、色彩、图标、组件、布局与交互状态如何保持一致 | [UI 标准](../.trellis/spec/keeplune_ui/frontend/ui-standard.md) · [统一 H5](design/reference/keelune-review.html) |
| 变更门禁 | 开工、实现和核对需要什么依据；怎样防止规则退化 | [变更门禁](../.trellis/spec/guides/change-gates.md) |

## Agent 从哪里开始

先读根目录 [AGENTS.md](../AGENTS.md)，明确用户当前要求，再读上述三项中与本轮有关的章节。UI 任务使用 [项目 UI skill](../.agents/skills/flutter-cross-platform-uiux/SKILL.md)，由它定位设计标准和必要参考。

用户当前要求与已确认的最新决定优先。遇到文档冲突，应修正对应的现行条目；原型中的演示行为、旧代码和历史证据不自动成为新规则。

按 2026-11-14 用户要求，任务表、进度日志、当前交接、迁移状态表和旧计划已删除，不再建立替代清单。实现变化从 Git 查看；本轮结果和验证限制在提交说明与交付说明中陈述。

## 按需查阅

| 文档角色 | 内容与入口 |
| --- | --- |
| 产品范围 | [V1 规格](specification/Keelune_V1_SPEC.md) 决定功能范围；[交互简化](../.trellis/spec/guides/interaction-simplification.md) 定义产品任务流程原则 |
| 模块使用 | [Flutter 应用](../apps/desktop/README.md)、[共享 UI](../packages/keeplune_ui/README.md)、[Apple 平台能力](../native/apple/README.md) 说明目录职责和接入方式 |
| 技术合同与证据 | `docs/specification` 中的专题合同和 `evidence` 目录按涉及功能查阅。报告只证明对应版本与场景，不代表当前全产品已通过 |
| 历史材料 | [归档](archive/README.md) 保留 ADR 和独立验证证据，旧 HTML 保留设计来由 |
| 旧设计材料 | [已废弃 Flutter 工作台](../tools/design_gallery/README.md) 与 [配色实验](../tools/design_web/README.md) 保留历史。后续设计评审只维护统一 H5 |
| 使用与运行 | [仓库 README](../README.md)、[用户手册](user-guide.zh-CN.md) |

专题合同中记载的历史版本、旧功能或阶段结论不能覆盖三份现行规则及产品范围。读取实现状态时核对相关源码，必要验证遵循用户授权。
