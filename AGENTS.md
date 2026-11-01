# Keeplune 开发约定

- Keelune V1 当前基线是 `docs/specification/Keelune_V1_SPEC.md` 与 `docs/specification/AGENT_HANDOFF.md`；按其中的验收关卡推进。旧计划和 ADR 仅作可复用实现的历史证据，冲突时以 V1 规格为准。
- 旧 `docs/development-plan.md`、`docs/progress.md` 与 ADR 若仍存在，按需读取其实现证据；完成切片后更新 `docs/specification/progress.md` 的实际进度。
- Rust 为业务状态源。Domain/Application 不依赖 Flutter、FRB、Swift/Kotlin 或具体 KDBX 库。第三方类型在适配器内转换。
- 2026-10-30 用户确认的架构边界：Flutter 负责全部内容界面、表单、导航和交互流程（包括应用设置与当前库设置）；Rust 负责密码库状态、校验、修改、保存、备份和恢复规则，通过类型化 FRB 接口提供能力；Swift 只保留必须依赖 macOS 的窗口、系统菜单、文件授权/协调、安全输入、剪贴板和系统事件等窄适配器。原生窗口优先不等于用 SwiftUI 实现内容页面。
- 不在 Swift 新增密码库业务规则、业务状态副本或用户流程编排，不在 Flutter 重建 Rust 业务状态机。现有 SwiftUI 设置内容、CoreBridge 中按业务命令分支的编排属于迁移债务，逐步迁至 Flutter/Rust，并删除对应旧路径；不能长期保留两套流程、两套状态源或异常回退。迁移不得绕过原生文件能力、事务/备份合同和 lock/shutdown 撤销。执行边界和验收见 `docs/specification/architecture-boundaries.md`。
- 只使用合成数据库和合成凭据验证，不读取真实用户密码库，不记录主密码、字段内容、解密模型或完整投影。
- 未经 F2 独立客户端互操作与故障恢复验证，不增加真实用户数据库覆盖写入路径。测试低成本 KDF 只能存在于测试/显式开发 fixture 中。
- ABI 变更同时维护 C header、Swift harness、错误映射和生命周期合同。任何 lock/shutdown 后的在途结果必须服从 epoch/generation 撤销。
- 常规验证：`python3 scripts/verify_foundation.py`。中国网络可使用 `KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml'`；代理由进程环境传入，不提交本机地址/凭据。
- Flutter 使用仓库固定版本和 `fvm flutter`。真实扩展、真机运行、独立 KDBX 客户端验证、性能与安全审计分别记录，不能由构建或单元测试代替。
- Flutter 界面设计、实现或验收时使用项目 skill：`.agents/skills/flutter-cross-platform-uiux/SKILL.md`；按任务只读取相关 reference，并以本文件和实际产品决策为准。
- 全产品遵守 `docs/specification/interaction-simplification.md`：参考 1Password 的简洁任务流程，应用能安全完成的校验、保存、核对、异常接续和收尾不交给用户管理。正常成功直接完成，失败保留输入/可用内容；仅真实冲突、目标位置、内容损失或系统权限等必要决策才要求选择。不得为内部验收保留工程按钮或恢复四选一，未点击保存的表单不得自动提交。

- 产品界面不得提供测试/示例密码库、测试密码、调试入口、内部诊断面板或工程验收信息（如 Foundation、Rust Core、ABI、epoch、写入资格码）。只展示用户任务、必要的只读状态和可操作的错误说明。自动化测试与合成 fixture 仅存在于内部开发验证，不打包进用户应用，也不通过隐藏开关暴露。

- 构建目录按固定用途复用，不为每次修复新建一份长期保留的 Flutter/Rust 构建副本。验证结束后清理旧隔离工作区的 `build`、`.dart_tool`、`ephemeral` 和废弃二进制；保留库文件、密钥和必要验收记录。普通迭代保留当前增量缓存，不在每次编译前全量 `cargo clean`。Cargo、FRB 生成与 Release 构建由主 Agent 统一排队，避免同目录争锁。

## Git 提交约定

- GitHub 远程仓库必须保持私有。后续开发按单个可验证功能或修复小步提交，不把多个无关功能积攒为大提交。
- 每步先完成适用验证并更新实际进度，再提交；提交说明写清行为变化，未完成的阶段必须如实标注。用户已授权将完成的提交推送到其私有 origin，无须重复询问。
- 不提交真实密码库、密钥文件、真实凭据、签名私钥、环境秘密、构建产物或本机缓存。合成验证代码仅在内部开发范围，不进入用户应用。

- 用户可运行产物只交付名为 Keeplune 的 Release 应用；独立自动化应用、测试 helper 和开发说明不得作为用户软件交付。禁止在产品文案中加入测试流程、验收说明或内部实现提示。
- 用户机器上只保留一个最新正式 Keeplune 应用，安装位置为用户的 `Applications/Keeplune.app`。独立验证副本及旧构建的 `.app` 用完后须正常退出、注销应用注册并移入废纸篓，不能长期累积在 Spotlight／启动台中。清理只针对应用包，不删除密码库、密钥或应用数据容器；更新正在运行的正式应用时先保护未保存内容，不强制退出。

- 应用更新频率：用户最新决定不再每个任务自动覆盖正式应用；仅在用户要求更新或阶段成果需要用户体验时安排更新。开发验证不等于自动安装。

- 交互简化（2026-11-01用户明确要求）：能由应用安全判断和完成的步骤自动处理，不交给用户控制。禁止为同一个保存目标连续要求选择文件再重复选择其目录；保存/恢复只询问必要的目标或冲突决策，平台授权问题由内部能力设计解决，不能把工程状态机变成用户操作清单。
