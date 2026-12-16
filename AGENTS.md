# Keeva 开发约定

Keeva 是跨平台 KeePass（KDBX 4.0/4.1）密码库客户端；Rust 独占业务与持久化，Flutter 只做界面，各平台宿主只提供原子能力。

## 核心命令与入口

| 命令 | 用途 |
| --- | --- |
| `make check` | 全套静态门禁 |
| `make test` | Rust 与 Flutter 核心测试 |
| `make shots` | 无窗口 UI 评审截图 |
| `make tokens` | 从 [tokens.json](design/tokens.json) 同步生成设计令牌 |
| `make frb` | 重新生成 FRB 绑定并格式化 |

中国网络执行 `make` 时设置 `KEEVA_CARGO_ARGS='--config config/cargo-china.toml'`（直接运行 `cargo` 时显式传 `--config config/cargo-china.toml`）。其余构建、打包、原生单测与互操作目标见 [测试规则](docs/testing.md)。
复杂任务由 `SessionStart` 路由至 [keeva-mode](.agents/skills/keeva-mode/SKILL.md)；子代理开工前先读 [worker.md](.agents/skills/keeva-mode/worker.md)。

## 第一原则与机械门禁

- Flutter 只管导航、选择、焦点、忙碌状态与未提交输入；Rust 独占业务规则、状态机、校验、持久化与 epoch/generation 撤销；各平台宿主只实现 [架构边界](docs/architecture.md) 登记的原子能力。
- 替换消费者测试：换 UI 或加平台后仍需要的代码必须放进 Rust。沿完整调用链审查；调用了 Rust API 不算证据。
- 新增或删除平台能力先更新 [架构边界](docs/architecture.md)、[contract.rs](crates/keeva_platform/tests/contract.rs) 与各端实现。退役功能连同入口、绑定与测试同批删净；未接入项标 TODO 并明确报错。
- **机械优先**：重复错误按「架构与类型 → 静态检查 / 合约测试 / Hook → 删旧文字 → 极短规则」固化，见 [correct](.agents/skills/correct/SKILL.md)。现行机械检查见 [Cargo.toml](Cargo.toml)、[analysis_options.yaml](app/analysis_options.yaml)、[check_arch.py](tools/check_arch.py)、[check_ui.py](tools/check_ui.py)、[gen_tokens.py](tools/gen_tokens.py)、[contract.rs](crates/keeva_platform/tests/contract.rs) 与 [hooks.json](.agents/hooks.json)。

## 安全红线与边界

- **总是**：写文件前先说明目标、拟改文件与做法、验证命令；只用合成密码库与合成凭据，低成本 KDF 只放测试 fixture；lock/shutdown 后由 Rust 按 epoch/generation 撤销在途结果；只汇报实际跑过的检查与退出结果。
- **先问用户（`ask_question`）**：方案分叉或改架构边界/核心规范（未获批时）；删除产品代码或文件；新增或修改覆盖真实用户数据库的写入路径，须补独立客户端互操作与故障恢复验证；安装或覆盖正式应用、启动应用抢焦点；`sudo`、修改系统或钥匙串设置；推送远端（`git push`）。
- **绝不**：读取真实密码库；在日志、输出或提交中记录主密码、字段值、解密模型、完整投影或访问令牌；提交密码库、密钥、私钥、环境秘密、构建产物或本机缓存；为测试给产品加开关、ABI 或 feature。

## 检查通过不代表什么

| 通过了 | 不能据此声称 |
| --- | --- |
| `make test` | 原生平台适配器、系统文件面板、沙箱授权、Keychain/Keystore、生物识别或真实网络可用 |
| `make test-swift` / `make test-android` / Windows CTest | 真实应用窗口、系统自动填充弹窗、沙箱权限或系统生物识别交互正确 |
| `make test-package-macos` / `make test-package-windows` | 真实 Installer 窗口、UAC、正式签名公证、升级或卸载人工验收通过 |
| `make test-extension` | 真实 Chrome 加载扩展、签名 PKG 系统级 Native Messaging 主机端到端联通 |
| `make build-macos` / `make build-android` | Release 正式签名与公证有效、真机窗口或系统服务交互正确 |
| `flutter analyze` / `make check-ui` | 视觉对齐统一 H5、真实设备布局与交互可用 |

声称右列成立，必须附实际人工验收或本地 Release 验证记录。

## 沟通、文档与 Git

- **沟通**：先结论后原因，简短直接、主动语态；不用比喻、口语、破折号连接或含糊词。文件引用用 `file://` 链接；向用户提问一律用 `ask_question`（推荐项首位标 `(Recommended)`）。
- **反讨好与止损**：「不值得做」是合法结论。同一门禁连修两次失败，立即停下验证前提。
- **文档与进度**：任务进度、跨会话交接与人工验收统一记入 GitHub Issue，不在仓库内建进度或交接文档。可从代码或目录直接获取的知识不重复抄写进文档，包括计数、目录树、构建与调用细节。
- **Git**：改动默认留在工作区供审阅，经用户明确要求再提交与推送；一个可验证改动一个提交，写清行为变化、实际检查与剩余缺口。

## Bug

先复现流程，定位首个被违反的契约，在所属层修复并补根因回归测试；不特判数据、不压制症状、不放宽校验。

## 按需文档

| 文档 | 何时阅读 |
| --- | --- |
| [架构边界](docs/architecture.md) | 改桥接、平台层、传输边界或原子能力清单 |
| [测试规则](docs/testing.md) | 新增测试、查看 Makefile 门禁目标或打本地 Release 包 |
| [产品边界](docs/product.md) | 改产品定位或跨功能数据安全不变量 |
| [UI 标准](docs/ui.md)、[统一 H5](design/keeva-review.html)、[ui-parity](.agents/skills/ui-parity/SKILL.md) | 改页面、共享组件、任务流程简化或响应式排版 |
| [安全与威胁边界](docs/security-boundaries.md) | 改远端来源、自动填充、宿主安全或桌面安装器 |
