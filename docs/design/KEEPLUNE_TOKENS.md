# Keeplune Token 合同

> 最新确认：采用 MD Fidelity（忠于源色）生成动态强调色，页面、侧栏、列表、详情保持中性灰白/灰黑。颜色用于动作、选中态、焦点和局部强调。H5 已默认采用；Flutter 工作台尚未同步，以下旧 tonalSpot 候选记录不再作为最终方向。

版本：0.6 候选 · 2026-11-02

本次以用户认可的按钮几何和文字层级为起点，扩展成完整的跨平台Token。当前作用于独立Flutter设计工作台，正式产品迁移需在设计确认后进行。下列精确数值是Keeplune的产品选择，不声称等同Apple系统控件或由HIG强制规定。

## 1. 依据与取舍

| 依据 | 采用的原则 | Keeplune / Flutter落地 |
| --- | --- | --- |
| [Apple Typography](https://developer.apple.com/design/human-interface-guidelines/typography) | 系统字体、语义文字角色、字号/字重/行距共同建立层级 | `KTypography`；阅读与控件文字分开；字体取实际宿主；保留系统缩放 |
| [Apple Color](https://developer.apple.com/design/human-interface-guidelines/color) | 颜色含义稳定，适配浅深外观和增强对比 | 四套语义色板；使用MD色调生成并映射为产品角色，强调文字与按钮填充分离 |
| [Apple Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons) | 同组按钮靠样式区别主次；有按下反馈；短标签和足够命中区 | 同一几何、可见焦点、稳定加载；主按钮不额外放大；危险操作不默认提交 |
| [Apple Layout](https://developer.apple.com/design/human-interface-guidelines/layout) | 对齐、分组、渐进呈现；随窗口和大字适应 | 语义间距，内容最大宽度，约束驱动分栏，文本可换行增高 |
| [Apple Motion](https://developer.apple.com/design/human-interface-guidelines/motion) | 动效短、准确、可减少，不延迟频繁操作 | 控件120ms、内容候选180ms；系统减少动效时过渡归零 |
| [Apple Materials](https://developer.apple.com/design/human-interface-guidelines/materials) | 内容与操作层区分，玻璃效果节制 | 内容平整实色；浮层用表面、边框、轻阴影；当前共享组件不模拟Liquid Glass |
| [Flutter Adaptive](https://docs.flutter.dev/ui/adaptive-responsive/general) | 根据父级约束和实际窗口空间安排布局 | `LayoutBuilder`决定分栏；Profile仅定义输入密度，不以设备名决定栏数 |
| [Flutter ThemeExtension](https://api.flutter.dev/flutter/material/ThemeExtension-class.html) | 自定义语义主题及颜色插值 | `KDesign`统一提供色板、排版、规格；`ThemeData`只作为控件适配层 |
| [Flutter TextScaler](https://api.flutter.dev/flutter/painting/TextScaler-class.html) | 通过字体缩放策略处理文本 | 使用`MediaQuery.textScalerOf`，不强制产品线性缩放；工作台百分比仅用于预览 |

HIG列出的默认字号为macOS 13pt、iOS 17pt。我们保留桌面控件13，但主要阅读内容使用14，兼顾中文及密码字段可读性。HIG按钮一般建议至少44×44pt；桌面34是经当前用户评审形成的指针密度选择，不能称为满足通用44pt建议。iOS至少44、Android至少48；未来触摸设备必须使用触摸Profile。

## 2. 三层结构

1. **基础尺度**：`KSpace`、`KRadius`、`KStroke`、`KMotion`、`KDepth`。控制有限的尺寸与时间。
2. **语义角色**：`KPalette`、`KTypography`、`KLayout`。按用途命名，不以颜色外观或页面命名。
3. **组件规格**：`KMetrics`和共享组件。组合前两层，页面不能自行定义另一套按钮尺寸、字重、边界和反馈色。

代码入口：`packages/keeplune_ui/lib/keeplune_ui.dart`。源码拆分为`palette.dart`、`typography.dart`、`metrics.dart`、`tokens.dart`与`components.dart`，避免一个大主题文件不断堆积。

## 3. 颜色与表面（0.6：macOS外观 + MD语义配色）

用户要求借鉴Material Design色彩语言。依据[MD Color roles](https://m3.material.io/styles/color/roles)及[Flutter ColorScheme.fromSeed](https://api.flutter.dev/flutter/material/ColorScheme/ColorScheme.fromSeed.html)，采用低饱和`tonalSpot`色调策略，三套候选种子色：石墨青`#426B69`、雾紫灰`#746582`、暖砂褐`#80694E`。种子色是生成起点，不代表每个最终角色都等于该HEX。实际色值直接在工作台读取。

控件几何、字体与窗口规则仍沿用已经确认的macOS风格；没有启用Material默认组件外观。每套候选按浅/深 + 普通/增强对比按需缓存。普通contrastLevel=0，增强=.5。

| Keeplune角色 | MD映射 / 处理 | 用途 |
| --- | --- | --- |
| background | surface | 整体页面 |
| surface | 浅色surfaceContainerLowest；深色surfaceContainerLow | 内容阅读层 |
| navigation | surfaceContainer | 导航区域 |
| input / elevated | 浅色surfaceContainerLowest；深色surfaceContainerHigh | 字段 / 临时浮层 |
| text / secondary | onSurface / onSurfaceVariant | 主次阅读 |
| placeholder | onSurfaceVariant | 可读输入提示，保留固定标签 |
| disabled | content至onSurface的38%混色 | 当前不可用，不代表忙碌 |
| border / separator | outline / outlineVariant | 交互边界 / 轻分隔 |
| accent / focus | primary | 强调文字 / 焦点边框 |
| actionFill / onAccent | 当前明暗色板primary / onPrimary | 随主题配对的主按钮 |
| selection / onSelection | primaryContainer / onPrimaryContainer | 选中项及其文字、图标 |
| inactiveSelection | secondaryContainer | 非活动选择候选 |
| secondaryContainer / onSecondaryContainer | 同名MD角色 | 中性辅助容器 |
| primaryContainer / onPrimaryContainer | 柔化primaryContainer / 对应前景 | 普通信息提示 |
| danger / dangerContainer / onDangerContainer | error / 柔化errorContainer / onErrorContainer | 错误提示 |
| warning / warningContainer / onWarningContainer | 以#8A641F生成的primary角色组 | 警告 |
| success / successContainer / onSuccessContainer | 以#326B52生成的primary角色组 | 必要成功反馈 |
| scrim / shadow | 黑色40%/14%（浅）、60%/40%（深） | 模态遮罩 / 浮层阴影 |

柔化提示容器：内容表面向对应MD容器色混合，浅色55%、深色70%；增强对比使用完整容器色及配对前景。选中项使用完整实色容器，不再靠主色的固定透明度模拟。提示底色和文字色配对使用，不能只替换背景而继续套主文字色。

不把tertiary额外铺到密码列表，不让整个界面变成多色卡片。成功色仍不作为品牌色。辅助文字、边界、焦点和选中状态有不同语义。提示强度由后果决定，正常保存成功不新增大横幅。

MD算法用于生成协调色阶，映射和提示容器柔化属于Keeplune的定制；不能据官方算法的对比说明宣称所有定制组合已通过视觉或对比验收。当前未接系统动态壁纸色或系统强调色，避免预览不稳定。

## 4. 字体

格式为字号 / 行高 / 字重；单位是Flutter逻辑像素。常规400、中等500、半粗600。大标题只用于独立任务，不把每个区块都做成大标题。

| 角色 | 桌面 | iOS | Android |
| --- | --- | --- | --- |
| pageTitle | 24 / 30 / 600 | 28 / 34 / 600 | 28 / 34 / 600 |
| title | 20 / 26 / 500 | 22 / 28 / 500 | 22 / 28 / 500 |
| section | 14 / 20 / 500 | 17 / 24 / 500 | 17 / 24 / 500 |
| body | 14 / 20 / 400 | 17 / 24 / 400 | 16 / 24 / 400 |
| control | 13 / 18 / 400 | 17 / 22 / 400 | 16 / 22 / 400 |
| caption | 12 / 16 / 400 | 14 / 20 / 400 | 14 / 20 / 400 |
| code | 正文尺寸，字体按宿主映射 | 正文尺寸、Menlo | 正文尺寸、鸿蒙字体 |

macOS/iOS继续使用Apple系统字体及系统中文回退。**所有非Apple宿主（Android、Windows、Linux等）统一使用用户指定的[HarmonyOS Sans SC 3500字版](https://github.com/iamdennisme/harmonyos-sans-collection/tree/main/simplified-chinese/3500-charset)**，不再默认Roboto/Segoe UI。字体随共享包离线提供，未覆盖的生僻字、其他文字及Emoji由系统回退，不能声称3500字库覆盖所有用户内容。

实际引入Regular400与Medium500，合计约2.04MiB；本地完整源包也没有独立600字体，因此非Apple的pageTitle使用实际500，通过字号区分层级，不合成加粗。表格中的600仅适用于Apple宿主。Apple的code使用Menlo；非Apple的code使用鸿蒙比例字体。

字体仓库已经基于用户本地源包重新整理。当前引用固定于`4c9c2ff93e771d0406b23dcead37ddb8e04e4bee`，SC3500各字重包含3500个汉字及1558个非汉字字符，保留hinting和布局特性。工作台字体文件与来源仓库逐字节一致，SHA-256及原许可保存在共享包字体目录。重建说明见[字体仓库修复记录](https://github.com/iamdennisme/harmonyos-sans-collection/blob/4c9c2ff93e771d0406b23dcead37ddb8e04e4bee/reports/REBUILD.md)。旧TC600属于此前混杂版本，已从当前字体仓库退役；不用于补SC字重。

应用启动调用`registerKeepluneFontLicenses()`注册许可；工作台提供来源和许可入口。未来正式产品迁入时，关于/许可页需保留HarmonyOS Sans Fonts使用声明。

行距上下均分，按钮使用control行盒。正文不使用负字间距；不逐按钮添加文字偏移；不裁切放大文本。`TextScaler`由宿主传入。code角色仅用于需要逐字符辨认的密码/验证码，不用于网址、标题或普通说明。

## 5. 间距、形状、边界与层次

| 分类 | Token / 数值 | 用途 |
| --- | --- | --- |
| 基础间距 | 4 / 8 / 12 / 16 / 24 / 32 | 有限尺度 |
| iconLabel / labelField | 6 / 6 | 按钮图文、标签到字段的光学间距 |
| related / fieldGap / sectionGap | 8 / 16 / 32 | 同组操作、字段、区块 |
| pageInset | 桌面24、触摸20 | 内容边距，窄窗允许布局调整 |
| control / row | 6 / 6 | 控件、选中行 |
| notice / popover / dialog | 8 / 12 / 14 | 局部提示、菜单、对话框 |
| border / focus / progress | 1 / 2 / 1.5 | 普通边界、焦点边框、进度线 |
| content / popover / dialog elevation | 0 / 8 / 16 | Flutter阴影层级，非Apple物理高度 |

内容卡片默认无阴影。菜单与必要模态才使用浮层表面；原生窗口和系统文件面板保持系统绘制。圆角不随文字缩放扩大，也不由各页面临时定义。高对比靠更明确的颜色与边界表达，不叠加强阴影。

## 6. 控件几何

| 规格 | 桌面 | iOS | Android |
| --- | --- | --- | --- |
| 最小按钮/图标命中 | 34 | 44 | 48 |
| 文字按钮最小宽 | 64 | 64 | 64 |
| 按钮水平/垂直内边距 | 12 / 8 | 16 / 11 | 16 / 11 |
| 按钮图标视觉尺寸 | 16 | 20 | 20 |
| 独立图标视觉尺寸 | 18 | 22 | 22 |
| 输入最小高度 | 38 | 48 | 48 |
| 输入水平/垂直内边距 | 12 / 8 | 12 / 11 | 12 / 11 |
| 列表最小高度 | 52 | 64 | 64 |
| 列表水平/垂直内边距 | 12 / 8 | 12 / 8 | 12 / 8 |

高度为下限，内容和文字缩放可能使实际控件更高。单行与多行字段共用文字规则，图标命中区不能被输入内边距挤小。按钮显式使用标准visualDensity，避免Material再次压缩；所有按钮类别共享几何。加载保留原内容测量尺寸，中心进度替换内容，禁止通过变更标签撑宽按钮。

## 7. 状态合同

| 状态 | 表现 | 不变量 |
| --- | --- | --- |
| 默认 | 按角色的表面/文字 | 主次操作不靠不同高度区分 |
| 悬停 | 前景色6%叠加 | 不改布局、不把必需动作藏到悬停 |
| 按下 | 前景色12%叠加 | 始终有可见反馈 |
| 焦点 | 独立2像素边框 | 不挤动内容，不等同选中 |
| 选中 | selection填充，必要图标强调 | 内容仍清晰；键盘焦点可同时存在 |
| 非活动选择 | inactiveSelection候选 | 暂仅定义色值，后续由真实窗口活动状态驱动 |
| 禁用 | disabled文字，低强调背景 | 无点击处理，不作为保存进度 |
| 忙碌 | 原按钮配色，等尺寸进度 | 禁止重复提交，保留布局 |
| 错误 | 红边、局部短说明 | 聚焦后仍保留错误边界；输入不丢失 |
| 只读 | 可阅读/可选择，禁止编辑 | 与不可用状态区分，不一律淡化 |

字段错误必须说明用户可以怎么继续；正常保存成功不显示大横幅。提示颜色由状态决定，页面不传任意HEX。危险确认保留安全的取消路径，不给破坏性操作默认提交焦点。

## 8. 布局与动效

布局候选：双栏起点820、三栏起点1120，侧栏236、列表312、编辑最大720、解锁最大360、对话框最大420。编辑标签横排起点560、标签宽112。由父级约束决定分栏；大字或内容不足时可以提前折叠，不能为了断点数值强塞列。

安全区、软键盘高度、系统标题栏不写成固定Token，用`SafeArea`、`MediaQuery`和平台宿主提供的真实空间。保留窗口尺寸、草稿和滚动状态；解锁/锁定不主动缩放窗口。

动效：控件反馈120ms，内容过渡候选180ms，`easeOutCubic`；复制局部反馈2秒，Tooltip等待500ms。减少动效将过渡置零，真实操作仍立即执行。内容过渡时长为已定义候选，并不表示所有样板已加入动画。加载指示表达状态，不用于装饰。主题预览即时切换；ThemeExtension实现颜色插值，供后续实际主题过渡使用。

## 9. 组件使用与后续范围

工作台已接入颜色、排版、按钮、图标操作、字段错误、提示、列表、菜单与对话框；Token页从实际代码读取浅深/增强对比色和规格。保持按钮对齐对照与加载交互，增加状态、间距、材质与动效说明。

本次不增加业务功能。系统强调色、真实非活动窗口选择、iOS/Android系统字体及动态文字行为、系统安全输入仍需在各宿主接入时确认。当前Material图标只是已存在的样板图标，图标库最终选择另行收敛；不宣称已实现SF Symbols字重匹配或原生玻璃材质。

设计确认后，产品页面只使用共享Token和组件。新增Token必须说明语义及使用场景；已有角色能够表达时复用。禁止单页覆盖主色、按钮字号、字重、圆角和密度来修局部观感。

### 工作台平台预览

工作台选择Android时通过显式`typographyPlatform`覆盖使用鸿蒙3500字体及实际500标题字重；选择iOS使用Apple系统字体，桌面选项使用当前桌面宿主字体。主题、组件和Token规格表统一读取`KDesign.typography`，避免只改正文而按钮/代码/规格仍读旧字体。外围工作台导航保持宿主字体。产品默认不设置覆盖，仍按实际平台选字体。此预览只用于视觉讨论，不等于Android/iOS原生渲染验收。
