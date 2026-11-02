# Keeplune UI（设计候选）

macOS风格的共享Flutter Token与组件。当前仅由`tools/design_gallery`开发演示引用，正式应用没有接入，不连接Rust或平台密码库能力。设计规则以`docs/design/KEEPLUNE_DESIGN_LANGUAGE.md`及用户决定为准，组件仍待用户评审。

- `KDesign`：浅深颜色角色、可读文字、对比偏好、平台输入Profile及主题。
- `KSpace/KRadius/KLayout/KMotion`：间距、形状、布局与动效候选。
- `KProfile.desktop/ios/android`：同一风格下的命中区域、字号、控件与行尺寸；不表示对应平台已经验收。
- `KButton/KIconAction/KField/KNotice/KListRow/KContentState/KConfirmDialog`：固定标签、原位错误、紧凑按钮、平整列表、必要确认。

Material仅作为Flutter实现原语，组件外观由本包显式样式决定。系统窗口、真实安全输入、文件面板、生物识别等能力不属于本包。
