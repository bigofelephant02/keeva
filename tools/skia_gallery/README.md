# Keeplune Skia 组件实验

独立框架的核心方案见 [THREE_PLATFORM_PLAN.md](THREE_PLATFORM_PLAN.md)。方案只讨论 Linux、macOS 和 Android 的基础能力；当前代码仍只实现 macOS 实验应用。

独立的 macOS 本地工作台。只使用合成文案，不连接 Rust、FRB、密码库或正式应用，也不安装到 `Applications`。这是一项架构实验，不是 Keeplune 的交付应用。

## 运行

在仓库根目录执行 `tools/skia_gallery/run.sh`。脚本将同一版本的 Skia m150 macOS 预编译库及 C++ headers 下载到本目录的 `.deps/`，编译并打开 `build/Keeplune Skia Gallery.app`。这两个目录均不进 Git；需要 Node/npm 和 Xcode 命令行工具。

## 分层

| 文件 | 职责 |
| --- | --- |
| `main.mm` | AppKit 窗口、Skia 栅格表面呈现、鼠标事件转发；搜索和密码字段使用原生 `NSTextField` / `NSSecureTextField` |
| `page.h/.cpp` | 页面状态、响应式宽度计算、组件组合和命中区域 |
| `components.h/.cpp` | 配对色、填充分类图形、按钮、名称头像、边框与文字绘制 |

这沿用参考项目 [jojoread-native](https://git.xjjj.co/crazy-world/mirror/jojoread-native) 的宿主、页面、公共绘制助手及原生输入分工，但没有接入其代码或资产。参考项目自身使用 C++20、Skia、页面层 `draw/touch` 和原生输入控件。

## 当前边界

工作台支持窗口宽度变化、深浅色切换、分类选择、保存按钮状态和列表选中。它的绘制按钮还没有键盘焦点或辅助功能元素；列表无滚动，窄高度只显示可用区域。绘制目前使用 CPU Skia 栅格表面拷贝到 AppKit，尚未引入 Metal 帧循环。以上均须在正式产品路线决策前解决。

开发时改颜色、间距等数据可通过文件监听让页面即时重画；改 C++ 组件代码需要重新编译和重启，或另外设计动态库替换机制。发布后不计划下载可执行 UI 代码；外观参数和非执行资源才适合按明确规则更新。
