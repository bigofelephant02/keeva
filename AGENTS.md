# Keelune 开发约定

- 第一原则（2026-11-12 用户重申）：Flutter 负责共享 UI、导航与用户交互。Rust 负责跨平台业务规则、状态和持久化，包括最近记录、收藏等应用数据的增删、去重、排序、上限与迁移。平台适配器只提供依赖操作系统的原子能力，例如文件引用、系统授权、窗口、菜单与剪贴板读写。增加第二个平台时只补能力实现，共用同一条产品流程。
- 第一原则的可替换性要求（2026-11-14 用户补充）：将来不用 Flutter 时，只需替换 UI 层及其接口接线，Rust 的业务规则、状态、持久化和业务流程保持复用；将来增加平台时，只需实现并装配该平台的原子能力，不重写产品业务流程。UI 负责呈现、收集输入和转发意图，不拥有业务步骤、权限、重试或失败收尾的决策。代码审查必须沿完整调用链回答“换 UI 是否要重写业务”和“加平台是否要复制流程”，不能仅以使用了 Rust API 作为符合第一原则的证据。具体边界见下方架构原则。平台原子能力的判定条件、调用方向（效果指令）、能力清单、禁用词与完成标准以 `.trellis/spec/guides/architecture-boundaries.md` 为准，代码审查以其为依据。
- 项目开发先看三个入口：[架构原则](.trellis/spec/guides/architecture-boundaries.md)、[UI 标准](.trellis/spec/keeplune_ui/frontend/ui-standard.md)、[变更门禁](.trellis/spec/guides/change-gates.md)。按本次改动取用相关章节。V1 产品范围以 [V1 规格](.trellis/spec/product/v1.md) 为准。
- 修改业务流程时，按变更门禁注明 Rust 决定点和对应的失败或撤销证据。审查以本次提交实际影响的调用链为范围。
- 2026-11-14 用户要求删除任务进度文档。跨会话接手依据当前用户要求、上述三个规则入口及相关 Git 改动；不创建或维护任务表、进度日志、当前交接、迁移状态表及其归档副本。实现与验证结果写入提交说明和本轮交付说明，独立技术验证证据按需保留。
- 架构统一先逐项核对最新产品范围。用户明确删除或暂不做的功能，即使已有实现，也要移除所有入口及专用 Flutter、Rust、平台适配、通道、绑定和过时测试。共用代码仅在仍有保留功能调用时保留，不能只藏按钮，也不能把旧功能迁到新架构。
- 只使用合成数据库和合成凭据验证，不读取真实用户密码库，不记录主密码、字段内容、解密模型或完整投影。
- 未经 F2 独立客户端互操作与故障恢复验证，不增加真实用户数据库覆盖写入路径。测试低成本 KDF 只能存在于测试/显式开发 fixture 中。
- ABI 变更同时维护 C header、Swift harness、错误映射和生命周期合同。任何 lock/shutdown 后的在途结果必须服从 epoch/generation 撤销，撤销只由 Rust 判定；平台与 UI 只把 Rust 发出的不透明 token 原样带回，不保存或比较 epoch/generation。
- 用户要求运行常规验证时：`python3 scripts/verify_foundation.py`。中国网络可使用 `KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml'`；代理由进程环境传入，不提交本机地址/凭据。
- Flutter 使用仓库固定版本和 `fvm flutter`。真实扩展、真机运行、独立 KDBX 客户端验证、性能与安全审计分别记录，不能由构建或单元测试代替。
- Flutter 界面设计、实现或验收时使用项目 skill：`.agents/skills/flutter-cross-platform-uiux/SKILL.md`；按任务只读取相关 reference，并以本文件和实际产品决策为准。
- 全产品遵守 `.trellis/spec/guides/interaction-simplification.md`：参考 1Password 的简洁任务流程，应用能安全完成的校验、保存、核对、异常接续和收尾不交给用户管理。正常成功直接完成，失败保留输入/可用内容；仅真实冲突、目标位置、内容损失或系统权限等必要决策才要求选择。不得为内部验收保留工程按钮或恢复四选一，未点击保存的表单不得自动提交。

- 产品界面不得提供测试/示例密码库、测试密码、调试入口、内部诊断面板或工程验收信息（如 Foundation、Rust Core、ABI、epoch、写入资格码）。只展示用户任务、必要的只读状态和可操作的错误说明。自动化测试与合成 fixture 仅存在于内部开发验证，不打包进用户应用，也不通过隐藏开关暴露。

- 构建目录按固定用途复用，不为每次修复新建一份长期保留的 Flutter/Rust 构建副本。验证结束后清理旧隔离工作区的 `build`、`.dart_tool`、`ephemeral` 和废弃二进制；保留库文件、密钥和必要验收记录。普通迭代保留当前增量缓存，不在每次编译前全量 `cargo clean`。Cargo、FRB 生成与 Release 构建由主 Agent 统一排队，避免同目录争锁。

- 平台能力通过接口装配。未实现的能力在接入点标记 TODO，被调用时明确抛错。不要因为能力缺失而切换到另一套实现或伪造成功。

## Git 提交约定

- 每个克隆启用 `git config --local core.hooksPath .githooks`。门禁分层见下方「验证分层」与变更门禁。

- GitHub 远程仓库必须保持私有。后续开发按单个可验证功能或修复小步提交，不把多个无关功能积攒为大提交。
- 每个独立改动完成后提交；验证按下文验证分层执行，提交说明写清行为变化，未完成的阶段必须如实标注。用户已授权将完成的提交推送到其私有 origin，无须重复询问。
- 不提交真实密码库、密钥文件、真实凭据、签名私钥、环境秘密、构建产物或本机缓存。合成验证代码仅在内部开发范围，不进入用户应用。

- 用户可运行产物只交付名为 Keelune 的 Release 应用；独立自动化应用、测试 helper 和开发说明不得作为用户软件交付。禁止在产品文案中加入测试流程、验收说明或内部实现提示。
- 用户机器上只保留一个最新正式 Keelune 应用，安装位置为用户的 `Applications/Keelune.app`。独立验证副本及旧构建的 `.app` 用完后须正常退出、注销应用注册并移入废纸篓，不能长期累积在 Spotlight／启动台中。清理只针对应用包，不删除密码库、密钥或应用数据容器；更新正在运行的正式应用时先保护未保存内容，不强制退出。

- 应用更新频率：用户最新决定不再每个任务自动覆盖正式应用；仅在用户要求更新或阶段成果需要用户体验时安排更新。开发验证不等于自动安装。

- 交互简化（2026-11-01用户明确要求）：能由应用安全判断和完成的步骤自动处理，不交给用户控制。禁止为同一个保存目标连续要求选择文件再重复选择其目录；保存/恢复只询问必要的目标或冲突决策，平台授权问题由内部能力设计解决，不能把工程状态机变成用户操作清单。

- 2026-11-02 用户明确移除 V1 旁白功能：不再增加 VoiceOver 专用适配、启动预热或朗读验收，不再将其列为发布阻断。系统原生控件自带语义、密码遮蔽、键盘焦点、文本缩放与对比度保留；不通过强制关闭系统辅助功能来实现。此决定替代此前暂缓旁白验收。

## 验证分层（2026-11-25，用户批准，替代 2026-11-02「停止全部主动验证」）

- L0（每次提交自动）：`.githooks/pre-commit` 运行第一原则静态检查及其自测，含 Rust 改动时检查 `cargo fmt`。`.githooks/commit-msg` 要求业务/桥接改动的提交说明写明「Rust 决定点：」与「失败场景：」或「撤销场景：」。
- L1（每个阶段或功能完成时由 AI 主动执行）：`make test`，即原则门禁、Rust 单测、Dart 单测与 FakePlatform 流程测试。L1 通过后再提交推送。
- L2（仅用户要求时）：`make release`、本地 Release 构建、真机 GUI、KDBX 互操作与专项审计。交付说明写明“已实现，待用户验证”，不把 L0/L1 计为用户验收。
- 测试按契约命名和组织：Rust 效果状态机单测为主力，覆盖 epoch/generation 撤销；每条产品流程有一个 FakePlatform 流程测试；平台能力只做原子契约测试；真实窗口与系统对话框列为人工验收项，不假装覆盖。
- 测试与代码脱节时直接删除或重写过时测试，不保留失效测试。
- 不自动安装或覆盖正式应用。

## 当前用户测试方式（2026-11-02）

- 用户验证使用项目本地 Keelune Release，按下方交付规则构建和启动。分别保留本地构建、stdout 和 stderr 日志。除用户再次明确要求，不覆盖正式应用，不代做 GUI 验收；L1 自动测试照常执行。
- 启动本地版前正常退出正在运行的正式版，保护未保存内容，不强退。用户测试期间保留这份本地build应用，测试结束再正常退出/注销/清理，不因一般的隔离包清理规则提前删除正在测试的应用。
- 日志不记录密码、字段值、解密模型、完整投影、书签原文或访问令牌；不将用户测试运行日志提交到仓库。

## UI 开发

- 正式内容界面以 [UI 标准](.trellis/spec/keeplune_ui/frontend/ui-standard.md) 和用户已确认的 [统一 HTML](docs/design/reference/keelune-review.html) 为准。Flutter 设计、实现和验收按上方项目 skill 取用相关材料。
- 2026-11-14 用户废弃独立 Flutter 设计工作台。后续以 `docs/design/reference/keelune-review.html` 为唯一 H5 设计稿，所有页面和组件评审在同一文件维护。`tools/design_gallery`、旧配色实验和旧 HTML 仅作历史材料，不再构建或扩展为并行设计基准。正式产品继续使用 Flutter 原生共享组件实现；H5 演示不进入产品，也不承担真实业务规则。

## 修复交付工作流（2026-11-03，用户明确要求）

- 2026-11-12 用户明确要求每次改动需要其验证时，先编译对应平台的项目本地 Release，构建成功后再交付。构建若需更新正在运行的同一本地应用包，先正常退出并保护未保存内容。
- 2026-11-08 用户明确要求不自动启动到前台或打断其他应用。默认不启动、不抢焦点。用户明确要求启动时再正常接续，不覆盖正式安装。

## 共享控件边界（2026-11-03）

- 产品页面通过 packages/keeplune_ui 的语义/兼容组件创建按钮、输入、菜单、选择、列表、提示和浮层，不直接新增原始 Material 交互控件来逐页调样式。布局原语、路由API、类型合同与原生系统控件不在此限制内。已有业务专用控件组合共享组件，不另写状态反馈。
- 控件的外形、色彩与交互状态以 [UI 标准](.trellis/spec/keeplune_ui/frontend/ui-standard.md) 为准。保留键盘焦点与系统输入语义。

## Trellis 接入

- 按 `.trellis/spec/guides/index.md` 的入口按需读取项目规范。本文件和现有规范仍是正式约定。
- Trellis 任务接续遵守上面的开发节奏和文档约定。工具模板的默认流程不改变提交门禁、主动验证、任务归档或会话日志的项目要求。
- 更新 Trellis 时核对 `.githooks/` 门禁未被覆盖。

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
