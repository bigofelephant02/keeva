<div align="center">
  <img src="design/keeva-mark.png" alt="Keeva" width="88" height="88" />
  <h1>Keeva</h1>
  <p><strong>本地优先、跨平台的 KeePass KDBX 4.0 和 4.1 密码库客户端，采用共享 Rust 核心。</strong></p>
  <p>
    <img src="https://img.shields.io/badge/KDBX-4.0%20%2F%204.1-0A58CA?style=flat-square" alt="KDBX 4.0 / 4.1" />
    <img src="https://img.shields.io/badge/Core-Rust-B7410E?style=flat-square" alt="Rust 核心" />
    <img src="https://img.shields.io/badge/UI-Flutter-02569B?style=flat-square" alt="Flutter 界面" />
    <img src="https://img.shields.io/badge/Platforms-macOS%20%C2%B7%20Windows%20%C2%B7%20Linux%20%C2%B7%20Android%20%C2%B7%20Chrome-1F7A6E?style=flat-square" alt="支持平台" />
  </p>
  <p>
    <a href="https://github.com/iamdennisme/keeva/actions/workflows/ci.yml"><img src="https://github.com/iamdennisme/keeva/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
    <a href="https://github.com/iamdennisme/keeva/releases"><img src="https://img.shields.io/github/v/release/iamdennisme/keeva?style=flat-square" alt="最新版本" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-Apache--2.0-4C1?style=flat-square" alt="Apache-2.0" /></a>
  </p>
  <p>
    <a href="README.md">English</a> | <strong>简体中文</strong>
  </p>
  <p>
    <a href="#界面预览">预览</a> ·
    <a href="#核心特性">核心特性</a> ·
    <a href="#安全设计与边界">安全</a> ·
    <a href="#平台支持">平台</a> ·
    <a href="#架构设计">架构</a> ·
    <a href="#下载安装">下载</a> ·
    <a href="#从源码构建">构建</a> ·
    <a href="#许可证">许可证</a> ·
    <a href="#仓库结构">结构</a> ·
    <a href="CHANGELOG.md">更新日志</a>
  </p>
</div>

---

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/hero-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/hero-light.png" />
    <img src="docs/screenshots/hero-light.png" alt="Keeva 桌面端与 Android 端工作区" width="100%" />
  </picture>
</p>

Keeva 管理本机文件以及 WebDAV、Dropbox 上的 KeePass KDBX 4.0 和 4.1 密码库。`keeva_core` 用不含 `unsafe` 的 Rust 实现全部业务规则、KDBX 编解码与会话状态机。`keeva_facade` 负责共享 HTTPS 传输。Flutter 负责界面呈现，各端原生宿主只负责操作系统调用。

## 界面预览

<p align="center">
  <img src="docs/screenshots/themes-showcase.png" alt="Keeva 六套液态玻璃主题" width="100%" />
  <br />
  <sub>六套液态玻璃配色主题覆盖浅色与深色模式，并支持标准材质与四套图标包切换。</sub>
</p>

<p align="center">
  <img src="docs/screenshots/features-workflow.png" alt="快速解锁、远端密码库与密码生成器" width="100%" />
  <br />
  <sub>硬件快速解锁与密钥文件、本机/WebDAV/Dropbox 统一密码库浏览，以及内置 CSPRNG 密码生成器。</sub>
</p>

<p align="center">
  <img src="docs/screenshots/mobile-showcase.png" alt="Keeva Android 移动端界面" width="100%" />
  <br />
  <sub>响应式 Android 移动端界面，支持生物识别快速解锁、TOTP 验证码与通行密钥摘要。</sub>
</p>

## 核心特性

### 标准 KDBX 4.0 与 4.1 无损编辑

- 支持多级嵌套分组、多标签筛选、中文拼音检索、按库本机收藏与回收站恢复。草稿编辑与已保存的结构变更均支持撤销和重做。
- 内置多种条目模板和受保护自定义字段，明文查看敏感字段后按时自动遮蔽。
- 受限文本以及 PNG、JPEG、简单 WebP 静态图片纯内存解码预览，不写临时文件。可查看条目历史版本、导出历史附件并确认删除单个版本。
- 保存时保留未知字段、自定义图标、UUID、保护标记与 KDBX 元数据。无法保证无损往返时阻断写入。

### 本机与远端密码库

- 同一面板支持打开或新建本机 `.kdbx` 文件，并浏览、添加或删除 WebDAV 与 Dropbox 目录。列表保留最近记录，授权过期时可原位恢复。
- WebDAV 全程强制 HTTPS，覆盖局域网地址与重定向，写入前校验强 `ETag` 与 `If-Match`。Dropbox 使用 PKCE OAuth 授权，写入时校验 `update(rev)` 与 `strict_conflict`，支持自定义 App Key。
- 联网验证通过的远端库会在本机保存加密只读缓存。断网时仍可用原凭据解锁浏览、搜索、复制和查看验证码，同时禁止修改与覆写。

### TOTP、密码生成器与导入导出

- 支持 RFC 6238 `otpauth://` 链接（SHA-1、SHA-256、SHA-512，6 位或 8 位）以及 KeePassXC `otp` 字段。可通过手动输入、选图或拖图、剪贴板读图、macOS/Windows/Linux 单帧扫屏、Android 相册或相机扫码，以及 Chrome 网页扫码绑定。
- 侧边栏提供独立 TOTP 验证码视图，支持批量实时刷码、临期红色预警、编辑前快速绑定，以及在设置中配置解锁后默认直达验证码列表。
- 内置 CSPRNG 密码生成器，支持随机密码与易记短语，可在解锁页、系统托盘或菜单栏以及条目编辑器中直接使用。
- 支持将通用 CSV、未加密 Bitwarden JSON 和 KDBX 4.0 或 4.1 导入到按日期新建的顶层分组。导出支持加密 KDBX 4.1 副本，或经警告与主密码重验后的明文 CSV。

### 硬件快速解锁与自动填充

- 支持 KeePass XML v1.0 与 v2.0、32 字节二进制、64 位十六进制文本以及 SHA-256 密钥文件，并可在本机生成 `.keyx`。快速解锁分别接入 macOS Touch ID（`biometryCurrentSet`）、Android Keystore 生物识别和 Windows TPM 与 Windows Hello。解锁页支持凭据实时预检；桌面端关闭主窗口时保持密码库已解锁并释放主 Flutter 引擎，从托盘或 Dock 可快速恢复。
- `extensions/chrome/` 中的 Chrome 扩展通过 Native Messaging 和 Rust/WASM Noise 协议在本地加密配对，提供两阶段只读凭据释放、同源分步表单接力与 HTTPS 防降级保护。
- Android 通过 `AutofillService` 提供密码与验证码建议。在 Android 14+ 上，`CredentialProviderService` 支持通行密钥创建与登录，并为 `androidapp://` 原生应用和白名单浏览器提供只读密码与验证码建议。
- Chrome 扩展拦截 WebAuthn 通行密钥创建与登录请求，并提供凭据选择界面。桌面端支持通行密钥摘要、创建确认与草稿管理。

## 安全设计与边界

- 写入前，Rust 核对文件身份与内容哈希，发现外部修改时阻断覆盖并保留草稿。平台完成原子替换与刷盘（macOS 使用 `F_FULLFSYNC`，Android SAF 使用 `fd.sync()`，Windows 使用 `FlushFileBuffers` 与 `ReplaceFileW`，Linux 使用 `renameat` 与 `fsync`）后，Rust 重新读回并解密验证通过才报告成功。遇到网络或 IO 不确定结果（`OutcomeUncertain`）时触发读回核对，不盲目重试。
- 手动锁定、切库、空闲超时、系统锁屏、睡眠或退出会通过 `Zeroizing` 清零内存草稿与已解码秘密，并递增 `epoch` 与 `generation` 丢弃在途平台或网络回执。
- 敏感剪贴板写入附带所有权令牌，定时清除只删除 Keeva 写入的内容（Linux 同时附加 `x-kde-passwordManagerHint` 标记）。macOS 启用 `EnableSecureEventInput` 与 `NSWindow.sharingType = .none`，Android Release 启用 `FLAG_SECURE` 与 `android:allowBackup="false"`，Windows 启用 `WDA_EXCLUDEFROMCAPTURE`。
- Keeva 不发送任何遥测。诊断日志默认关闭，仅写本地文件，并按白名单脱敏。

## 平台支持

| 平台 | 最低基线 | 支持范围 |
| --- | --- | --- |
| macOS | 15.0+，仅 Apple 芯片 `arm64` | Swift 宿主、Touch ID 与钥匙串、单帧屏幕扫码、系统菜单与常驻图标、Chrome 本地桥接、Distribution PKG 安装器 |
| Android | 12 / API 31+，`arm64-v8a`，16 KB 页对齐 | Kotlin 宿主、SAF 读写、Keystore 生物识别、相册与相机扫码、密码与验证码自动填充、通过 `CredentialProviderService` 创建通行密钥与登录（Android 14 / API 34+） |
| Windows | 11 22H2+，`x64` 或 `arm64` | Win32 C++ Runner、TPM 与 Windows Hello 信封、单帧屏幕扫码、无边框标题栏、托盘、多视图设置、Inno Setup 6.6+ 安装器、Named Pipe IPC 与 Chrome 本地桥接 |
| Linux | `x64` 或 `arm64` 桌面端 | GTK3 C++ Runner、`libsecret-1` Secret Service、XDG Desktop Portal 单帧屏幕扫码、无边框 CSD 标题栏、托盘、多视图设置、Unix Domain Socket IPC 与 Chrome 本地桥接、`.deb` 与 `.tar.gz` 安装包 |
| Chrome 扩展 | Chrome 桌面端，`extensions/chrome/` | Rust/WASM Noise 配对、两阶段只读填充、同源接力与网页扫码、WebAuthn 通行密钥创建与登录选择界面 |

> [!NOTE]
> `make check`、`make test`、`make test-swift`、`make test-linux`、`make test-android` 或 `make test-extension` 通过不代表真机硬件、签名安装包或系统服务已完成验收。开发进度与人工实机验收在 GitHub Issues 追踪。

## 架构设计

Keeva 将界面、业务逻辑与系统调用解耦。替换 Flutter 只需接入新的 UI 消费方，新增操作系统只需实现无状态原子平台能力。

```mermaid
flowchart TD
    UI["Flutter 界面 (app/lib/pages 与 app/lib/ui)"] -->|"类型化意图与投影 (FRB)"| Facade["Rust 门面 (crates/keeva_facade)"]
    UI -.->|"仅 UI 窗口与菜单通道"| Channel["薄平台通道 (app/lib/platform)"]
    Facade -->|"业务规则与状态机"| Core["Rust 核心 (crates/keeva_core)"]
    Facade -->|"共享 HTTPS / TLS (rustls-platform-verifier)"| Remote["WebDAV / Dropbox HTTPS"]
    Core -->|"无状态原子能力与不透明 Token"| Platform["平台契约 (crates/keeva_platform)"]
    Platform -->|"原生适配器 (macOS / Android / Windows / Linux)"| Hosts["原生宿主 (Swift / Kotlin / C++)"]
    Hosts <-->|"本地 IPC / Native Messaging (Noise WASM)"| Ext["Chrome 扩展 (extensions/chrome)"]
```

- 依赖单向流动：`keeva_facade` 依赖 `keeva_core`，`keeva_core` 依赖 `keeva_platform`。`keeva_core` 不含 `unsafe`、不含平台条件编译，也不依赖 FRB 或 HTTP 客户端。
- 全部远端密码库 HTTPS 请求在 `keeva_facade` 后台线程执行，通过 `rustls-platform-verifier` 走系统证书校验。原生宿主与 Dart 不发起密码库 HTTP 请求，URL、OAuth 令牌与密文缓冲区不跨越 Dart FFI。
- [`tools/check_arch.py`](tools/check_arch.py)、[`tools/check_ui.py`](tools/check_ui.py)、[`tools/gen_tokens.py`](tools/gen_tokens.py) 的 `--check` 模式和 [`crates/keeva_platform/tests/contract.rs`](crates/keeva_platform/tests/contract.rs) 负责校验分层边界、设计令牌同步、零跳测及各端能力一致性。

## 下载安装

从 [GitHub Releases](https://github.com/iamdennisme/keeva/releases) 下载安装包。将下面的 `<version>` 替换为发布版本号：

| 平台 | 安装包 |
| --- | --- |
| macOS arm64 | `Keeva-<version>-macos-arm64.dmg` |
| Windows x64 | `Keeva-<version>-x64-setup.exe` |
| Linux x64 | `Keeva-<version>-linux-x64.deb`、`Keeva-<version>-linux-x64.tar.gz` |
| Android arm64 | `Keeva-<version>-android-arm64.apk` |
| Chrome 桌面端 | `Keeva-<version>-chrome-extension.zip` |

使用发布页的 `SHA256SUMS.txt` 核对下载文件。解压 Chrome 扩展 ZIP，在 `chrome://extensions` 开启开发者模式，然后选择**加载已解压的扩展程序**。本地桥接要求在同一台电脑上安装 Keeva。

## 从源码构建

### 环境准备

- Rust，版本锁定在 [`rust-toolchain.toml`](rust-toolchain.toml)，包含 `rustfmt` 与 `clippy`。
- Flutter，版本锁定在 [`.flutter-version`](.flutter-version)，默认经 [fenv](https://github.com/gavinliu/fenv) 调用。若使用全局 Flutter，可覆盖 `FLUTTER=flutter DART=dart`。
- Python 3（打包与安装包测试还需 `Pillow`），用于架构门禁、UI 检查、设计令牌生成与打包脚本。
- 各端工具链：macOS 需要 Xcode；Windows 需要 Visual Studio、CMake 与 Inno Setup 6.6+；Linux 需要 `clang`、`cmake`、`ninja-build`、`pkg-config`、`libgtk-3-dev`、`libsecret-1-dev`、`libayatana-appindicator3-dev`、`libgdk-pixbuf-2.0-dev`、`libpng-dev`、`liblzma-dev`；Android 需要 Android SDK、NDK `28.2.13676358` 与 `aarch64-linux-android` Rust 目标；Chrome 扩展需要 Node.js 与 `wasm32-unknown-unknown` 目标。
- 开发与测试仅使用本机生成的合成 KDBX 文件（存放于 `test-vaults/`），严禁读取真实密码库。
- 中国大陆网络环境可按需设置 `KEEVA_CARGO_ARGS='--config config/cargo-china.toml'`。

### 本地配置

#### Dropbox OAuth App Key

源码不内置 Dropbox App Key。你可以在编译期注入内置 Key，也可以在运行后进入设置的 Dropbox 页面填写自定义 App Key。

1. 将 [`.env.example`](.env.example) 复制为被 Git 忽略的 `.env`：

   ```sh
   cp .env.example .env
   ```

2. 在 [Dropbox 开发者后台](https://www.dropbox.com/developers/apps) 创建 Scoped Access 应用：
   - 在 OAuth 2 的 Redirect URIs 中添加 `keeva://auth/dropbox`。
   - 在 Permissions 中勾选 `account_info.read`、`files.metadata.read`、`files.content.read`、`files.content.write` 并点击 Submit。
3. 将公开的 App key（不要填写 App secret）写入 `.env` 中的 `KEEVA_DROPBOX_CLIENT_ID`。

#### 正式版签名

Debug 构建与自动化测试不需要正式签名。如需构建签名版 macOS 或 Android 安装包，请将 [`.signing.env.example`](.signing.env.example) 复制为 `.signing.env` 并填写本地证书或密钥库信息：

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
- 查看 [`Makefile`](Makefile) 获取全部构建、校验、测试、代码生成（`make tokens`、`make icons`、`make frb`）、截图（`make shots`、`make showcase`）与打包目标。

## 仓库结构

| 路径 | 职责 |
| --- | --- |
| [`app/`](app/) | Flutter 共享界面与 macOS、Android、Windows、Linux 原生宿主 |
| [`crates/keeva_core/`](crates/keeva_core/) | 业务规则、KDBX 4.0 与 4.1 编解码、协议状态机及 epoch/generation 撤销 |
| [`crates/keeva_facade/`](crates/keeva_facade/) | UI 唯一门面（FRB 绑定）与共享 HTTPS 传输适配 |
| [`crates/keeva_platform/`](crates/keeva_platform/) | 无状态平台原子能力、请求与回执类型及跨端合约测试 |
| [`extensions/chrome/`](extensions/chrome/) | Chrome 自动填充扩展与共享 Rust/WASM Noise 加密模块 |
| [`vendor/keepass/`](vendor/keepass/) | 带解析资源上限补丁的 `keepass-rs` |
| [`design/`](design/) | [设计令牌](design/tokens.json)、[图标字形定义](design/glyphs.json)、[应用图标源文件](design/keeva_icon.svg) 与品牌图形 |
| [`CHANGELOG.md`](CHANGELOG.md) | 发布说明与版本变更记录 |
| [`docs/`](docs/) | [第三方声明](docs/THIRD_PARTY_NOTICES.md)与由 `make showcase` 生成的 [`docs/screenshots/`](docs/screenshots/) 宣传截图 |
| [`installer/`](installer/) | macOS、Windows 与 Linux 安装器共享元数据与契约规范 |
| [`tools/`](tools/) | 令牌生成器、架构门禁、界面规范检查与 macOS、Windows、Linux 打包签名脚本 |
| [`AGENTS.md`](AGENTS.md) | 仓库开发约定与安全边界 |

## 社区与交流

反馈问题或提出建议请使用 [GitHub Issues](https://github.com/iamdennisme/keeva/issues)。

**友情链接** · [LINUX DO](https://linux.do/)

## 许可证

Keeva 源代码采用 [Apache-2.0](LICENSE)。第三方署名、随包资源与 vendored 代码的独立条款见 [NOTICE](NOTICE) 和[第三方声明](docs/THIRD_PARTY_NOTICES.md)。MiSans 字体保留小米字体协议，不适用 Apache-2.0。

安全漏洞按 [SECURITY.md](.github/SECURITY.md) 私密提交。报告中不要包含真实密码库或凭据。
