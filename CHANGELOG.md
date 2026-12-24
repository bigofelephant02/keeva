# Changelog

All notable changes to Keeva are documented in this file.

## [1.2.1-custom.1] - 2026-12-24

基于个人 fork `fix/windows-extension-compat`（提交 `11ef2440b76f5da57ef573f4b9215bda4fcce13d`）的 Android 系统自动填充修复版本，发布号为 `1.2.1-custom.1`。

- **Android 自动填充异常回调**：修复 `KeevaAutofillService` 对调度、后台准备/解析/查询及主线程响应构建异常的处理，保证每次填充请求只完成一次 `FillCallback`，并使用不含内部堆栈或用户信息的通用失败文案。
- **回归验证**：新增后台与主线程失败注入测试，验证异常场景只回调失败一次且成功回调不执行。
- **版本与产物**：同步 Android `versionName=1.2.1`、`versionCode=5`、Chrome `1.2.1.1`、Windows 资源 `1.2.1.5` 和自定义签名 APK 构建说明。

维护、版本映射、验证与同步上游流程见[自定义发布维护指南](docs/CUSTOM_RELEASE_MAINTENANCE.zh-CN.md)。

## [1.2.0-custom.1] - 2026-12-24

基于上游 `1.1.0`（提交 `45229eaf0c4722e5db418c3bfa31989fd40c1b2b`）的自定义 Windows 与 Chrome 修复版本。

- **Windows 稳定性**：升级至包含 ANGLE `41c0f6c4` 修复的 Flutter `3.52.0-0.2.pre`，修复多引擎窗口切换时 `flutter_windows.dll` 崩溃。
- **Windows 标题栏**：重新挂载 Flutter 视图后同步宿主 DPI 与窗口尺寸，修复主窗和设置窗最小化、最大化、关闭按钮不可见。
- **Chrome 138 兼容**：对 `storage.local.setAccessLevel` 做能力检测，修复旧版 Chrome 无法初始化身份与连接 Keeva 的问题；Chrome 140+ 限制保持不变。
- **版本与产物**：建立 `1.2.0-custom.1` 自定义发布映射，Windows 与 Chrome 产物不再沿用旧版本号。

维护、版本映射、验证与同步上游流程见[自定义发布维护指南](docs/CUSTOM_RELEASE_MAINTENANCE.zh-CN.md)。

## [1.1.0] - 2026-12-24

Full diff: https://github.com/iamdennisme/keeva/compare/v1.0.0...v1.1.0

### 中文

#### 新增功能

- **独立 TOTP 验证码视图**：侧边栏新增验证码专区，集中实时批量刷码，支持常用置顶、临期红色提醒与纯验证码条目；新建条目时可直接扫码或录入，并可在设置中将验证码列表设为解锁后的默认首页。
- **Linux 桌面端正式支持**：新增 Linux `x64` / `arm64` 桌面版，支持系统钥匙串、屏幕扫码、系统托盘、Chrome 扩展本地配对自动填充，提供 `.deb` 与 `.tar.gz` 安装包。
- **扩大 Android 系统覆盖**：最低系统要求降至 Android 12，覆盖更多在用设备。

#### 体验优化

- **桌面关窗后台保持解锁**：关闭主窗口后密码库保持解锁并降低后台内存占用，从托盘或 Dock 点击即可立刻恢复使用。
- **冷启动与解锁更顺滑**：消除启动闪屏与首帧卡顿，密码库解锁和切换响应更连贯。
- **全新单色图标与界面打磨**：换装单色雕塑感 `K` 应用图标；重设计解锁页居中密码库选择器，新增凭据实时校验与不阻塞界面的密钥文件选择；统一全端提示条、警告和空状态视觉反馈。

#### 问题修复

- 修复远端密码库在启动和快速解锁时可能长时间卡住的问题。
- 修复部分 WebDAV 服务同步失败的问题，并在新建远端密码库前检查同名文件以防误覆盖。
- 提升打开其他 KeePass 客户端生成的 KDBX 4 文件的兼容性。
- 修复部分 Android 设备生物识别状态识别不准确，以及点击解锁后缺少加载提示的问题。
- 修复 macOS 与 Windows 上 Chrome 扩展本地配对的偶发连接异常。

### English

#### New Features

- **Dedicated TOTP Authenticator View**: Added a sidebar authenticator section with live batch codes, pinned favorites, urgent expiry red alerts, and standalone TOTP-only entries. Set up codes by scanning or typing before opening the editor, and optionally land directly on the authenticator view after unlock.
- **Linux Desktop Support**: Added Linux `x64` and `arm64` desktop builds with system keyring integration, screen QR scan, system tray, Chrome extension local pairing, and `.deb` / `.tar.gz` packages.
- **Broader Android Support**: Lowered the minimum OS requirement to Android 12 to support more devices.

#### Improvements

- **Background Keep-Unlocked on Desktop**: Closing the main window keeps your vault unlocked in the background with lower memory usage and restores immediately from the tray or Dock.
- **Faster, Cleaner Startup**: Eliminated cold-start splash flicker and first-frame jank for smoother launching and vault switching.
- **Monochrome Icon and UI Polish**: Introduced the monochrome sculptural `K` app icon, redesigned the unlock screen with a centered vault switcher, added live credential validation and non-blocking key-file selection, and unified status notices and empty states across platforms.

#### Bug Fixes

- Fixed remote vault startup and quick-unlock hangs.
- Fixed WebDAV sync failures with certain servers and added a pre-create filename check to avoid accidental overwrites.
- Improved compatibility when opening KDBX 4 files created by other KeePass apps.
- Fixed inaccurate biometric capability detection on Android and missing loading feedback after starting an unlock.
- Fixed occasional local pairing errors between desktop apps and the Chrome extension on macOS and Windows.

## [1.0.0] - 2026-12-22

Initial public release: https://github.com/iamdennisme/keeva/releases/tag/v1.0.0
