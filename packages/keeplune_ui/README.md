# Keelune 共享 UI

正式 Flutter 应用通过本包使用共享 Token、语义组件和布局。视觉规则见 [UI 标准](../../.trellis/spec/keeplune_ui/frontend/ui-standard.md)，页面评审使用 [统一 H5](../../docs/design/reference/keelune-review.html)。旧 Flutter 设计工作台已废弃，本包继续服务正式产品。

组件集中处理外形、排版、命中区域及悬停、按下、焦点、禁用反馈。页面只组合控件，不另造样式和反馈体系。本包不拥有业务校验、密码库状态或应用数据持久化，也不提供平台授权。

- `KDesign`：浅深颜色角色、可读文字、对比偏好、平台输入Profile及主题。
- `KPalette`：基于 MD Fidelity 与产品配对角色的浅色/深色及增强对比语义色板，映射至macOS风格组件。
- `KTypography`：页面、详情、区块、正文、控件、辅助、等宽角色。
- `KMetrics`：命中区、内边距和图标槽位。
- `KSpace/KRadius/KStroke/KLayout/KMotion/KDepth`：间距、形状、边界、布局、动效与层次。
- `KProfile.desktop/ios/android`：同一风格下的命中区域、字号、控件与行尺寸；不表示对应平台已经验收。
- `KButton/KIconAction/KField/KNotice/KListRow/KContentState/KConfirmDialog`：固定标签、原位错误、紧凑按钮、平整列表、必要确认。

Material仅作为Flutter实现原语，组件外观由本包显式样式决定。系统窗口、真实安全输入、文件面板、生物识别等能力不属于本包。

字体：Apple宿主使用系统字体；非Apple宿主使用随包提供的HarmonyOS Sans SC 3500字版（Regular/Medium）。TTF和原许可位于`assets/fonts/harmonyos_sans_sc_3500`，来源版本与校验值见`SOURCE.json`。使用应用启动时调用`registerKeepluneFontLicenses()`，关于/许可页保留字体使用声明。超出子集的字符交由系统回退。

修改组件时核对受影响的调用处和相邻交互状态，按 [变更门禁](../../.trellis/spec/guides/change-gates.md) 陈述实际核对结果。
