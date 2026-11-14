# 开发交接

从 [AGENTS.md](../../AGENTS.md) 接手。按任务读 [第一原则](architecture-boundaries.md)、[UI 标准](../design/KEEPLUNE_UI_GUIDE.md) 和 [变更门禁](change-gates.md)。产品范围查 [V1 规格](Keelune_V1_SPEC.md)，页面与平台实现查 [能力清单](platform-interface-migration.md)，发布验收查 [开放任务](TASKS.md)。

## 本轮文档与设计入口

2026-11-14 用户将长期约定收敛到第一原则、UI 标准、变更门禁，并废弃独立 Flutter 设计工作台。后续所有页面与组件评审维护同一份 [H5 设计稿](../design/reference/keelune-review.html#standards)。已补标准索引页并撤下旧工作台启动入口；现有产品页面设计保留。文档审查规则已整理，尚未新增 CI 强制检查，运行与用户视觉确认待后续任务。

## 当前接续

| 事项 | 已完成与剩余边界 | 定位 |
| --- | --- | --- |
| 继承标签 | 同一字段已能显示直接和继承标签。显示去重和来源优先级仍在 Flutter，待由 Rust 输出。 | [详情](../../apps/desktop/lib/entry_detail_layout.dart) |
| 密码生成器 | 两个入口共用 Flutter 面板，实际生成使用 Rust。选项校验在 Dart 与 Rust 重复，短语分隔符只接到独立入口。 | [生成器桥接](../../apps/desktop/lib/bridge/password_generation.dart) |
| 栏宽 | 共用 Flutter 布局，macOS 与 Linux 分别持久化栏宽，待迁入共享存储。 | [平台装配](../../apps/desktop/lib/platform/composition.dart) |
| 解锁与恢复 | 共用页面、Rust 认证尝试与回执校验。系统授权来源与文档来源仍分别编排授权准备、写入授权交接和回执领取，待沿正式入口统一。 | [窗口入口](../../apps/desktop/lib/main.dart) · [解锁桥接](../../apps/desktop/lib/bridge/vault_unlock.dart) |
| 当前 UI 验收 | 统一 HTML 的标签筛选、继承标签、生成器滑块和固定布局已接入。对应 macOS 本地 Release 记录见进度，用户验收仍开放。 | [统一 HTML](../design/reference/keelune-review.html) · [进度记录](progress.md) |
| 其他平台 | Android Release 曾在 API 37 模拟器启动，完整解锁待用户验证。新建目标授权、恢复写入和 SAF 回写能力见清单。 | [平台矩阵](platform-interface-migration.md) |

本轮先整理第一原则、UI 标准与变更门禁。上表保留待修复事项；后续修复顺序由当轮任务决定。每个切片记录正式入口、Rust 规则执行点、平台操作、退役路径和验证状态。构建及运行证据按对应版本记录。

历史实施与决策可按需查 [进度记录](progress.md)、[旧交接](../archive/specification-history/AGENT_HANDOFF.md) 和 [历史档案](../archive/README.md)。
