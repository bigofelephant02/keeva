# Keelune 规范地图

先读根目录 [AGENTS.md](../../AGENTS.md)，再按改动范围读下列规范。每条规则只在一份文件里维护。

| 规范 | 内容 |
| --- | --- |
| [产品清单](product.md) | 功能范围、实现状态与产品验收 |
| [Dashboard 业务设计](dashboard.md) | 解锁后的浏览、编辑、回收站、历史、分层接口及验收场景 |
| [架构边界](architecture.md) | 第一原则、平台原子能力清单、禁用词、完成标准 |
| [交互简化](interaction.md) | 全产品任务流程原则、保存与恢复 |
| [UI 标准](ui.md) | 视觉、组件、布局与交互状态；数值只在 `design/tokens.json` 维护（初始值取自老版 `legacy/packages/keeplune_ui`）；已有页面用 `make shots` 截图评审，[H5](../design/reference/keelune-review.html) 只用于新界面草图 |
| [测试规则](testing.md) | 允许的测试类型、准入条件、门禁 |

包级约束：[desktop](pkg-app.md)。新 crate（`keelune_core`、`keelune_facade`、`keelune_platform`）的包文档随实际代码补充；旧包文档在 `legacy/docs/`，仅供迁移对照。

## 按改动范围审查

| 改动 | 审查重点 |
| --- | --- |
| 文档、工具配置 | 目标、内容、链接及受影响的入口。 |
| UI | 数值对照 `design/tokens.json`、已有页面对照 `make shots` 截图，确认共享控件、受影响状态与正式入口；Flutter 界面使用项目 skill `flutter-cross-platform-uiux`。 |
| 业务与桥接 | 沿正式调用链找到 Rust 决定点，确认替换 UI 或增加平台可复用流程；给出至少一个失败或撤销场景。 |
| 产品规则 | 先单独提交用户已批准的决定，再按 HEAD 中的决定实现。 |
