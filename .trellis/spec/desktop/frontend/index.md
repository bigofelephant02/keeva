# desktop（Flutter 应用）

范围：`apps/desktop/lib`。使用 `fvm flutter`。

- 职责：页面、导航、焦点、未提交草稿等交互状态；收集用户意图交给 Rust，呈现 Rust 回执。
- 目录：`application/` 页面级流程接线；`bridge/` FRB 调用的类型化包装；`platform/` 平台能力的薄代理（`contracts.dart`、`capabilities.dart`、`composition.dart` 装配）；`src/rust` 为生成代码。
- 禁止：在 Dart 里决定业务步骤、授权、重试或失败收尾；`platform/` 中出现分支、重试、流程顺序或业务命名；新增 Dart 测试；直接使用原始 Material 交互控件（用 `keeplune_ui`）。
- 入口：`main.dart`、`entry_workspace.dart`。界面以 [UI 标准](../../keeplune_ui/frontend/ui-standard.md) 为准。
