# Keeva 开发约定

Keeva 是跨平台 KeePass（KDBX 4.0/4.1）密码库客户端，支持 macOS 15.0+（仅 Apple 芯片）、Android 14+（`arm64-v8a`）与 Chrome 自动填充扩展（`extensions/chrome`）。Rust workspace（`crates/`，Rust 1.92）承载全部业务：`keeva_core` 负责业务规则、协议与会话状态机，`keeva_facade` 是唯一 UI 门面与共享 HTTPS 传输层（FRB 绑定），`keeva_platform` 定义平台原子能力契约。Flutter（`app/`，`fenv exec flutter`，基于 `material_ui`）只做 UI；Swift（`app/macos/Runner`）与 Kotlin（`app/android`）只提供平台原子能力。

## 工作流与命令

- 复杂任务由 `SessionStart` 钩子路由至 [keeva-mode](.agents/skills/keeva-mode/SKILL.md)；子代理开工前先读 [worker.md](.agents/skills/keeva-mode/worker.md)。
- GitHub Issues 保存需求、依赖与验收记录。接手 Issue 或在 T3 Code 编排开发时，主代理先读 [Issue 与模型编排](.agents/skills/keeva-mode/orchestrator.md)。T3 中由 Neon 设计和验收，GPT-6.1 Sol（`any-gemini/gpt-6.1-sol`）实现。
- 各阶段门禁与构建命令见 [测试规则](docs/testing.md)。中国网络设置 `KEEVA_CARGO_ARGS='--config config/cargo-china.toml'`。

## 第一原则：先定归属层，再改代码

- Flutter 只管导航、选择、焦点、忙碌状态与未提交输入；Rust 独占业务规则、状态机、校验、持久化与 epoch/generation 撤销；平台只执行 [架构边界](docs/architecture.md) 登记的原子操作。
- 替换消费者测试：换掉当前 UI 或新增一个平台后仍需要的代码，不属于 UI 或平台，必须放进 Rust。
- 沿完整调用链审查「换 UI 不重写业务，加平台不复制流程」；调用了 Rust API 不算证据。
- 新增平台能力先改 [架构边界](docs/architecture.md) 能力清单，再更新 [contract.rs](crates/keeva_platform/tests/contract.rs) 与代码，双向核对清单、Dart、Swift、Kotlin 四端。
- 退役或删除的功能连同页面入口、绑定、能力清单与测试同批删净；缺失能力在接入点标 TODO 并明确报错，不伪造成功。

## 规则 → 强制执行位置

| 机械规则 | 强制执行器 |
| --- | --- |
| 禁 Rust 调试打印（`dbg!` / `println!` / `eprintln!`）与裸 `unsafe` 操作 | [Cargo.toml](Cargo.toml) workspace / crate clippy lints（`make check-rust`） |
| 禁 Dart 控制台打印（`avoid_print`）与静态分析告警 | [app/analysis_options.yaml](app/analysis_options.yaml)（`make check-desktop`） |
| 页面/组件通道边界、依赖方向、五端禁跳过测试、禁私接 HTTP、文档断链 | [tools/check_arch.py](tools/check_arch.py)（`make check-arch`） |
| 禁手写尺寸/固定字重/硬编码颜色与透明度/直接用 Material 控件/直引 `ui/src/` | [tools/check_ui.py](tools/check_ui.py)（`make check-ui`） |
| 设计令牌与 Flutter / H5 生成产物同步 | [tools/gen_tokens.py](tools/gen_tokens.py) `--check`（`make check-tokens`） |
| 四端平台原子能力名称与平台层禁用词双向核对 | [contract.rs](crates/keeva_platform/tests/contract.rs)（`make test-rust`） |
| 真库与秘密访问/提交拦截、高风险命令 `force_ask`、编辑后即查与回合收尾复核 | [.agents/hooks.json](.agents/hooks.json) |

## 边界

- **总是**：只用合成数据库与合成凭据，低成本 KDF 只放测试 fixture；lock/shutdown 后的在途结果由 Rust 按 epoch/generation 撤销，平台与 UI 只原样带回不透明 token；只汇报实际跑过的检查，失败先看报错。
- **先问用户**：删除产品代码或文件、`sudo`、修改系统或钥匙串设置；新增或修改会覆盖真实用户数据库的写入路径（须补独立客户端互操作与故障恢复验证）；安装或覆盖正式应用、启动应用抢焦点。
- **绝不**：读取真实密码库；在日志、测试输出或提交中记录主密码、字段值、解密模型、完整投影或访问令牌；提交密码库、密钥、签名私钥、环境秘密、构建产物或本机缓存；为测试给产品加开关、ABI 或 feature。

## 检查通过不代表什么

| 通过了 | 不能据此声称 |
| --- | --- |
| `make test` | 原生平台适配器、系统文件面板、沙箱授权、Keychain/Keystore、生物识别或真实网络可用 |
| `make test-swift` / `make test-android` | 真实应用窗口、系统自动填充弹窗、沙箱权限或系统生物识别交互正确 |
| `make test-extension` | 真实 Chrome 加载扩展、签名 PKG 系统级 Native Messaging 主机端到端联通 |
| `make build-macos` / `make build-android` | Release 正式签名与公证有效、真机窗口或系统服务交互正确 |
| `flutter analyze` / `make check-ui` | 视觉对齐统一 H5、真实设备布局与交互可用 |

要声称右列成立，必须执行人工验收或本地 Release 验证，并将实际结果写进交付说明。

## 沟通

对话遵循 ASD-STE100 规则：

- 一句只说一件事。说明句不超过 25 字，操作步骤不超过 20 字。
- 用主动语态写清谁做什么。操作步骤用祈使句，例如「运行 `make test`」。
- 一词一义，术语首次出现时说明。不用比喻、口语、破折号连接或含糊词。不确定时直说「我不确定」。
- 先给结论，再给原因。警告和待用户决定的事项单独成行，放在步骤之前。命令、路径、标识符保持原样。
- 向用户提问一律使用问答卡（`ask_question`）：一题一个决定，推荐项放首位并标 `(Recommended)`，互不依赖的问题合并同卡。
- 反讨好与止损：「不值得做」是合法结论，遇到高成本或错层需求直接指出；同一门禁连续两次修复失败时立即停下，先验证前提假设，不盲目改第三次。

## Bug

先复现流程，定位首个被违反的契约或错误状态转移，在所属层修复并补根因回归测试；不为特定数据特判、不压制症状、不放宽校验。

## 并行与 Git

- **并行**：独立任务默认并行。按目录划清写入范围。简报首行要求先读 [worker.md](.agents/skills/keeva-mode/worker.md) 并确认仓库可读。按 [子代理纪律](.agents/skills/keeva-mode/SKILL.md#子代理纪律) 隔离并行写入。主代理统一审查 diff，运行 `make check` 与 `make test`。
- **Git**：一个可验证改动一个提交，写清行为变化、实际检查与剩余缺口，不另建进度日志；用户要求的交接文档放 `handoff/`；完成的提交可直接推送到私有 `origin`。

## 按需文档

| 文档 | 何时阅读 |
| --- | --- |
| [架构边界](docs/architecture.md) | 改桥接、平台层、传输边界或原子能力清单 |
| [测试规则](docs/testing.md) | 新增测试、运行全部 30 个 Makefile 目标或打本地 Release 包 |
| [产品清单](docs/product.md) | 改产品范围、功能状态或读写不变量 |
| [UI 标准](docs/ui.md)、[统一 H5](design/keeva-review.html)、[ui-parity.md](.agents/skills/keeva-mode/playbooks/ui-parity.md) | 改页面、共享组件、任务流程简化或响应式排版 |
| [规范索引](docs/README.md) | 按改动范围查阅功能设计与审查要点 |
