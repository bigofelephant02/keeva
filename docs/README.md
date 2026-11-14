# Keelune 文档入口

项目的长期约定集中在三份文档。每项规则只在所属文档维护，其他入口引用它。

| 核心 | 解决什么问题 | 入口 |
| --- | --- | --- |
| 第一原则 | Flutter、Rust、平台各自负责什么；新增平台如何复用产品流程 | [架构边界](specification/architecture-boundaries.md) |
| UI 设计标准 | 信息层级、色彩、图标、组件、布局与交互状态如何保持一致 | [UI 标准](design/KEEPLUNE_UI_GUIDE.md) · [统一 HTML](design/reference/keelune-review.html) |
| 变更门禁 | 开工、实现、核对和交接需要什么依据；怎样防止规则退化 | [变更门禁](specification/change-gates.md) |

## Agent 从哪里开始

先读根目录 [AGENTS.md](../AGENTS.md) 和 [开发交接](specification/AGENT_HANDOFF.md)，再读上述三项中与本轮有关的章节。UI 任务使用 [项目 UI skill](../.agents/skills/flutter-cross-platform-uiux/SKILL.md)，由它定位设计标准和必要参考，不重复维护一套规范。

用户本轮要求与已确认的最新决定优先。遇到文档冲突，应修正对应的现行条目并记录来源；原型中的演示行为、旧代码和历史记录不自动成为新规则。不要求每次加载完整进度日志、所有 ADR 或所有 skill reference。

## 按需查阅

| 文档角色 | 内容与入口 |
| --- | --- |
| 产品范围 | [V1 规格](specification/Keelune_V1_SPEC.md) 决定功能范围；[交互简化](specification/interaction-simplification.md) 定义产品任务流程原则 |
| 实现状态 | [逐页与平台能力清单](specification/platform-interface-migration.md) 记录接线和缺口；[开放任务](specification/TASKS.md) 记录发布验收，均不能替代设计原则 |
| 实施证据 | [进度记录](specification/progress.md) 按切片记录实现、构建、实际运行和用户验收。历史“当前”只对应当时版本 |
| 历史材料 | [归档](archive/README.md)、[旧设计交接](design/FLUTTER_DESIGN_HANDOFF.md) 和旧 HTML 保留决策来由，不作为当前执行队列 |
| 旧设计材料 | [已废弃 Flutter 工作台](../tools/design_gallery/README.md) 与 [配色实验](../tools/design_web/README.md) 保留历史。后续所有设计评审、组件展示和页面状态只维护统一 H5 |
| 使用与运行 | [仓库 README](../README.md)、[用户手册](user-guide.zh-CN.md) |

`docs/specification` 中的合同和证据按涉及功能查阅。已有引用的历史材料保留路径并标注用途，不因目录名称推断其仍是现行要求。
