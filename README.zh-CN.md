<div align="center">
  <img src="design/keeplune-mark.png" alt="Keeva" width="88" height="88" />
  <h1>Keeva</h1>
  <p><strong>基于共享 Rust 核心的本地优先、跨平台 KeePass（KDBX 4.0 / 4.1）密码库客户端。</strong></p>
  <p>
    <img src="https://img.shields.io/badge/KDBX-4.0%20%2F%204.1-0A58CA?style=flat-square" alt="KDBX 4.0 / 4.1" />
    <img src="https://img.shields.io/badge/Rust-1.92-B7410E?style=flat-square" alt="Rust 1.92" />
    <img src="https://img.shields.io/badge/Flutter-3.50-02569B?style=flat-square" alt="Flutter 3.50" />
    <img src="https://img.shields.io/badge/Platforms-macOS%20%C2%B7%20Windows%20%C2%B7%20Android%20%C2%B7%20Chrome-1F7A6E?style=flat-square" alt="Platforms" />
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
    <a href="#文档导航">文档</a>
  </p>
</div>

---

Keeva 管理本机文件以及 WebDAV / Dropbox 远端存储上的 KeePass KDBX 4.0 和 4.1 密码库，一次只打开一个密码库，不设自建云账户与后台静默同步锁死。全部密码学、KDBX 编解码、远端 HTTPS 传输与会话状态机均由零 `unsafe` 的共享 Rust 核心（`keelune_core`）承担，Flutter 与各端原生宿主只负责界面呈现与操作系统原子操作。

## 核心特性

### 标准 KDBX 4.0 / 4.1 与无损编辑

- **完整库组织能力**：无限层级嵌套分组、多标签筛选、按库本机收藏、回收站恢复，以及面向草稿输入和已持久化结构操作的撤销/重做。
- **条目模板与字段保护**：内置登录账号、安全笔记、银行卡、身份信息、服务器/SSH 五种模板，明文显示敏感字段后 30 秒自动重新遮蔽。
- **附件与条目历史**：受限文本与静态图片（PNG、JPEG、简单 WebP）纯内存解码预览，不写临时文件；支持浏览条目历史版本、导出历史附件与确认删除单版本。
- **严格无损往返**：完整保留未知字段、自定义图标、UUID、保护标记与 KDBX 元数据；无法证明无损时阻断写入。

### 本机与远端密码库（WebDAV / Dropbox）

- **统一打开与新建面板**：同一入口集成「本机文件…」及 WebDAV / Dropbox 目录浏览、添加与删除，最多保留 5 条最近记录并支持原位恢复授权。
- **纯 HTTPS 与条件写入**：WebDAV 全程（含局域网与重定向）强制 HTTPS 并校验强 `ETag` + `If-Match`；Dropbox 使用 PKCE 网页授权、`update(rev)` + `strict_conflict` 冲突校验，并支持自定义 App Key。
- **离线只读缓存**：联网验证成功后在本机保存加密只读缓存；断网时可用原库凭据解锁浏览、搜索、复制和查看验证码，同时禁止修改与盲目覆写。

### TOTP、密码生成器与导入导出

- **TOTP 动态验证码（RFC 6238）**：支持 `otpauth://` 链接（SHA-1/256/512、6 位或 8 位）与 KeePassXC `otp` 字段兼容；支持手输、选图/拖图、剪贴板读图、macOS 15+ 单帧扫屏、Android 相册/相机扫码及 Chrome 网页扫码绑定。
- **CSPRNG 密码生成器**：可生成 8–128 位随机密码或易记短语，支持在解锁页、系统托盘/常驻菜单或条目编辑草稿内直接生成与填入。
- **导入与导出**：支持导入通用 CSV、未加密 Bitwarden JSON 与 KDBX 4.0/4.1（整批落入按日期新建的顶层分组）；支持导出加密 KDBX 4.1 副本或明文 CSV（须经警告与重验主密码）。

### 硬件快速解锁与系统自动填充

- **密钥文件与生物识别**：支持 KeePass XML v1.0/v2.0、32 字节二进制、64 位十六进制文本与任意文件 SHA-256 密钥文件（含本机 `.keyx` 生成），支持 macOS Touch ID（`biometryCurrentSet`）、Android Keystore 生物识别封装及 Windows TPM + Windows Hello（`windowsHello` 策略）。
- **Chrome 自动填充扩展（`extensions/chrome/`）**：基于 Rust/WASM Noise 协议的本地加密配对、两阶段只读凭据释放、同源分步表单接力与 HTTPS 防降级保护。
- **Android 系统自动填充**：接入 `AutofillService` 与 `CredentialProviderService`，为原生应用（`androidapp://`）及可信浏览器提供只读密码与验证码建议。

## 安全设计与边界

- **安全保存合同**：写前先核对原件身份与内容哈希，检测到外部修改立即阻止覆盖并保留草稿；经平台原子替换与刷盘（macOS `F_FULLFSYNC` 原子替换、Android SAF `fd.sync()`、Windows `FlushFileBuffers` + `ReplaceFileW`）后，Rust 必须重新读回并解密验证通过才报告已保存。网络超时或不确定结果（`OutcomeUncertain`）触发读回核对，绝不盲目重复写入。
- **锁库 epoch 撤销与内存清理**：手动锁定、切库、空闲超时、系统锁屏、睡眠或退出均立即清零内存草稿与已解码秘密（`Zeroizing`），并递增 Rust `epoch`/`generation` 撤销全部在途平台与网络回执。
- **剪贴板与窗口采集防护**：敏感复制附带所有权令牌并按设定时长（默认 30 秒）精确清除。macOS 启用 `EnableSecureEventInput` 与 `NSWindow.sharingType = .none`；Android Release 启用 `FLAG_SECURE` 与 `android:allowBackup="false"`；Windows 启用 `WDA_EXCLUDEFROMCAPTURE`。
- **零遥测与明确边界**：诊断日志默认关闭，仅本地脱敏记录白名单事件。Keeva 明确不做自建云账户、后台静默云同步、离线写队列、多库并开、跨库搜索、HOTP 与外部冲突自动合并。

## 平台支持

| 平台 | 最低基线 | 当前状态 |
| --- | --- | --- |
| **macOS** | 15.0+（仅 Apple 芯片 `arm64`） | 已接通 — Swift 宿主、Touch ID / 钥匙串、单帧屏幕扫码、系统菜单与常驻图标、Chrome 本地桥接（15.0 最低版本与签名 PKG 待实机验收） |
| **Android** | 14 / API 34+（`arm64-v8a`，16 KB 页对齐） | 已接通 — Kotlin 宿主、SAF 读写、Keystore 生物识别、相册与相机扫码、`AutofillService` 与 `CredentialProviderService`（真机与互操作待人工验收） |
| **Windows** | 11 22H2+（`x64` / `arm64`） | 宿主源码已合入 — Win32/C++ Runner、TPM + Windows Hello 信封、Named Pipe IPC、本机消息助手、无边框标题栏、托盘、多视图设置与 C++ 单测（待 Windows 实机验收与 Inno Setup 安装器） |
| **Chrome 扩展** | Chrome 桌面端（`extensions/chrome/`） | 已接通 — Rust/WASM Noise 配对、两阶段只读填充、同源接力与网页扫码（待签名桌面桥接实机验收） |
| **iOS / iPadOS** | 17.0+ | 规划中 — 尚未建立宿主 |
| **Linux** | 现代桌面发行版（`xdg-desktop-portal` + Secret Service） | 规划中 — 尚未建立宿主 |

> [!NOTE]
> `make check`、`make test` 或原生单测（`make test-swift`、`make test-android`、`make test-extension`）通过，不代表真机硬件、签名安装包（PKG / APK）或系统服务已完成验收。详见 [测试规则](docs/testing.md) 与 [AGENTS.md](AGENTS.md)。

## 架构设计

Keeva 遵循单一架构第一原则：**UI 可替换，平台可扩展**。替换 Flutter 只需更换 UI 消费者；新增操作系统只需实现 32 项无状态平台原子能力。

```mermaid
flowchart TD
    UI["Flutter 界面 (app/lib/pages 与 app/lib/ui)"] -->|"类型化意图与投影 (FRB)"| Facade["Rust 门面 (crates/keelune_facade)"]
    UI -.->|"仅 UI 窗口与菜单通道"| Channel["薄平台通道 (app/lib/platform)"]
    Facade -->|"业务规则与状态机"| Core["Rust 核心 (crates/keelune_core)"]
    Facade -->|"共享 HTTPS / TLS (rustls-platform-verifier)"| Remote["WebDAV / Dropbox HTTPS"]
    Core -->|"32 项无状态原子能力与不透明 Token"| Platform["平台契约 (crates/keelune_platform)"]
    Platform -->|"原生适配器 (macOS / Android / Windows)"| Hosts["原生宿主 (Swift / Kotlin / C++)"]
    Hosts <-->|"本地 IPC / Native Messaging (Noise WASM)"| Ext["Chrome 扩展 (extensions/chrome)"]
```

- **严格单向依赖**：`keelune_facade` -> `keelune_core` -> `keelune_platform`。`keelune_core` 不含 `unsafe`、不含平台条件编译、不依赖 FRB 或任何 HTTP 客户端。
- **网络与内存隔离**：全部远端密码库 HTTPS 请求在 `keelune_facade` 后台线程执行并经系统证书校验（`rustls-platform-verifier`）；原生宿主与 Dart 严禁私接 HTTP，URL、OAuth 令牌与密文缓冲区不跨越 Dart FFI。
- **机械门禁守护**：通过 `tools/check_arch.py`、`tools/check_ui.py`、`tools/gen_tokens.py --check` 与 `crates/keelune_platform/tests/contract.rs` 持续校验分层边界、设计令牌同步、五端零跳测及四端能力一致性。

## 从源码构建

> [!NOTE]
> **改名过渡说明**：产品对外展示名已确定为 **Keeva**，仓库内部 crate、包名与环境变量（如 `crates/keelune_*`、`KEELUNE_*`）正按 [rename-keelune-to-keeva.md](handoff/rename-keelune-to-keeva.md) 规划推进迁移。下文全部路径、命令与环境变量均匹配当前仓库，可直接运行。

### 环境准备

- **Rust** `1.92.0`（`rust-toolchain.toml` 已锁定并包含 `rustfmt` 与 `clippy`）
- **Flutter** `3.50.1`（通过 [fenv](https://github.com/gavinliu/fenv) 管理，版本见 `.flutter-version`）
- **Python 3**（用于架构门禁、UI 检查、设计令牌生成与打包脚本）
- **各端工具链**：Xcode（macOS）、Android SDK/NDK API 34+（Android）、Node.js 与 `wasm32-unknown-unknown` 目标（Chrome 扩展）
- **仅使用合成样本库**：开发调试只使用合成 KDBX 文件（如 `test-vaults/`），严禁读取真实密码库。
- **中国网络加速**：可设置 `KEELUNE_CARGO_ARGS='--config config/cargo-china.toml'`。

### 快速检查与测试

```sh
fenv install
make check    # 令牌同步、UI 静态规范、架构边界、rustfmt/clippy、dart format/analyze
make test     # Rust workspace + 假平台全流程测试，以及 Flutter 单测与交互测试
```

### 各平台构建与原生测试

```sh
# macOS（Apple 芯片）
make build-macos
make build-macos-release
make test-swift

# Android（arm64-v8a，16 KB 页对齐）
make build-android
make build-android-release
make test-android

# Chrome 扩展（构建后在 chrome://extensions 加载 extensions/chrome/）
make build-extension
make test-extension
```

- **Windows 11（`x64` / `arm64`）**：Runner 宿主、Facade DLL 接入与 C++/WinRT 测试套件（`app/windows/tests/CMakeLists.txt`）详见 [Windows 11 宿主设计](docs/features/windows-host.md)。
- **完整命令与日常使用**：全部 30 个 Makefile 目标见 [测试规则](docs/testing.md#4-门禁)（含 `make tokens`、`make frb`、`make shots`、`make package-macos` 与 Chrome 开发主机登记）；日常使用、升级与卸载见 [用户指南](docs/user-guide.zh-CN.md)。

## 仓库结构

| 路径 | 职责 |
| --- | --- |
| [`app/`](app/) | Flutter 共享界面（[`app/lib/`](app/lib/)）、macOS Swift 宿主（[`app/macos/Runner/`](app/macos/Runner/)）、Android Kotlin 宿主与自动填充服务（[`app/android/`](app/android/)）及 Windows C++/WinRT 宿主（[`app/windows/`](app/windows/)） |
| [`crates/keelune_core/`](crates/keelune_core/) | 业务规则、KDBX 4.0/4.1 编解码、协议状态机与 epoch/generation 撤销 |
| [`crates/keelune_facade/`](crates/keelune_facade/) | UI 唯一门面（FRB 绑定）与共享 HTTPS 传输适配 |
| [`crates/keelune_platform/`](crates/keelune_platform/) | 32 项无状态平台原子能力清单、请求回执类型与跨端合约测试 |
| [`extensions/chrome/`](extensions/chrome/) | Chrome 自动填充扩展与共享 Rust/WASM Noise 加密通信模块 |
| [`vendor/keepass/`](vendor/keepass/) | 带本地资源上限解析补丁的 `keepass-rs` |
| [`design/`](design/) | [统一 H5 设计稿](design/keelune-review.html)、[设计令牌](design/tokens.json) 与品牌图形 |
| [`tools/`](tools/) | 令牌生成器、架构门禁、界面规范检查与平台打包签名脚本 |
| [`docs/`](docs/) | 长期规范、功能设计与用户指南 |
| [`handoff/`](handoff/) | 人工验收清单与跨会话交接文档 |
| [`test-vaults/`](test-vaults/) | 开发与测试专用合成 KDBX 4.0/4.1 样本库 |

## 文档导航

| 文档 | 内容 |
| --- | --- |
| [用户指南](docs/user-guide.zh-CN.md) | 日常使用、Chrome / Android 自动填充启用、PKG 升级与卸载 |
| [产品清单](docs/product.md) | 产品范围、支持平台、功能状态与读写不变量 |
| [架构边界](docs/architecture.md) | 第一原则分层、32 项原子能力清单与跨层传输契约 |
| [UI 标准](docs/ui.md) · [统一 H5](design/keelune-review.html) | 设计令牌、共享组件、响应式排版与系统菜单 |
| [测试规则](docs/testing.md) | 测试准入、全部 30 个 Makefile 门禁与本地签名配置 |
| [文档入口](docs/README.md) | 文档总览与按改动范围划分的审查重点 |
| [AGENTS.md](AGENTS.md) | 贡献约定、安全边界与检查有效范围说明 |
| [改名交接](handoff/rename-keelune-to-keeva.md) | 全仓从 `keelune` 迁移至 `keeva` 的分批清单 |
