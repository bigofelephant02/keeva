# keeplune_ui（共享组件）

范围：`packages/keeplune_ui/lib`。

- 职责：按钮、输入、菜单、选择、列表、提示与浮层的语义组件（`src/controls/`、`product_controls.dart`、`components.dart`），以及设计令牌（`tokens.dart`、`palette.dart`、`typography.dart`、`metrics.dart`）。
- 禁止：业务逻辑或调用 Rust；页面里另写一套状态反馈。
- 改动时核对调用处的键盘焦点、命中区和状态语义。规则见 [UI 标准](ui-standard.md)。
- 入口：`keeplune_ui.dart`。
- 页面通过本包语义组件创建按钮、输入、菜单、选择、列表、提示和浮层；布局原语、路由 API、类型契约与原生系统控件不受此限。业务专用控件组合共享组件，不另写状态反馈。
