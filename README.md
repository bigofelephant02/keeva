# Keelune · 月匣

Keelune 是一款以本地 KeePass KDBX 文件为核心的密码管理器，优先适配 macOS。密码库保存在你选择的位置。V1 围绕单个本地 KDBX 4.1 密码库，提供打开与解锁、浏览与搜索、条目编辑、备份和恢复流程。

## 当前状态

- **macOS** 是当前开发和试用重点。项目已有本地构建入口，V1 仍在开发与验收中。
- **Android** 已接入文档打开、解锁和只读工作区，原位写回仍在开发。
- **Linux** 可运行[独立设计稿](tools/design_gallery/README.md)，密码库应用仍在后续平台路线中。各平台的功能和验收状态见 [V1 规格](docs/specification/Keelune_V1_SPEC.md) 和 [实际进度](docs/specification/progress.md)。

## 在 macOS 本地运行

Apple 芯片 Mac 上准备 Xcode、FVM、Python 3 和 Rust。Flutter 与 Rust 版本由仓库中的 `.fvmrc` 和 `rust-toolchain.toml` 固定。在仓库根目录执行：

```sh
fvm install
python3 scripts/run_macos.py
```

脚本在项目目录构建并启动 Release 版 `Keelune.app`。也可双击「运行 Keelune.command」。开发试用请使用独立的合成 KDBX 文件。

需要仓库提供的 Cargo 镜像配置时，可设置 `KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml'`。开发与合成验证约定见 [AGENTS.md](AGENTS.md)。

## 仓库结构

| 路径 | 职责 |
| --- | --- |
| `apps/desktop` | Flutter 应用、内容界面和平台宿主 |
| `crates` | Rust 密码库状态、校验、保存、备份与恢复 |
| `native/apple` | macOS 文件授权、系统事件及安全能力适配 |
| `packages/keeplune_ui` | 共享设计 Token 和语义组件 |
| `tools/design_gallery` | 独立 Flutter 设计稿 |

实现范围与验收项见 [V1 任务表](docs/specification/TASKS.md)，分层和桥接约定见 [架构边界](docs/specification/architecture-boundaries.md)，当前接续入口见 [开发交接](docs/specification/AGENT_HANDOFF.md)。

界面规范见 [设计指南](docs/design/KEEPLUNE_UI_GUIDE.md)。早期计划、ADR 和验证证据见 [历史档案](docs/archive/README.md)。
