# iOS 布局间距参考

Apple 按布局用途给出间距。下表用点（pt）计量。核对日期为 2026-11-29。

| 用途 | Apple 的说明 | 来源 |
| --- | --- | --- |
| 页面水平边距 | 紧凑宽度用 16 pt。常规宽度用 20 pt。UIKit 会按视图配置计算实际边距。 | [设计团队问答](https://developer.apple.com/news/?id=s8sl4tpa)、[UIKit 布局边距](https://developer.apple.com/documentation/uikit/positioning-content-within-layout-margins) |
| 安全区域 | 安全区域避开硬件和系统栏遮挡。布局指南提供内容边距。 | [布局指南](https://developer.apple.com/design/human-interface-guidelines/layout) |
| 普通子视图内边距 | UIKit 默认每侧通常为 8 pt。安全区域和父视图可增大该值。 | [UIView 布局边距](https://developer.apple.com/documentation/uikit/uiview/layoutmargins) |
| 相邻视图间距 | SwiftUI 可按每对相邻视图选择默认距离。 | [VStack 初始化方法](https://developer.apple.com/documentation/swiftui/vstack/init(alignment:spacing:content:)) |
| 相邻控件留白 | 对有可见边框的控件，Apple 通常建议四周留约 12 pt。 | [无障碍指南](https://developer.apple.com/design/human-interface-guidelines/accessibility) |
| 按钮触控区域 | Apple 通常建议至少 44 × 44 pt。该值描述手指可点按的区域。 | [按钮指南](https://developer.apple.com/design/human-interface-guidelines/buttons) |

**项目建议**

手机页面可用 16 pt 作为水平边距起点。同组标签和输入框宜靠近。不同分组可增大间距。验收时分别量取视觉间距和触控区域。[布局指南](https://developer.apple.com/design/human-interface-guidelines/layout)、[界面设计提示](https://developer.apple.com/design/tips/)

**调整前的 D04 手机稿**

在 390 × 800 的 Chromium 触控视口打开统一 H5，进入「生产」。以下是 CSS 逻辑像素。导航栏左键为 32 × 44，右侧更多按钮为 44 × 44。页面水平边距为 16。导航栏到搜索框为 16，搜索框到列表为 8。单行分组高 55，图标底板距屏幕左边 24。正式稿应核对返回热区和单、双行列表密度。上一轮 330 宽的局部草图仅用于确认导航与 Toast。更新后的评审册使用完整手机视口，并提供模拟安全区、大字号与键盘场景。以上测量来自 H5；iOS 系统布局仍需通过模拟器或设备核对。
