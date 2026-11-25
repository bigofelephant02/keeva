# keeplune_ui（共享组件）

范围：`packages/keeplune_ui/lib`。

- 职责：按钮、输入、菜单、选择、列表、提示与浮层的语义组件（`src/controls/`、`product_controls.dart`、`components.dart`），以及设计令牌（`tokens.dart`、`palette.dart`、`typography.dart`、`metrics.dart`）。
- 禁止：业务逻辑或调用 Rust；页面里另写一套状态反馈。
- 改动时核对调用处的键盘焦点、命中区和状态语义。规则见 [UI 标准](ui-standard.md)。
- 入口：`keeplune_ui.dart`。
