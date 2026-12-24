# Keeva 技术文档

[English](TECHNICAL.md) | **简体中文** · 返回 [README](../README.zh-CN.md)

本文档说明 Keeva 的分层架构、安全实现细节、各平台构建基线、从源码编译步骤以及仓库目录职责。面向普通用户的产品介绍与下载指引见 [README.zh-CN.md](../README.zh-CN.md)。

[![CI](https://github.com/iamdennisme/keeva/actions/workflows/ci.yml/badge.svg)](https://github.com/iamdennisme/keeva/actions/workflows/ci.yml)

## 架构设计

Keeva 将界面呈现、业务规则、宿主运行时与系统调用解耦。替换 Flutter 只需接入新的 UI 消费方，新增操作系统只需在平台契约下实现无状态原子能力。

```mermaid
flowchart TD
    UI["Flutter 界面 (app/lib/pages 与 app/lib/ui)"] -->|"类型化意图与投影 (FRB)"| Facade["Rust 门面与 HostRuntime (crates/keeva_facade)"]
    UI -.->|"仅 UI 窗口与菜单通道"| Channel["薄平台通道 (app/lib/platform)"]
    Facade -->|"业务规则与状态机"| Core["Rust 核心 (crates/keeva_core)"]
    Facade -->|"共享 HTTPS / TLS (rustls-platform-verifier)"| Remote["WebDAV / Dropbox HTTPS"]
    Core -->|"无状态原子能力与不透明 Token"| Platform["平台契约 (crates/keeva_platform)"]
    Platform -->|"薄 C-ABI (桌面) / JNI (Android)"| Hosts["原生宿主 (Swift / Kotlin / C++)"]
    Hosts <-->|"本地 IPC / Native Messaging (Noise WASM)"| Ext["Chrome 扩展 (extensions/chrome)"]
```

- 依赖严格单向流动：`keeva_facade` 依赖 `keeva_core`，`keeva_core` 依赖 `keeva_platform`。`keeva_core` 不含 `unsafe`、不含平台条件编译，也不依赖 FRB 或 HTTP 客户端。
- `HostRuntime`、`LocalIpcServer` 与自动快速解锁状态机统一下沉至 Rust，在 macOS、Windows 与 Linux 上经薄 C-ABI 桥接，在 Android 上经 JNI 桥接。
- 全部远端密码库 HTTPS 请求在 `keeva_facade` 后台线程执行，通过 `rustls-platform-verifier` 走系统证书校验。原生宿主与 Dart 不发起密码库 HTTP 请求，URL、OAuth 令牌与密文缓冲区不跨越 Dart FFI。
- 桌面端关闭主窗口时保持密码库已解锁，同时释放主 Flutter 引擎以降低内存占用；从托盘或 Dock 再次打开时直接恢复到存活的 Rust 会话。
- [`tools/check_arch.py`](../tools/check_arch.py)、[`tools/check_ui.py`](../tools/check_ui.py)、[`tools/gen_tokens.py`](../tools/gen_tokens.py) 的 `--check` 模式和 [`crates/keeva_platform/tests/contract.rs`](../crates/keeva_platform/tests/contract.rs) 负责校验分层边界、设计令牌同步、状态反馈组件规范、零跳测及各端能力一致性。

## 安全实现细节

### 原子写入与冲突核对

- 写入前，Rust 核对文件身份与内容哈希，发现外部修改时阻断覆盖并保留草稿。
- 平台完成原子替换与刷盘：macOS 使用 `F_FULLFSYNC`，Android SAF 使用 `fd.sync()`，Windows 使用 `FlushFileBuffers` 与 `ReplaceFileW`，Linux 使用 `renameat` 与 `fsync`。
- 刷盘完成后，Rust 重新读回并解密验证通过才报告成功。
- 遇到网络或 IO 不确定结果（`OutcomeUncertain`）时触发读回核对，不盲目重试。

### 远端传输与离线缓存

- WebDAV 全程强制 HTTPS，覆盖局域网地址与重定向，写入前校验强 `ETag` 或无引号 `ETag` 与 `If-Match`。新建远端密码库前先检查目标路径是否存在，防止误覆写。
- Dropbox 使用 PKCE OAuth（回调地址 `keeva://auth/dropbox`），写入时校验 `update(rev)` 与 `strict_conflict`，支持自定义 App Key。
- 联网验证通过的远端库会在本机保存加密只读缓存。断网时仍可用原凭据解锁浏览、搜索、复制和查看验证码，同时禁止修改与覆写。

### 内存清零、KDF 与过期回调拦截

- 手动锁定、切库、空闲超时、系统锁屏、睡眠或退出会通过 `Zeroizing` 清零内存草稿与已解码秘密。
- 生命周期切换时，Rust 递增 `epoch` 与 `generation`，丢弃迟到的平台或网络回执。
- 补丁后的 [`vendor/keepass/`](../vendor/keepass/) 中，Argon2id KDF 改用操作系统映射内存块。

### 防截屏、剪贴板与 Chrome 配对

- 敏感剪贴板写入附带所有权令牌，定时清除只删除 Keeva 写入的内容。Linux 写入时同时附加 `x-kde-passwordManagerHint` 标记。
- macOS 启用 `EnableSecureEventInput` 与 `NSWindow.sharingType = .none`；Android Release 启用 `FLAG_SECURE` 与 `android:allowBackup="false"`；Windows 启用 `WDA_EXCLUDEFROMCAPTURE`。
- [`extensions/chrome/`](../extensions/chrome/) 中的 Chrome 扩展通过 Native Messaging 和 Rust/WASM Noise 协议在本地加密配对，提供两阶段只读凭据释放、同源分步表单接力与 HTTPS 防降级保护。
- Keeva 不发送任何遥测。诊断日志默认关闭，仅写本地文件，并按白名单脱敏。

### 密钥文件与 KDBX 兼容

- 支持 KeePass XML v1.0 与 v2.0、32 字节二进制、64 位十六进制文本以及 SHA-256 密钥文件，并可在本机生成 `.keyx`。
- 保存时保留未知字段、自定义图标、UUID、保护标记与 KDBX 元数据。无法保证无损往返时阻断写入。
- 打开时兼容受限长度的 KDBX 4 `EndOfHeader` 标记，保存时写回标准标记。
- 附件支持受限文本与 PNG、JPEG、简单 WebP 静态图片纯内存解码预览，不写临时文件。

## 平台基线与验收范围

| 平台 | 最低基线 | 技术范围 |
| --- | --- | --- |
| macOS | 15.0+，仅 Apple 芯片 `arm64` | Swift 宿主、薄 C-ABI 桥接、Touch ID（`biometryCurrentSet`）与钥匙串、单帧屏幕扫码、系统菜单与常驻图标、Chrome 本地桥接、Distribution PKG 安装器 |
| Android | 12 / API 31+，`arm64-v8a`，16 KB 页对齐 | Kotlin 宿主、JNI 桥接、SAF 读写、Keystore 生物识别、相册与相机扫码、`AutofillService` 密码与验证码自动填充、`CredentialProviderService` 通行密钥创建/登录及面向 `androidapp://` 应用和白名单浏览器的只读密码/验证码建议（Android 14 / API 34+） |
| Windows | 11 22H2+，`x64` 或 `arm64` | Win32 C++ Runner、薄 C-ABI 桥接、TPM 与 Windows Hello 信封、单帧屏幕扫码、无边框标题栏、托盘、独立设置引擎、Inno Setup 6.6+ 安装器、Named Pipe IPC 与 Chrome 本地桥接 |
| Linux | `x64` 或 `arm64` 桌面端 | GTK3 C++ Runner、薄 C-ABI 桥接、`libsecret-1` Secret Service、XDG Desktop Portal 单帧屏幕扫码、无边框 CSD 标题栏、托盘、独立设置引擎、Unix Domain Socket IPC 与 Chrome 本地桥接、`.deb` 与 `.tar.gz` 安装包 |
| Chrome 扩展 | Chrome 桌面端，[`extensions/chrome/`](../extensions/chrome/) | Rust/WASM Noise 配对、两阶段只读填充、同源接力与网页扫码、WebAuthn 通行密钥创建与登录选择界面 |

> [!NOTE]
> `make check`、`make test`、`make test-swift`、`make test-linux`、`make test-android` 或 `make test-extension` 通过不代表真机硬件、签名安装包或系统服务已完成验收。开发进度与人工实机验收在 GitHub Issues 追踪。

## 从源码构建

### 环境准备

- Rust，版本锁定在 [`rust-toolchain.toml`](../rust-toolchain.toml)，包含 `rustfmt` 与 `clippy`。
- Flutter，版本锁定在 [`.flutter-version`](../.flutter-version)，默认经 [fenv](https://github.com/gavinliu/fenv) 调用。若使用全局 Flutter，可覆盖 `FLUTTER=flutter DART=dart`。
- Python 3（打包、宣传图合成、官网资源同步及安装包测试还需 `Pillow`）。
- 各端工具链：
  - macOS：Xcode。
  - Windows：Visual Studio、CMake 与 Inno Setup 6.6+。
  - Linux：`clang`、`cmake`、`ninja-build`、`pkg-config`、`libgtk-3-dev`、`libsecret-1-dev`、`libayatana-appindicator3-dev`、`libgdk-pixbuf-2.0-dev`、`libpng-dev` 与 `liblzma-dev`。
  - Android：Android SDK、NDK `28.2.13676358` 与 `aarch64-linux-android` Rust 目标。
  - Chrome 扩展：Node.js 与 `wasm32-unknown-unknown` Rust 目标。
- 开发与测试仅使用本机生成的合成 KDBX 文件（存放于 `test-vaults/`），严禁读取真实密码库。
- 中国大陆网络环境可按需设置 `KEEVA_CARGO_ARGS='--config config/cargo-china.toml'`。

### 本地配置

#### Dropbox OAuth App Key

源码不内置 Dropbox App Key。你可以在编译期注入内置 Key，也可以在运行后进入设置的 Dropbox 页面填写自定义 App Key。

1. 将 [`.env.example`](../.env.example) 复制为被 Git 忽略的 `.env`：

   ```sh
   cp .env.example .env
   ```

2. 在 [Dropbox 开发者后台](https://www.dropbox.com/developers/apps) 创建 Scoped Access 应用：
   - 在 OAuth 2 的 Redirect URIs 中添加 `keeva://auth/dropbox`。
   - 在 Permissions 中勾选 `account_info.read`、`files.metadata.read`、`files.content.read`、`files.content.write` 并点击 Submit。
3. 将公开的 App key（不要填写 App secret）写入 `.env` 中的 `KEEVA_DROPBOX_CLIENT_ID`。

#### 正式版签名

Debug 构建与自动化测试不需要正式签名。如需构建签名版 macOS 或 Android 安装包，请将 [`.signing.env.example`](../.signing.env.example) 复制为 `.signing.env` 并填写本地证书或密钥库信息：

```sh
cp .signing.env.example .signing.env
chmod 600 .signing.env
```

### 快速检查与测试

```sh
fenv install
make check    # 令牌同步、UI 静态规范、架构边界、rustfmt/clippy、dart format/analyze
make test     # Rust workspace + 假平台全流程测试，以及 Flutter 单测与交互测试
```

### 各平台构建与原生测试

```sh
# macOS（Apple 芯片）
make build-rust
make build-macos
make build-macos-release
make test-swift

# Linux（x64 或 arm64）
make build-rust-linux
make build-linux
make build-linux-release
make test-linux
make package-linux
make test-package-linux

# Android（arm64-v8a，16 KB 页对齐）
make build-rust-android
make build-android
make build-android-release
make test-android

# Chrome 扩展（构建后在 chrome://extensions 加载 extensions/chrome/）
make build-extension
make test-extension

# KDBX 跨工具互操作测试
make test-interop
```

- 在 Windows 11 `x64` 或 `arm64` 上，使用 `ctest --test-dir <build-dir> -C Release` 运行 C++/WinRT 合约测试，使用 `make package-windows` 打包安装器。
- 查看 [`Makefile`](../Makefile) 获取全部构建、校验、测试、代码生成（`make tokens`、`make icons`、`make frb`）、截图（`make shots`、`make showcase`）与打包目标。
- 执行 `make showcase` 后，运行 `python3 -B tools/sync_website_assets.py` 将优化后的 WebP 与 OG 封面同步到 `website/assets/`。

## 仓库结构

| 路径 | 职责 |
| --- | --- |
| [`app/`](../app/) | Flutter 共享界面与 macOS、Android、Windows、Linux 原生宿主 |
| [`crates/keeva_core/`](../crates/keeva_core/) | 业务规则、KDBX 4.0 与 4.1 编解码、协议状态机及 epoch/generation 撤销 |
| [`crates/keeva_facade/`](../crates/keeva_facade/) | UI 唯一门面（FRB 绑定）、`HostRuntime`、`LocalIpcServer` 与共享 HTTPS 传输适配 |
| [`crates/keeva_platform/`](../crates/keeva_platform/) | 无状态平台原子能力、请求与回执类型及跨端合约测试 |
| [`extensions/chrome/`](../extensions/chrome/) | Chrome 自动填充扩展与共享 Rust/WASM Noise 加密模块 |
| [`vendor/keepass/`](../vendor/keepass/) | 带解析资源上限与 OS 映射 Argon2id 内存补丁的 `keepass-rs` |
| [`design/`](../design/) | [设计令牌](../design/tokens.json)、[图标字形定义](../design/glyphs.json)、[应用图标源文件](../design/keeva_icon.svg) 与品牌图形 |
| [`CHANGELOG.md`](../CHANGELOG.md) | 发布说明与版本变更记录 |
| [`docs/`](./) | 技术文档、[第三方声明](THIRD_PARTY_NOTICES.md)与由 `make showcase` 生成的 [`screenshots/`](screenshots/) 宣传截图 |
| [`website/`](../website/) | 双语静态官网与隐私政策页面 |
| [`installer/`](../installer/) | macOS、Windows 与 Linux 安装器共享元数据与契约规范 |
| [`tools/`](../tools/) | 令牌生成器、架构门禁、界面规范检查、宣传图与官网资源脚本及打包签名脚本 |
| [`AGENTS.md`](../AGENTS.md) | 仓库开发约定与安全边界 |
