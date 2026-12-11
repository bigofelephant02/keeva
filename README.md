# Keelune · 月匣

Keelune 是跨平台 KeePass（KDBX 4.0/4.1）密码库客户端，支持本机文件密码库以及 Dropbox、WebDAV 远端密码库。当前支持 macOS 15.0+（仅 Apple 芯片）、Android 14+（`arm64-v8a`）与 Chrome 自动填充扩展。应用一次打开一个密码库，提供解锁、搜索、编辑、TOTP 动态验证码、密码生成、导入导出与安全保存。

## 快速起步

准备 Rust（`rust-toolchain.toml`）、[fenv](https://github.com/gavinliu/fenv)（`.flutter-version`）、Python 3，以及对应平台的 Xcode 或 Android SDK/NDK。开发调试只使用独立的合成 KDBX 文件。中国网络可设置 `KEELUNE_CARGO_ARGS='--config config/cargo-china.toml'`。

```sh
fenv install
make check
make test
make build-macos
make build-android
```

扩展开发先运行 `make build-extension`，再在 Chrome 扩展程序页加载 `extensions/chrome/`。完整的 30 个构建、原生单测、签名打包与 Chrome 主机登记命令见 [测试规则](docs/testing.md#4-门禁)。日常使用、安装包升级与卸载步骤见 [用户指南](docs/user-guide.zh-CN.md#macos-上的-chrome-自动填充)。

## 仓库结构

| 路径 | 职责 |
| --- | --- |
| `app/` | Flutter 共享界面（`app/lib/`）、macOS Swift 宿主（`app/macos/Runner/`）与 Android Kotlin 宿主（`app/android/`） |
| `crates/keelune_core` | 业务规则、KDBX 编解码、远端与填充协议、会话状态机与 epoch/generation 撤销 |
| `crates/keelune_facade` | UI 唯一门面与共享 HTTPS 传输适配，经 `flutter_rust_bridge` 生成绑定 |
| `crates/keelune_platform` | 平台原子能力清单、请求回执类型与跨端合约测试 |
| `extensions/chrome/` | Chrome 自动填充扩展与共享 Rust/WASM 加密通信模块 |
| `vendor/keepass/` | 带本地资源上限解析补丁的 `keepass-rs` |
| `design/` | [统一 H5 设计稿](design/keelune-review.html)、[设计令牌](design/tokens.json) 与品牌图形 |
| `tools/` | 令牌生成器、架构门禁、界面规范检查与平台打包签名脚本 |
| `docs/` | 长期规范、功能设计与用户指南 |
| `handoff/` | 人工验收清单与跨会话交接文档 |

## 规范入口

- 开发约定与安全边界：[AGENTS.md](AGENTS.md)
- 文档导航与审查重点：[文档入口](docs/README.md)
- 产品范围与功能状态：[产品清单](docs/product.md)
- 分层职责与原子能力：[架构边界](docs/architecture.md)
- 视觉令牌与交互准则：[UI 标准](docs/ui.md)
