# desktop（Flutter 应用）

范围：`apps/desktop/lib`。使用 `fenv exec flutter`，UI 基于 `material_ui`。

- 职责：页面、导航、焦点、未提交草稿等交互状态；收集用户意图交给 Rust，呈现 Rust 回执。
- 目录：`theme/` 主题（`tokens.g.dart` 由 `make tokens` 从 H5 设计稿生成，不手改）；`src/rust` 为 FRB 生成代码（`make frb`）。页面迁入时再增加目录，并在此登记。
- 禁止：在 Dart 里决定业务步骤、授权、重试或失败收尾；页面中写死色值、字号、间距或圆角（一律取主题与 `KSpace`/`KRadius`/`KIcon` 等刻度）。
- 入口：`main.dart`。界面以 [UI 标准](ui.md) 为准。
