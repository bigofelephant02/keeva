# Keelune · 月匣

Keelune 是一款以本地 KeePass KDBX 文件为核心的密码管理器，优先适配 macOS。密码库保存在你选择的位置。V1 围绕单个本地 KDBX 4.0/4.1 密码库，提供打开与解锁、浏览与搜索、条目编辑、备份和恢复流程。

## 开发入口

长期规则见 [文档入口](docs/README.md)，设计评审统一使用 [H5 设计稿](docs/design/reference/keelune-review.html)。产品范围与验收要求见 [产品清单](docs/dev/product.md)。具体平台能力以源码装配为准，缺失能力在接入点标注 TODO。

## 在 macOS 本地运行

Apple 芯片 Mac 上准备 Xcode、[fenv](https://github.com/gavinliu/fenv)、Python 3 和 Rust。Flutter 与 Rust 版本由仓库中的 `.flutter-version` 和 `rust-toolchain.toml` 固定。在仓库根目录执行：

```sh
fenv install
python3 scripts/run_macos.py
```

脚本在项目目录构建并启动 Release 版 `Keelune.app`。开发试用请使用独立的合成 KDBX 文件。

需要仓库提供的 Cargo 镜像配置时，可设置 `KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml'`。开发与合成验证约定见 [AGENTS.md](AGENTS.md)。

## 仓库结构

| 路径 | 职责 |
| --- | --- |
| `apps/desktop` | Flutter 应用（`lib/theme` 为由设计稿生成的主题）与 macOS 宿主 |
| `crates/keelune_core` | 业务规则、会话与 epoch/generation 撤销，直接读写 keepass-rs 模型 |
| `crates/keelune_facade` | UI 唯一入口：命令与视图类型，FRB 绑定 |
| `crates/keelune_platform` | 平台原子能力清单 |
| `vendor/keepass` | 带本地补丁的 keepass-rs |
| `tools/gen_tokens.py` | 由 H5 设计稿生成 Flutter 颜色 token |
| `legacy/` | 重写前的旧实现，只读参考，迁完后删除 |
| `docs/design/reference/keelune-review.html` | 唯一现行 H5 设计稿 |

产品范围见 [产品清单](docs/dev/product.md)，分层和桥接约定见 [架构边界](docs/dev/architecture.md)。

界面规范见 [设计指南](docs/dev/ui.md)。阅读顺序见 [文档入口](docs/README.md)。
