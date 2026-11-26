# Keelune · 月匣

Keelune 是一款以本地 KeePass KDBX 文件为核心的密码管理器，优先适配 macOS。密码库保存在你选择的位置。V1 围绕单个本地 KDBX 4.0/4.1 密码库，提供打开与解锁、浏览与搜索、条目编辑、备份和恢复流程。

## 开发入口

长期规则见 [文档入口](docs/README.md)，设计评审统一使用 [H5 设计稿](docs/design/reference/keelune-review.html)。产品范围与验收要求见 [V1 规格](docs/dev/product-v1.md)。具体平台能力以源码装配为准，缺失能力在接入点标注 TODO。

## 在 macOS 本地运行

Apple 芯片 Mac 上准备 Xcode、[fenv](https://github.com/gavinliu/fenv)、Python 3 和 Rust。Flutter 与 Rust 版本由仓库中的 `.flutter-version` 和 `rust-toolchain.toml` 固定。在仓库根目录执行：

```sh
fenv install
python3 scripts/run_macos.py
```

脚本在项目目录构建并启动 Release 版 `Keelune.app`。开发试用请使用独立的合成 KDBX 文件。

需要仓库提供的 Cargo 镜像配置时，可设置 `KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml'`。开发与合成验证约定见 [AGENTS.md](AGENTS.md)。

Windows、Linux 和 Android 的平台能力待接入。

## 仓库结构

| 路径 | 职责 |
| --- | --- |
| `apps/desktop` | Flutter 应用、内容界面和平台宿主 |
| `crates` | Rust 密码库状态、校验、保存、备份与恢复 |
| `native/apple` | macOS 文件授权、系统事件及安全能力适配 |
| `packages/keeplune_ui` | 共享设计 Token 和语义组件 |
| `docs/design/reference/keelune-review.html` | 唯一现行 H5 设计稿 |
| `tools/chrome_autofill_probe` | Chrome 自动填充的内部验证脚本 |

产品范围见 [V1 产品规范](docs/dev/product-v1.md)，分层和桥接约定见 [架构边界](docs/dev/architecture.md)。

界面规范见 [设计指南](docs/dev/ui.md)。阅读顺序见 [文档入口](docs/README.md)。
