# Changelog

All notable changes to Keeva are documented in this file.

## [1.1.0] - 2026-12-24

Full diff: https://github.com/iamdennisme/keeva/compare/v1.0.0...v1.1.0

### 中文

- **Linux 桌面端正式支持**：新增 Linux `x64` / `arm64` GTK3 原生宿主，支持 `libsecret-1` Secret Service、XDG Desktop Portal 单帧屏幕扫码、无边框 CSD 标题栏、系统托盘、Unix Domain Socket IPC 与 Chrome 本地桥接，以及 `.deb` / `.tar.gz` 安装包。
- **独立 TOTP 验证码视图**：侧边栏新增验证码专区分组，支持批量实时刷码、临期红色预警、编辑前扫码/录入快速绑定，以及在设置中配置解锁后默认直达验证码列表。
- **全新单色雕塑感图标与全端视觉打磨**：采用 Noir 同源单色黑曜石 + 缎面银雕塑 `K` 图标，建立 `design/keeva_icon.svg` 单一矢量源与全平台生成脚本（`make icons`）；统一四级状态反馈组件（`KNotice`、`KEmptyState` 与提示条）、重设计解锁页顶栏密码库选择器与状态胶囊，并落地 UI 静态规范门禁。
- **桌面后台保持解锁与冷启动优化**：桌面端关闭主窗口时保持密码库已解锁并释放主 Flutter 引擎降低内存占用，从托盘或 Dock 可秒开恢复；消除冷启动闪屏与首帧卡顿（含 Android 启动页无缝衔接）；KDBX Argon2id KDF 改用操作系统映射内存块，修复远端库启动与快速解锁网络挂起。
- **Android 12 兼容与多端稳定性修复**：Android 最低系统要求降至 Android 12（API 31），修复生物识别能力映射与解锁加载态；新增凭据实时预检与异步密钥文件选择；WebDAV 支持无引号 `ETag` 并在新建前检查目标是否存在；增强 KDBX 4 `EndOfHeader` 兼容性；修复 macOS 本地 IPC 动态签名标志与 Windows `LocalIpcServer` 句柄捕获。
- **Rust 宿主运行时下沉**：将 `HostRuntime`、`LocalIpcServer` 与自动快速解锁状态机下沉至 Rust，通过薄 C-ABI（macOS/Windows/Linux）与 JNI（Android）桥接各端，Flutter 保持纯 UI 层。

### English

- **Linux Desktop Support**: Added GTK3 native host for Linux `x64`/`arm64` with `libsecret-1` Secret Service, XDG Desktop Portal single-frame screen QR scan, frameless CSD titlebar, tray, Unix Domain Socket IPC + Chrome Native Messaging bridge, and `.deb` / `.tar.gz` packages.
- **Dedicated TOTP Authenticator View**: Added a sidebar TOTP section with live batch codes, urgent expiry red warnings, pre-editor QR/manual setup, and a configurable unlock landing page.
- **Monochrome App Icon & UI Optical Overhaul**: Redesigned the Keeva app icon in a monochrome obsidian and satin-silver sculptural `K` style generated from a single SVG source (`design/keeva_icon.svg` via `make icons`); unified 4-tier UI feedback (`KNotice`, `KEmptyState`, refined toasts), redesigned the unlock header with a centered vault picker and status pill, and added static UI feedback checks.
- **Background Unlock Persistence & Startup Polish**: Closing the main desktop window now keeps the vault unlocked in the background while tearing down the main Flutter engine to save memory; eliminated cold-start splash flicker and first-frame jank; switched Argon2id KDF buffers to OS-mapped memory and fixed remote vault startup and quick-unlock hangs.
- **Android 12 Support & Cross-Platform Fixes**: Lowered Android minimum SDK to Android 12 (API 31) and fixed biometric capability mapping; added live credential preflight validation and async key-file selection; added unquoted WebDAV ETag support, pre-create existence checks, and broader KDBX 4 `EndOfHeader` compatibility; fixed macOS local IPC signing flags and Windows `LocalIpcServer` handle capture.
- **Rust Host Runtime Architecture**: Moved `HostRuntime`, `LocalIpcServer`, and the auto quick-unlock state machine into Rust behind thin C-ABI (desktop) and JNI (Android) bridges, keeping Flutter strictly UI-focused.

## [1.0.0] - 2026-12-22

Initial public release: https://github.com/iamdennisme/keeva/releases/tag/v1.0.0
