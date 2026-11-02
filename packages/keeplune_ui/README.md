# Keeplune UI（设计候选）

macOS风格的共享Flutter Token与组件。当前仅由`tools/design_gallery`开发演示引用，正式应用没有接入，不连接Rust或平台密码库能力。设计规则以`docs/design/KEEPLUNE_DESIGN_LANGUAGE.md`、`docs/design/KEEPLUNE_TOKENS.md`及用户决定为准，组件仍待用户评审。

- `KDesign`：浅深颜色角色、可读文字、对比偏好、平台输入Profile及主题。
- `KPalette`：MD tonalSpot生成的浅色/深色及增强对比语义色板，映射至macOS风格组件。
- `KTypography`：页面、详情、区块、正文、控件、辅助、等宽角色。
- `KMetrics`：命中区、内边距和图标槽位。
- `KSpace/KRadius/KStroke/KLayout/KMotion/KDepth`：间距、形状、边界、布局、动效与层次候选。
- `KProfile.desktop/ios/android`：同一风格下的命中区域、字号、控件与行尺寸；不表示对应平台已经验收。
- `KButton/KIconAction/KField/KNotice/KListRow/KContentState/KConfirmDialog`：固定标签、原位错误、紧凑按钮、平整列表、必要确认。

Material仅作为Flutter实现原语，组件外观由本包显式样式决定。系统窗口、真实安全输入、文件面板、生物识别等能力不属于本包。

字体：Apple宿主使用系统字体；非Apple宿主使用随包提供的HarmonyOS Sans SC 3500字版（Regular/Medium）。TTF和原许可位于`assets/fonts/harmonyos_sans_sc_3500`，来源版本与校验值见`SOURCE.json`。使用应用启动时调用`registerKeepluneFontLicenses()`，关于/许可页保留字体使用声明。超出子集的字符交由系统回退。
