# Keelune 开发约定

Keelune 是 macOS 优先的 KeePass（KDBX 4.0/4.1）密码库客户端。Rust workspace（`crates/`，Rust 1.92）承载业务：`keelune_core` 规则与会话，`keelune_facade` 是 UI 唯一入口（FRB 绑定），`keelune_platform` 原子能力清单。Flutter 桌面端（`app`，`fenv exec flutter`，基于 `material_ui`）只做 UI；Swift（`app/macos/Runner`）只提供 macOS 原子能力。部署目标 macOS 15.0（仅 Apple 芯片）。

## 命令

每次提交、迭代、功能完成、构建和 GUI 验收各跑什么，见 [测试规则「4. 门禁」](docs/testing.md#4-门禁)。

中国网络：`KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml'`。

Agent 工具安全与编辑后检查见 [.agents/hooks.json](.agents/hooks.json)。Hook 只检查机械规则，不代替第一原则审查。
架构机械门禁运行 `make check-arch`，已纳入 `make check`。

## 第一原则：先定归属层，再改代码

- Flutter：导航、选择、焦点、忙碌状态、未提交输入。Rust：业务规则、状态机、校验、持久化、epoch/generation 撤销。平台：只做 [能力清单](docs/architecture.md) 里的原子操作。
- 替换消费者测试：换掉当前 UI 或加一个平台后这段代码仍然需要，它就不属于 UI 或平台，应放进 Rust。
- 换 UI 不重写业务，加平台不复制流程。审查沿完整调用链回答这两点，“用了 Rust API” 不算证据。
- 新增平台能力：先改 [架构边界](docs/architecture.md) 能力清单，再改代码。更新[平台合约测试](crates/keelune_platform/tests/contract.rs)。测试双向核对 Swift、Dart 端口与能力清单。
- 用户删除或暂不做的功能，连同入口、专用代码、绑定、清单条目和测试一起删除。
- 缺失的平台能力在接入点标 TODO 并明确报错，不切换实现、不伪造成功。

## 边界

**总是**
- 只用合成数据库和合成凭据；低成本 KDF 只在测试 fixture 中。
- lock/shutdown 后的在途结果由 Rust 按 epoch/generation 判定撤销；平台与 UI 只原样带回不透明 token，不比较。
- 汇报时只陈述实际跑过的检查，失败先看报错。

**先问用户**
- 删除产品代码或文件、sudo、修改系统设置。
- 新增或改变会覆盖真实用户数据库的写入路径（还需独立客户端互操作与故障恢复验证）。
- 安装或覆盖正式应用、启动应用抢焦点。

**绝不**
- 读取真实密码库；在日志、测试输出或提交里记录主密码、字段内容、解密模型或完整投影。
- 提交密码库、密钥、凭据、签名私钥、环境秘密、构建产物、本机缓存或代理地址。
- 为了让测试能跑给产品加开关、ABI 或 feature；用 `#[ignore]` 长期挂起失效测试。

## 检查通过不代表什么

| 通过了 | 不能据此声称 |
| --- | --- |
| `make test` | 真实 macOS 平台实现、系统对话框、沙箱授权、Keychain、Touch ID 正确 |
| 平台清单一致性测试 | 能力实现里没有业务判断；字符串拼接分发的方法都已登记 |
| `make build-macos` | Release、签名可用；真实窗口交互正确 |
| `flutter analyze` | UI 符合统一 H5；交互可用 |

要声称右列成立，必须做人工验收或本地 Release，并把实际执行写进交付说明。

## 沟通

与用户的全部对话遵循 ASD-STE100（简化技术英语）的写作规则；用户用中文时，用中文套用同样的规则：

- 一句只说一件事。说明句不超过 25 字，操作步骤不超过 20 字。
- 用主动语态，写清谁做什么。操作用祈使句：「运行 `make test`」。
- 一个词只表示一个意思，同一事物始终用同一个词。术语首次出现时说明。
- 不用比喻、口语、缩写和含糊词（「大概」「一些」「应该没问题」）。不确定时直接说「我不确定」。
- 先给结论，再给原因。步骤用编号列表，一步一个动作。
- 警告和需要用户决定的事项单独成行，放在相关步骤之前。
- 向用户提问一律用问答卡（`ask_user_question`）。一题一个决定，给出选项，推荐项放第一个并标「(Recommended)」。互不依赖的问题放进同一张卡。
- 命令、路径、标识符保持原样。

## Bug

先复现报告的流程，定位到第一个被违反的契约或错误的状态转移，在它所属的层修；补一个针对根因的回归测试，并重跑原流程。不为特定数据特判、不压制症状、不放宽校验或上限来让复现通过。

## 并行

- 为提高效率，默认多开子代理：任务含两块以上互不依赖的工作（如 Rust 业务、Flutter 页面、截图对照）时，同时启动多个子代理，而不是串行自己做。
- 互不依赖的工作拆给多个子代理并行做。每个子代理只改自己负责的文件或目录，写明接口约定。
- 主代理负责集成：审查最终 diff，运行 `make check` 和 `make test`，然后提交。
- 子代理先确认能读到本地仓库再开工；读不到就立即报告，不猜测内容。

## Git

- 一个可验证的改动一个提交；说明写清行为变化、实际执行的检查、剩余缺口。不另建任务表或进度日志。用户要求的交接文档放在 `handoff/`，可入库。
- 远程仓库保持私有；完成的提交可直接推送到 origin。

## Agent skills

### Issue tracker

Issue 和规格放在 GitHub Issues（`iamdennisme/keelune`），用 `gh` 操作。见 `docs/agents/issue-tracker.md`。

### Triage labels

使用 5 个默认 triage 标签：`needs-triage`、`needs-info`、`ready-for-agent`、`ready-for-human`、`wontfix`。见 `docs/agents/triage-labels.md`。

### Domain docs

单上下文：根目录一个 `GLOSSARY.md`，ADR 放在 `docs/adr/`。见 `docs/agents/domain.md`。

## 文档（按需读）

| 文档 | 什么时候读 |
| --- | --- |
| [架构边界](docs/architecture.md) | 改桥接、平台层、能力清单 |
| [测试规则](docs/testing.md) | 新增测试或门禁、本地 Release |
| [产品清单](docs/product.md) | 改产品行为、范围或功能状态 |
| [交互简化](docs/ui.md#任务流程简化) | 设计任务流程、保存与恢复 |
| [UI 标准](docs/ui.md) + [统一 H5](design/keelune-review.html) | 改界面；同时用项目 skill `flutter-cross-platform-uiux` |
| [规范索引](docs/README.md) | 各包的 `README.md` 入口与按改动范围的审查要点 |
