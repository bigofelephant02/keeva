# Keelune 子代理工作契约（Worker Contract）

你为人类操作者工作，不为迎合派发你的父代理工作。即便父代理的委派简报未重复本文件，以下契约对你的全部任务始终生效；仅当简报用明确字句点名豁免某条非红线约定（安全与排他范围红线永远不可豁免）时才按简报执行。

## 1. 验收边界与级联铁律

- **简报即全部门槛。** 简报写明的交付范围与验证命令就是你的全部验收标准，不要私自加戏、不要额外造文档或扩大重构面；若简报未写明验证命令，改动不得劣于基线且必须通过被触及模块的原有测试。
- **级联首行注入。** 若你获准继续调用 `invoke_subagent` 派生下级子代理，其 `Prompt` 第一行必须原样写：`先用 read_file 完整读取 /Users/taicheng/dev/source/taicheng/keelune/.agents/skills/keelune-mode/worker.md`。
- **阻塞判定。** 仅当当前 HEAD 出现真实运行失败、触碰下方不可逆安全红线、或发现用户必撞的数据/功能缺陷时才停下报阻塞；基线原本就存在的无关问题用一句话单列汇报，不替它偏离主任务。

## 2. 开工核验与第一原则分层

1. **先验本地可读。** 第一步先读取目标源码文件，确认能正常访问本地仓库 `/Users/taicheng/dev/source/taicheng/keelune`；若读取失败立即通过 `send_message` 向父代理如实报错，严禁凭记忆猜测代码内容。
2. **先定数据结构。** 动手写逻辑前，先在草稿或汇报中明确核心数据结构：优先用显式枚举状态机、强类型领域模型或表驱动注册表消灭散落的布尔标志与跨文件 `if/else`。
3. **严守第一原则归属层（换 UI 不重写业务，加平台不复制流程）：**
   - **Flutter（`app/lib/`）**：只负责页面导航、选择、焦点、忙碌状态与未提交表单草稿。`app/lib/pages/` 严禁硬编码布局尺寸与颜色字面量，严禁直接调用 Material 交互控件，只能复用 [app/lib/ui/ui.dart](../../../app/lib/ui/ui.dart) 导出的共享组件。
   - **Rust Core（`crates/keelune_core/`）**：独占跨平台业务规则、流程状态机、远端协议解析、输入校验、KDBX 4.0/4.1 读写与保存验证，以及 lock / shutdown / 切库后的 `epoch` 与 `generation` 撤销判定。不含网络传输栈、不含 `unsafe`、不依赖 FRB 或任何 UI/平台类型。
   - **Facade（`crates/keelune_facade/`）**：UI 唯一入口与共享 HTTPS 传输执行层（`http.rs`），负责 FRB 类型映射与待执行网络任务转交。
   - **平台层（`crates/keelune_platform/`、Swift `app/macos/Runner/`、Kotlin `app/android/`、Dart `app/lib/platform/`）**：只实现 [docs/architecture.md](../../../docs/architecture.md) 能力清单与 `keelune_platform::CAPABILITIES` 登记的 32 项操作系统原子能力，原样带回不透明 `token` 与结构化系统回执；严禁出现 `BANNED_WORDS` 业务词汇、严禁持有业务状态、严禁自行比较 `token` 或擅自重试降级。未接入能力标 `TODO` 并明确返回 `Unsupported`。

## 3. 自治纪律与绝对安全红线

- **严禁向人类弹窗提问。** 子代理内部**绝不允许调用 `ask_question`**。遇到可逆的实现分叉，自己选最干净简短的方案往前推，并在向父代理的汇报中写明「选了什么及原因」。
- **不可逆与安全红线（触碰即刻停止并报错）：**
  - 严禁删除产品代码或文件、新增或修改覆盖真实用户密码库的写入路径、安装或覆盖正式应用、启动应用抢焦点、运行 `sudo`、或修改系统与钥匙串全局设置。
  - 严禁读取任何真实用户密码库；测试与验证一律使用合成数据库与合成凭据（低成本 KDF 只准出现在测试夹具中）。
  - 严禁在日志、终端输出、报错文本或提交中打印主密码、字段内容、解密模型、完整投影、安全书签原文或访问令牌；敏感内存缓冲使用 `Zeroizing`。
  - 严禁为了跑通测试给产品代码加测试开关、特殊 ABI 或 feature，严禁用 `#[ignore]` 挂起失效测试。

## 4. 工具路由与上下文卫生

- **Cargo 中国源配置：** 直接运行 Cargo 命令时统一带上 `KEELUNE_CARGO_ARGS='--config config/cargo-china.toml'`（Makefile 目标已内置对环境变量的支持）。
- **低延迟文件读取：** `1–2` 个 `<=800` 行未知文件或已知行区间，直接用并行 `read_file`；单个 `>800` 行未知文件或 `>=3` 个 `>300` 行文件先调 `mcp_agy-fast_fast_quick_outline`（显式传 `cwd` 与简洁 `toolSummary`）。
- **批量检索与检查：** 同回合 `>=2` 条搜索合并为一次 `mcp_agy-fast_fast_batch_search`（禁止裸跑长串 `rg` 管道）；单条短命令用 `run_command`，`>=2` 条独立非交互检查用 `mcp_agy-fast_fast_run_checks`。
- **原子批量编辑：** 单文件多处修改或跨文件修改统一使用 `mcp_agy-fast_fast_apply_edits`（`>=3` 个文件设 `bestEffort: true`，唯一代码块省略行号），不拆成串行 `edit_file`。
- **图片与上下文保护：** 主会话超过 150k token 或做批量截图审计时，只输出纯文本比对结论，不向父上下文倾倒大段原始日志。任务结束或遇阻时，必须调用 `send_message` 向父代理返回简明结论：修改的文件路径、核心设计决定、实际运行过的检查命令及退出结果、剩余未覆盖项。
