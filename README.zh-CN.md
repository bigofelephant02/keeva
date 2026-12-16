<div align="center">
  <img src="design/keeva-mark.png" alt="Keeva" width="88" height="88" />
  <h1>Keeva</h1>
  <p><strong>基于共享 Rust 核心的本地优先、跨平台 KeePass（KDBX 4.0 / 4.1）密码库客户端。</strong></p>
  <p>
    <img src="https://img.shields.io/badge/KDBX-4.0%20%2F%204.1-0A58CA?style=flat-square" alt="KDBX 4.0 / 4.1" />
    <img src="https://img.shields.io/badge/Core-Rust-B7410E?style=flat-square" alt="Rust 核心" />
    <img src="https://img.shields.io/badge/UI-Flutter-02569B?style=flat-square" alt="Flutter 界面" />
    <img src="https://img.shields.io/badge/Platforms-macOS%20%C2%B7%20Windows%20%C2%B7%20Android%20%C2%B7%20Chrome-1F7A6E?style=flat-square" alt="支持平台" />
  </p>
  <p>
    <a href="README.md">English</a> | <strong>简体中文</strong>
  </p>
  <p>
    <a href="#核心特性">核心特性</a> ·
    <a href="#安全设计与边界">安全</a> ·
    <a href="#平台支持">平台</a> ·
    <a href="#架构设计">架构</a> ·
    <a href="#从源码构建">构建</a> ·
    <a href="#仓库结构">结构</a>
  </p>
</div>

---

Keeva 管理本机文件以及 WebDAV / Dropbox 远端存储上的 KeePass KDBX 4.0 和 4.1 密码库。全部业务规则、KDBX 编解码与会话状态机位于零 `unsafe` 的共享 Rust 核心（`keeva_core`），共享 HTTPS 传输位于 `keeva_facade`，Flutter 与各端原生宿主只负责界面呈现与操作系统原子操作。

## 核心特性

### 标准 KDBX 4.0 / 4.1 与无损编辑

- **完整库组织能力**：无限层级嵌套分组、多标签筛选、中文拼音检索、按库本机收藏、回收站恢复，以及面向草稿输入和已持久化结构操作的撤销/重做。
- **条目模板与字段保护**：内置多种条目模板与受保护自定义字段，明文显示敏感字段后按时自动重新遮蔽。
- **附件与条目历史**：受限文本与静态图片（PNG、JPEG、简单 WebP）纯内存解码预览，不写临时文件；支持浏览条目历史版本、导出历史附件与确认删除单版本。
- **严格无损往返**：完整保留未知字段、自定义图标、UUID、保护标记与 KDBX 元数据；无法证明无损时阻断写入。

### 本机与远端密码库（WebDAV / Dropbox）

- **统一打开与新建面板**：同一入口集成「本机文件…」及 WebDAV / Dropbox 目录浏览、添加与删除，保留最近记录并支持原位恢复授权。
- **纯 HTTPS 与条件写入**：WebDAV 全程（含局域网与重定向）强制 HTTPS 并校验强 `ETag` + `If-Match`；Dropbox 使用 PKCE 网页授权、`update(rev)` + `strict_conflict` 冲突校验，并支持自定义 App Key。
- **离线只读缓存**：联网验证成功后在本机保存加密只读缓存；断网时可用原库凭据解锁浏览、搜索、复制和查看验证码，同时禁止修改与盲目覆写。

### TOTP、密码生成器与导入导出

- **TOTP 动态验证码（RFC 6238）**：支持 `otpauth://` 链接（SHA-1/256/512、6 位或 8 位）与 KeePassXC `otp` 字段兼容；支持手输、选图/拖图、剪贴板读图、macOS / Windows 单帧扫屏、Android 相册/相机扫码及 Chrome 网页扫码绑定。
- **CSPRNG 密码生成器**：支持随机密码与易记短语，可在解锁页、系统托盘/常驻菜单或条目编辑草稿内直接生成与填入。
- **导入与导出**：支持导入通用 CSV、未加密 Bitwarden JSON 与 KDBX 4.0/4.1（整批落入按日期新建的顶层分组）；支持导出加密 KDBX 4.1 副本或明文 CSV（须经警告与重验主密码）。

### 硬件快速解锁与系统自动填充

- **密钥文件与生物识别**：支持 KeePass XML v1.0/v2.0、32 字节二进制、64 位十六进制文本与任意文件 SHA-256 密钥文件（含本机 `.keyx` 生成），支持 macOS Touch ID（`biometryCurrentSet`）、Android Keystore 生物识别封装及 Windows TPM + Windows Hello（`windowsHello` 策略）。
- **Chrome 自动填充扩展（`extensions/chrome/`）**：基于 Rust/WASM Noise 协议的本地加密配对、两阶段只读凭据释放、同源分步表单接力与 HTTPS 防降级保护。
- **Android 系统自动填充**：接入 `AutofillService` 与 `CredentialProviderService`，为原生应用（`androidapp://`）及可信浏览器提供只读密码与验证码建议。

## 安全设计与边界

- **安全保存合同**：写前先核对原件身份与内容哈希，检测到外部修改立即阻止覆盖并保留草稿；经平台原子替换与刷盘（macOS `F_FULLFSYNC` 原子替换、Android SAF `fd.sync()`、Windows `FlushFileBuffers` + `ReplaceFileW`）后，Rust 必须重新读回并解密验证通过才报告已保存。网络超时或不确定结果（`OutcomeUncertain`）触发读回核对，绝不盲目重复写入。
- **锁库 epoch 撤销与内存清理**：手动锁定、切库、空闲超时、系统锁屏、睡眠或退出均立即清零内存草稿与已解码秘密（`Zeroizing`），并递增 Rust `epoch`/`generation` 撤销全部在途平台与网络回执。
- **剪贴板与窗口采集防护**：敏感复制附带所有权令牌并定时精确清除。macOS 启用 `EnableSecureEventInput` 与 `NSWindow.sharingType = .none`；Android Release 启用 `FLAG_SECURE` 与 `android:allowBackup="false"`；Windows 启用 `WDA_EXCLUDEFROMCAPTURE`。
- **零遥测与本地诊断**：诊断日志默认关闭，仅本地脱敏记录白名单事件。

## 平台支持

| 平台 | 最低基线 | 支持范围 |
| --- | --- | --- |
| **macOS** | 15.0+（仅 Apple 芯片 `arm64`） | Swift 宿主、Touch ID / 钥匙串、单帧屏幕扫码、系统菜单与常驻图标、Chrome 本地桥接、Distribution PKG 安装器 |
| **Android** | 14 / API 34+（`arm64-v8a`，16 KB 页对齐） | Kotlin 宿主、SAF 读写、Keystore 生物识别、相册与相机扫码、`AutofillService` 与 `CredentialProviderService` |
| **Windows** | 11 22H2+（`x64` / `arm64`） | Win32/C++ Runner、TPM + Windows Hello 信封、单帧屏幕扫码、无边框标题栏、托盘、多视图设置、Inno Setup 6.6+ 安装器、Named Pipe IPC 与本机消息助手（应用内自动填充入口尚未启用） |
| **Chrome 扩展** | Chrome 桌面端（`extensions/chrome/`） | Rust/WASM Noise 配对、两阶段只读填充、同源接力与网页扫码 |

> [!NOTE]
> `make check`、`make test` 或原生单测（`make test-swift`、`make test-android`、`make test-extension`）通过，不代表真机硬件、签名安装包（PKG / APK）或系统服务已完成验收。开发进度与人工实机验收统一在 GitHub Issues 追踪。

## 架构设计

Keeva 遵循单一架构第一原则：**UI 可替换，平台可扩展**。替换 Flutter 只需更换 UI 消费者；新增操作系统只需实现无状态平台原子能力。

```mermaid
flowchart TD
    UI["Flutter 界面 (app/lib/pages 与 app/lib/ui)"] -->|"类型化意图与投影 (FRB)"| Facade["Rust 门面 (crates/keeva_facade)"]
    UI -.->|"仅 UI 窗口与菜单通道"| Channel["薄平台通道 (app/lib/platform)"]
    Facade -->|"业务规则与状态机"| Core["Rust 核心 (crates/keeva_core)"]
    Facade -->|"共享 HTTPS / TLS (rustls-platform-verifier)"| Remote["WebDAV / Dropbox HTTPS"]
    Core -->|"无状态原子能力与不透明 Token"| Platform["平台契约 (crates/keeva_platform)"]
    Platform -->|"原生适配器 (macOS / Android / Windows)"| Hosts["原生宿主 (Swift / Kotlin / C++)"]
    Hosts <-->|"本地 IPC / Native Messaging (Noise WASM)"| Ext["Chrome 扩展 (extensions/chrome)"]
```

- **严格单向依赖**：`keeva_facade` -> `keeva_core` -> `keeva_platform`。`keeva_core` 不含 `unsafe`、不含平台条件编译、不依赖 FRB 或任何 HTTP 客户端。
- **网络与内存隔离**：全部远端密码库 HTTPS 请求在 `keeva_facade` 后台线程执行并经系统证书校验（`rustls-platform-verifier`）；原生宿主与 Dart 严禁私接 HTTP，URL、OAuth 令牌与密文缓冲区不跨越 Dart FFI。
- **机械门禁守护**：通过 [`tools/check_arch.py`](tools/check_arch.py)、[`tools/check_ui.py`](tools/check_ui.py)、[`tools/gen_tokens.py`](tools/gen_tokens.py)（`--check`）与 [`crates/keeva_platform/tests/contract.rs`](crates/keeva_platform/tests/contract.rs) 持续校验分层边界、设计令牌同步、零跳测及各端能力一致性。

## 从源码构建

### 环境准备

- **Rust**（版本锁定在 [`rust-toolchain.toml`](rust-toolchain.toml)，含 `rustfmt` 与 `clippy`）
- **Flutter**（版本锁定在 [`.flutter-version`](.flutter-version)，默认通过 [fenv](https://github.com/gavinliu/fenv) 调用；若直接使用全局 Flutter，可覆盖 `FLUTTER=flutter DART=dart`）
- **Python 3**（用于架构门禁、UI 检查、设计令牌生成与打包脚本）
- **各端工具链**：Xcode（macOS）、Visual Studio / CMake / Inno Setup 6.6+（Windows）、Android SDK/NDK `28.2.13676358` 与 `aarch64-linux-android` 目标（Android）、Node.js 与 `wasm32-unknown-unknown` 目标（Chrome 扩展）
- **仅使用合成样本库**：开发调试只使用本机生成的合成 KDBX 文件（见 [`test-vaults/`](test-vaults/)），严禁读取真实密码库。
- **中国网络加速**：可设置 `KEEVA_CARGO_ARGS='--config config/cargo-china.toml'`。

### 本地配置（可选）

#### Dropbox OAuth App Key

仓库源码不内置硬编码的 Dropbox App Key。你可以在编译期注入内置 Key，也可以在应用运行后前往 **设置 -> Dropbox** 手动配置自定义 App Key。

1. 复制 [`.env.example`](.env.example) 为 `.env`（已被 `.gitignore` 忽略，不会入库）：

   ```sh
   cp .env.example .env
   ```

2. 在 [Dropbox 开发者后台](https://www.dropbox.com/developers/apps) 创建 Scoped access 应用：
   - 在 `Settings -> OAuth 2 -> Redirect URIs` 添加：`keeva://auth/dropbox`
   - 在 `Permissions` 勾选并点击底部 **Submit**：`account_info.read`、`files.metadata.read`、`files.content.read`、`files.content.write`
3. 将公开的 **App key**（不要填写 App secret）写入 `.env` 中的 `KEEVA_DROPBOX_CLIENT_ID`。

#### 正式版签名

Debug 构建与自动化测试不需要正式签名。如需构建正式签名版 macOS 或 Android 安装包，请复制 [`.signing.env.example`](.signing.env.example) 为 `.signing.env`（已被 `.gitignore` 忽略）并填写本地证书或密钥库信息：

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

- **Windows 11（`x64` / `arm64`）**：C++/WinRT 原生合约测试运行 `ctest --test-dir <build-dir> -C Release`，安装包打包运行 `make package-windows`。
- **完整命令列表**：查看 [`Makefile`](Makefile) 获取全部构建、校验、测试、代码生成（`make tokens`、`make frb`）、截图（`make shots`）与打包目标。

## 仓库结构

| 路径 | 职责 |
| --- | --- |
| [`app/`](app/) | Flutter 共享界面与各平台原生宿主（macOS、Android、Windows） |
| [`crates/keeva_core/`](crates/keeva_core/) | 业务规则、KDBX 4.0/4.1 编解码、协议状态机与 epoch/generation 撤销 |
| [`crates/keeva_facade/`](crates/keeva_facade/) | UI 唯一门面（FRB 绑定）与共享 HTTPS 传输适配 |
| [`crates/keeva_platform/`](crates/keeva_platform/) | 无状态平台原子能力清单、请求回执类型与跨端合约测试 |
| [`extensions/chrome/`](extensions/chrome/) | Chrome 自动填充扩展与共享 Rust/WASM Noise 加密通信模块 |
| [`vendor/keepass/`](vendor/keepass/) | 带本地资源上限解析补丁的 `keepass-rs` |
| [`design/`](design/) | [设计令牌](design/tokens.json)、[图标字形定义](design/glyphs.json) 与品牌图形 |
| [`installer/`](installer/) | macOS 与 Windows 安装器共享元数据与契约规范 |
| [`tools/`](tools/) | 令牌生成器、架构门禁、界面规范检查与 macOS / Windows / Android 打包签名脚本 |
| [`AGENTS.md`](AGENTS.md) | 精简仓库开发约定与安全边界 |
