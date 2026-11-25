# Keelune 开发约定

## 第一原则

- Flutter 只负责共享 UI、导航与交互状态；Rust 负责跨平台业务规则、状态与持久化；平台适配器只提供操作系统原子能力。
- 换 UI 不重写业务，加平台不复制流程。审查沿完整调用链回答这两个问题，"用了 Rust API" 不算证据。细则见 [架构边界](.trellis/spec/guides/architecture-boundaries.md)。
- 用户删除或暂不做的功能，连同入口、专用代码、绑定和测试一起移除，不只藏按钮。
- 缺失的平台能力在接入点标 TODO 并明确报错，不切换实现、不伪造成功。

## 安全红线

- 只用合成数据库和合成凭据，不读真实密码库，不记录主密码、字段内容、解密模型或完整投影。
- 未经独立客户端互操作与故障恢复验证，不增加覆盖真实用户数据库的写入路径；低成本 KDF 只在测试 fixture 中。
- lock/shutdown 后的在途结果按 epoch/generation 撤销，只由 Rust 判定；平台与 UI 只原样带回不透明 token。
- 不提交真实密码库、密钥、凭据、签名私钥、环境秘密、构建产物、本机缓存或代理地址。

## 验证

- 功能完成时执行 `make check`（fmt + clippy `-D warnings`）与 `make test`（`cargo test --workspace --all-features`），通过后再提交。
- 中国网络：`KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml'`。Flutter 用 `fvm flutter`。
- 测试类型、准入条件与 Release 交付见 [测试规则](.trellis/spec/guides/testing-rules.md)。

## Git 约定

- 每个克隆执行 `git config --local core.hooksPath .githooks`（提交前自动检查 Rust 格式）。
- 一个可验证的改动一个提交，说明写清行为变化、实际执行的检查与剩余缺口。不另建任务表、进度日志或交接文档。
- 远程仓库保持私有；完成的提交可直接推送到 origin。

## 规范地图

| 规范 | 内容 |
| --- | --- |
| [规范索引](.trellis/spec/guides/index.md) | 全部规范与按改动范围的审查要点 |
| [V1 规格](.trellis/spec/product/v1.md) | 功能范围、产品验收、交付约束 |
| [架构边界](.trellis/spec/guides/architecture-boundaries.md) | 职责分层、平台原子能力、禁用词 |
| [交互简化](.trellis/spec/guides/interaction-simplification.md) | 全产品任务流程原则 |
| [UI 标准](.trellis/spec/keeplune_ui/frontend/ui-standard.md) | 视觉、组件、布局；设计稿 [统一 H5](docs/design/reference/keelune-review.html) |
| [测试规则](.trellis/spec/guides/testing-rules.md) | 测试、门禁、本地 Release |

Flutter 界面工作使用项目 skill `flutter-cross-platform-uiux`。

<!-- TRELLIS:START -->
# Trellis Instructions

These instructions are for AI assistants working in this project.

This project is managed by Trellis. The working knowledge you need lives under `.trellis/`:

- `.trellis/workflow.md` — development phases, when to create tasks, skill routing
- `.trellis/spec/` — package- and layer-scoped coding guidelines (read before writing code in a given layer)
- `.trellis/workspace/` — per-developer journals and session traces
- `.trellis/tasks/` — active and archived tasks (PRDs, research, jsonl context)

If a Trellis command is available on your platform (e.g. `/trellis:finish-work`, `/trellis:continue`), prefer it over manual steps. Not every platform exposes every command.

If you're using Codex or another agent-capable tool, additional project-scoped helpers may live in:
- `.agents/skills/` — reusable Trellis skills
- `.codex/agents/` — optional custom subagents

Managed by Trellis. Edits outside this block are preserved; edits inside may be overwritten by a future `trellis update`.

<!-- TRELLIS:END -->
