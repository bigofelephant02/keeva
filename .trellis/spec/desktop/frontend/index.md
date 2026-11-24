# Flutter 桌面界面

适用范围：`apps/desktop/lib`。

## Pre-Development Checklist

- 从页面或导航入口追踪用户意图与 Rust 回执，界面持有焦点、未提交输入、加载和选择等交互状态。
- 查看 `entry_workspace.dart`、`application/` 和 `bridge/`。改 UI 前阅读 [项目 Skill](../../../../.agents/skills/flutter-cross-platform-uiux/SKILL.md)、[UI 标准](../../../../docs/design/KEEPLUNE_UI_GUIDE.md) 与 [统一 H5](../../../../docs/design/reference/keelune-review.html)。

## Quality Check

- 检查保存、取消和错误状态如何呈现，业务步骤、授权、重试和失败收尾由 Rust 决定。
- 参照 [共享指南](../../guides/index.md) 组织改动与审查证据。
