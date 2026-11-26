# Keelune 规范地图

先读根目录 [AGENTS.md](../../../AGENTS.md)，再按改动范围读下列规范。每条规则只在一份文件里维护。

| 规范 | 内容 |
| --- | --- |
| [V1 规格](../product/v1.md) | 功能范围与产品验收 |
| [架构边界](architecture-boundaries.md) | 第一原则、平台原子能力清单、禁用词、完成标准 |
| [交互简化](interaction-simplification.md) | 全产品任务流程原则、保存与恢复 |
| [UI 标准](../keeplune_ui/frontend/ui-standard.md) | 视觉、组件、布局与交互状态；设计稿为 [统一 H5](../../../docs/design/reference/keelune-review.html) |
| [测试规则](testing-rules.md) | 允许的测试类型、准入条件、门禁 |

包级约束：[desktop](../desktop/frontend/index.md)、[keeplune_ui](../keeplune_ui/frontend/index.md)、[chrome](../chrome/frontend/index.md)、[vault_domain](../vault_domain/backend/index.md)、[vault_application](../vault_application/backend/index.md)、[vault_host](../vault_host/backend/index.md)、[vault_kdbx](../vault_kdbx/backend/index.md)、[vault_native](../vault_native/backend/index.md)、[vault_storage](../vault_storage/backend/index.md)、[vault_platform_contract](../vault_platform_contract/backend/index.md)（仅测试）。

## 按改动范围审查

| 改动 | 审查重点 |
| --- | --- |
| 文档、工具配置 | 目标、内容、链接及受影响的入口。 |
| UI | 对照统一 H5，确认共享控件、受影响状态与正式入口；Flutter 界面使用项目 skill `flutter-cross-platform-uiux`。 |
| 业务与桥接 | 沿正式调用链找到 Rust 决定点，确认替换 UI 或增加平台可复用流程；给出至少一个失败或撤销场景。 |
| 产品规则 | 先单独提交用户已批准的决定，再按 HEAD 中的决定实现。 |

提交说明写清行为变化、实际执行的检查和剩余缺口，不另存回执。
