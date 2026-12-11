# Keelune Flutter 应用

应用入口为 [main.dart](lib/main.dart)，使用 `fenv exec flutter` 构建，界面基于 `material_ui`。Flutter 只管理导航、选择、焦点、忙碌状态和未提交草稿；页面向 Rust 提交用户意图并渲染投影，Rust 决定业务步骤、授权、重试与撤销。

| 目录 | 职责 |
| --- | --- |
| [lib/pages/](lib/pages/) | 页面与局部交互状态 |
| [lib/ui/](lib/ui/) | 共享界面组件（统一由 [ui.dart](lib/ui/ui.dart) 导出） |
| [lib/theme/](lib/theme/) | 主题与设计令牌刻度（由 [design/tokens.json](../design/tokens.json) 生成 [tokens.g.dart](lib/theme/tokens.g.dart)） |
| [lib/host/](lib/host/) | 驱动 Rust 效果指令、多窗口关闭协调与本地 IPC 转发 |
| [lib/platform/](lib/platform/) | 通用原子能力薄代理 [platform_channel.dart](lib/platform/platform_channel.dart) 与 Android 自动填充桥接 [android_fill_bridge.dart](lib/platform/android_fill_bridge.dart) |
| [macos/Runner/](macos/Runner/) | macOS Swift 原子能力适配器 |
| [android/](android/) | Android 14+ Kotlin 原子能力适配器与系统自动填充服务宿主 |
| [lib/src/rust/](lib/src/rust/) | `flutter_rust_bridge` 生成的 Rust 门面绑定 |

在仓库根目录运行 `make tokens` 更新设计令牌生成文件；修改 `keelune_facade` 接口后运行 `make frb` 重新生成绑定。

界面规范见 [UI 标准](../docs/ui.md)，原子能力见 [架构边界](../docs/architecture.md)，构建与测试命令见 [测试规则](../docs/testing.md) 与 [仓库 README](../README.md)。
