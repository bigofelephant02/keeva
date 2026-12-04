# Keelune Flutter 应用

应用入口为 [main.dart](lib/main.dart)。使用 `fenv exec flutter`，界面基于 `material_ui`。Flutter 管理导航、选择、焦点、忙碌状态和未提交草稿。页面将用户意图交给 Rust，并显示 Rust 返回的结果。Rust 决定业务步骤、授权、重试及失败收尾。

| 目录 | 职责 |
| --- | --- |
| [pages](lib/pages/) | 页面与交互状态 |
| [ui](lib/ui/) | 共享界面控件 |
| [theme](lib/theme/) | 主题与设计令牌。色值、字号、间距、圆角与图标尺寸取自主题及 `KSpace`、`KRadius`、`KIcon` 等刻度。 |
| [host](lib/host/) | 接收 Rust 请求，调用平台能力并返回回执 |
| [platform](lib/platform/)、[Runner](macos/Runner/) | Dart 平台通道与 Swift 原子能力实现 |
| [src/rust](lib/src/rust/) | `flutter_rust_bridge` 生成的 Rust 接口绑定 |

在仓库根目录运行 `make tokens`，从[设计令牌](../design/tokens.json)生成 [tokens.g.dart](lib/theme/tokens.g.dart)。修改 Rust 门面接口后，运行 `make frb` 更新绑定。两类生成文件均由生成器维护。

页面设计见 [UI 标准](../docs/ui.md)。平台能力见[架构边界](../docs/architecture.md)。构建步骤见[仓库 README](../README.md#在-macos-本地构建)。
