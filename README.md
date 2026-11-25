# Keelune · 月匣

Keelune 是一款以本地 KeePass KDBX 文件为核心的密码管理器，优先适配 macOS。密码库保存在你选择的位置。V1 围绕单个本地 KDBX 4.0/4.1 密码库，提供打开与解锁、浏览与搜索、条目编辑、备份和恢复流程。

## 开发入口

长期规则见 [文档入口](docs/README.md)，设计评审统一使用 [H5 设计稿](docs/design/reference/keelune-review.html)。产品范围与验收要求见 [V1 规格](.trellis/spec/product/v1.md)。具体平台能力以源码装配为准，缺失能力在接入点标注 TODO。

## 在 macOS 本地运行

Apple 芯片 Mac 上准备 Xcode、FVM、Python 3 和 Rust。Flutter 与 Rust 版本由仓库中的 `.fvmrc` 和 `rust-toolchain.toml` 固定。在仓库根目录执行：

```sh
fvm install
python3 scripts/run_macos.py
```

脚本在项目目录构建并启动 Release 版 `Keelune.app`。开发试用请使用独立的合成 KDBX 文件。

需要仓库提供的 Cargo 镜像配置时，可设置 `KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml'`。开发与合成验证约定见 [AGENTS.md](AGENTS.md)。

## 在 Linux 本地运行

准备 FVM、仓库固定的 Rust、Clang、CMake、Ninja、pkg-config 和 GTK 3 开发文件。从仓库根目录运行：

```sh
fvm install
cd apps/desktop
fvm flutter run -d linux
```

构建 Release 时，在 `apps/desktop` 运行 `fvm flutter build linux --release`。Flutter 的 CMake 构建会编译 Rust 并将共享库打包到应用中。替换本地构建前，先保存修改并正常退出正在运行的本地版。开发试用使用合成库。

## 仓库结构

| 路径 | 职责 |
| --- | --- |
| `apps/desktop` | Flutter 应用、内容界面和平台宿主 |
| `crates` | Rust 密码库状态、校验、保存、备份与恢复 |
| `native/apple` | macOS 文件授权、系统事件及安全能力适配 |
| `packages/keeplune_ui` | 共享设计 Token 和语义组件 |
| `docs/design/reference/keelune-review.html` | 唯一现行 H5 设计稿 |
| `tools/design_gallery` | 已废弃的 Flutter 设计工作台，保留历史素材 |

产品范围见 [V1 产品规范](.trellis/spec/product/v1.md)，分层和桥接约定见 [架构边界](.trellis/spec/guides/architecture-boundaries.md)。

界面规范见 [设计指南](.trellis/spec/keeplune_ui/frontend/ui-standard.md)。阅读顺序见 [文档入口](docs/README.md)。
