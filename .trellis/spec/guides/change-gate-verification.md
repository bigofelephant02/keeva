# 第一原则专项核查

按 [变更门禁](change-gates.md) 和本轮授权选取验证。

## 全量复查与源码边界

- 审查固定 Git 提交。从 V1 功能和正式入口列出共享 Flutter、Rust 与平台实现，逐项核对成功、失败、取消、重试、锁定或会话切换后回执。再从原生注册的通道、系统事件和 FFI 入口反查调用者，确认没有绕过正式流程的旧入口。证据使用代码位置。未覆盖的场景和平台缺口明确写出。
- `python3 scripts/check_first_principle.py` 已接入 Foundation 验证和 macOS 构建入口，检查 Core manifest 的跨层依赖、Core 直接调用 OS 接口、Flutter 及共享组件绕过平台接口的原生通道与 I/O 导入。给 Application 加 `vault_kdbx` 依赖、在业务页创建 `MethodChannel` 都是应拒绝的改动。此检查不判断跨层调用承载的语义。修改流程时仍要核对实际分支。当前未配置为 GitHub 合并必需检查。

- 选库和创建路径使用 Rust 的协调入口。源码门禁拒绝 Flutter 从低层接口自行建主机、接管来源或推进创建，也拒绝 macOS 绕过 Rust 撤销回执直接调用全量锁定接口。生成绑定和独立 ABI 测试可以覆盖低层接口。新增同类工作流时优先删除正式路径不再需要的低层桥接入口。

- 授权作用域由 Rust 协调器发起和回收。Flutter 可调用共享授权流程和转发平台回执，低层授权、确认和撤销 API 留给 Rust 与独立验证。
- 工作区通过 Rust 修改准备入口获取版本和授权结果。正式 Dart 源码不直接调生成的 FRB 对象，也不把底层授权接口接成另一条流程。Domain 和 Application 的 Cargo 依赖不能直接接入操作系统 SDK。
- 原生字面入口按平台在 [能力清单](../../../config/first-principle-platform-ports.toml) 登记。源码门禁检查新增入口和孤立登记。接入新能力时，把入口归入相应系统能力，沿正式调用者确认 Rust 的业务决定点。动态事件和编译条件继续按 [源码审计证据](../../../docs/specification/first-principle-source-audit.md) 的入口逆查。
- 全量复查时可用 `python3 scripts/check_first_principle.py --inventory` 枚举原生通道、事件和 JNI 候选，用 `--rust-inventory` 反查 FRB 和 C 入口。动态注册、生命周期事件和失败分支继续从源码追踪。清单用于缩小漏查范围，不能证明业务链覆盖。
- [V1 回归清单](../../../config/first-principle-regressions.toml) 固定 17 组基线。每组登记失败、取消、迟到回执和撤销失败后重试的用例。没有待撤销副作用时，写明重试不适用的原因。独立的新产品入口可以新增分组，原基线照常验证。
- `python3 scripts/verify_first_principle_regressions.py` 运行其中精确指定的 Rust 和 Flutter 回归，并逐组报告。缺失或跳过的适用用例会使门禁失败。清单中的 macOS 和 Windows 专用用例只在对应主机执行，其他主机显示待运行。Windows 文件事务的发布证据必须来自 Windows。macOS 的合成快解与恢复回归、Foundation 的 Chrome ABI 验证以及真实 Chrome 扩展验收分别提供不同的证据。先按项目常规方式准备 Flutter 依赖。Foundation 通过下方完整入口同时执行清单检查和行为门禁，行为门禁也可独立运行。

### 按需执行的机械检查

准备仓库固定 Rust 工具链、FVM，并在 `apps/desktop` 执行 `fvm flutter pub get --enforce-lockfile` 后，运行 `python3 scripts/verify_first_principle.py`。入口检查源码边界和回归清单，运行源码检查、回归验证、提交钩子及完整入口的自测，然后运行当前主机适用的行为回归。提交钩子自测使用固定审查回执。任一阶段失败立即退出。Foundation 也调用此入口，因此同样需要先准备 Flutter 依赖。单独使用回归脚本的 `--check` 仅检查清单。

## 新增自动检查

新增自动门禁时，应给出正反例，确认合法改动通过、故意违反约定的改动失败，再记录运行位置和是否为合并必需检查。不能把一条文档要求或成功的脚本退出等同于已经建立防回退能力。引入工作流工具也需沿用上述三个权威入口，避免形成另一份规则来源。
