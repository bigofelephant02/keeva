# 第一原则源码审计证据

> 本文记录所列提交或发布候选的当时状态。现行项目规则见 [文档入口](../../README.md)。

全量复核基线为 `e0e285a804e712a8ce2ce4e239d630e7a109a14b`。后续专项复核使用各自注明的提交。逐项对照以下 17 组正式功能与原生入口，沿 Flutter、Rust 和平台能力追踪成功、失败、取消与迟到回执。边界判据见 [第一原则](../../specification/architecture-boundaries.md)，功能范围见 [V1 规格](../../specification/Keelune_V1_SPEC.md)。这里记录正式代码的可复核调用点和没有接通的平台能力。

## 按用户任务正向追踪

| 正式入口 | Rust 决策点 | 错误、取消与撤销路径 |
| --- | --- | --- |
| 启动、打开、最近打开、移除记录 | [界面接线](../../../apps/desktop/lib/application/vault_open_flow.dart) 调用 `run_recent_startup`、`run_selected_source_handoff`、`reload_selected_source`。 [最近库索引](../../../crates/vault_native/src/recent_vaults.rs) 持有去重、排序、上限、迁移及文件引用退役。 [文档来源](../../../crates/vault_native/src/document_source_handoff.rs) 持有候选主机。 [macOS 选库票据](../../../crates/vault_native/src/scoped_source_handoff.rs) 绑定候选、所选文件和原主机。 | 取消返回空候选。失效候选及不同身份的重开结果按精确引用撤销。持久化失败后重试原引用的清理。Windows 断点重开进入 [Rust 恢复入口](../../../crates/vault_native/src/document_entry.rs)，只有完成第一步改名的证据才能恢复缺失文件。 |
| 新建密码库 | [表单接线](../../../apps/desktop/lib/application/vault_creation_form_session.dart) 进入 [Rust FormOwner](../../../crates/vault_native/src/creation_flow.rs)。Rust 分配目标主机、检查申请回执、选择新建或核对，并交接打开结果。 | 关闭表单同步撤销所属主机。原生授权结果迟到时按原票据释放。冲突、发布不确定和已创建未打开有各自结果。Android 新建目标能力缺失。 |
| 普通解锁、恢复解锁及写入授权 | [WindowSessionController](../../../apps/desktop/lib/application/window_session.dart) 提供视图及能力回调。[认证协调器](../../../crates/vault_native/src/unlock_handoff.rs) 按源版本刷新和准备认证、决定恢复路线、核验回执和接管写入授权。 | 恢复保存、冲突提示和界面初始化完成后，Rust 再核对当前操作。取消、迟到或撤销失败都经原回执的 [撤销入口](../../../crates/vault_native/src/unlock_retirement.rs) 处理。恢复后的普通初始化错误保留仍有效的工作区。Windows 已接线的文件作用域及 Android 的只读恢复查询分别由能力装配提供。 |
| 快速解锁配置、验证、撤销 | [快速解锁桥接](../../../apps/desktop/lib/bridge/quick_unlock.dart)、[Rust 认证路由和票据](../../../crates/vault_native/src/typed_quick.rs)、[Rust 登记日志](../../../crates/vault_application/src/quick_unlock/journal.rs)。macOS 借用 [系统认证及钥匙串](../../../native/apple/BiometricKeyStore.swift)。 | 生物识别取消、登记失效或文件变更进入 Rust 取消和清理，旧票据无效。Windows PIN、Android 指纹能力缺失。 |
| 锁定、空闲、关闭窗口、退出 | [窗口会话](../../../apps/desktop/lib/application/window_session.dart) 转发活动和窗口事件，Rust 管空闲时限、同一会话探测、保存冲突退出及锁定结果。系统锁定由已装配的平台能力调用 [CoreHost](../../../crates/vault_application/src/lib.rs) 的锁定入口。 | 锁定和退役撤销在途 epoch。拒绝退出时保留窗口。macOS 的完整文件撤销失败由 Rust 保留原主机与引用，后续精确重试。 |
| 列表、搜索、排序、分页与分组树 | [列表控制器](../../../apps/desktop/lib/application/workspace_entry_query.dart)、[分组控制器](../../../apps/desktop/lib/application/workspace_group_list.dart) 进入 Rust 的 `query_entry_page`、`query_workspace_groups`。[条目查询](../../../crates/vault_application/src/workspace_entries.rs) 过滤、排序和分组，[分组投影](../../../crates/vault_native/src/group_projection.rs) 验证页版本。 | 检索改变后的旧投影由 UI 操作代次丢弃。分组页在冲突时由 Rust 从起点读一次，重复冲突或无效页终止。 |
| 条目详情、字段查看和复制、打开网址 | [工作区接口](../../../apps/desktop/lib/application/vault_workspace_access.dart) 调用 Rust 的精确详情与字段读。网址由 [Rust 单次启动票据](../../../crates/vault_native/src/typed_website.rs) 限定到条目及版本。系统只执行剪贴板写入及打开网址。 | 切换详情或锁定后丢弃显示结果，Rust 撤销旧会话读和网址票据。剪贴板所有权与条件清理由平台核对，时限由 Rust 生成。Android 的受保护剪贴板写能力缺失。 |
| 草稿、新建、模板、自定义字段 | [草稿提交](../../../apps/desktop/lib/bridge/entry_workspace.dart) 和 [工作区准入](../../../apps/desktop/lib/application/vault_workspace_access.dart) 进入 Rust 的 `query_clean_session_write_state`、`query_entry_draft`、`run_draft_workspace_commit`。[模板和字段规则](../../../crates/vault_native/src/interaction_policy.rs) 在 Rust。 | 取消丢弃未提交的界面输入。旧会话、脏版本和附件暂存失效会阻断；已接收版本存于 Rust 回执，保存失败时沿原回执接续。 |
| 附件暂存、删除、导出 | [附件草稿](../../../apps/desktop/lib/application/draft_attachments.dart)、[附件导出](../../../apps/desktop/lib/bridge/attachment_export.dart) 委托 Rust 的 [暂存和清理](../../../crates/vault_native/src/attachment_handoff.rs)、导出事务及 [已接收回执](../../../crates/vault_native/src/mutation_flow.rs)。 | 同一所有者的附件接收、删除与关闭由 Rust 排队。迟到的暂存标记按原作用域清理。导出目标授权撤销失败时，Rust 记住原授权，下一次打开写入或导出作用域前重试撤销。导出成功后迟到的回执按不确定处理，已接收附件沿原保存回执接续。 |
| 历史浏览、恢复、删除和结构撤销 | [历史命令](../../../apps/desktop/lib/application/history_mutation.dart)、[结构撤销接线](../../../apps/desktop/lib/bridge/structural_undo.dart) 指向 Rust 的历史及结构命令。[结构记录](../../../crates/vault_application/src/save/structural_history.rs) 持有游标和事务，重试由 [回执协调器](../../../crates/vault_native/src/mutation_flow.rs) 决定。 | 恢复和删除按所见版本。结构撤销准备阶段复用写入准入，用户拒绝授权时停止。已修改但保存失败只重试原版本，保存成功后界面刷新若失败只恢复显示。 |
| 分组、标签、批量操作、回收站 | [工作区命令](../../../apps/desktop/lib/application/vault_workspace_access.dart) 通过 Rust 检查版本、可用目标和移动规则，以整批变更提交。[回收站恢复](../../../crates/vault_application/src/recycle_restore.rs) 决定原位置是否可用和显式恢复目标。 | 取消选择没有提交。无效祖先或目标、版本变化会拒绝。原位置失效由 UI 收集 Rust 要求的替代位置，提交前再核对。危险操作进入共享保存和备份入口。 |
| 安全保存、外部冲突、故障重开 | [保存适配器](../../../apps/desktop/lib/bridge/safe_save.dart)、[Rust 保存协调](../../../crates/vault_native/src/save_handoff.rs)、[Unix 存储](../../../crates/vault_native/src/platform_save_port.rs) 与 [Windows 文件事务原语](../../../crates/vault_storage/src/windows_transaction.rs)。 | Rust 对照已读版本、文件身份和发布证明。失败保留原文件或可恢复证据。外部移走的文件保持缺失，只有事务完成第一步改名的证据才能进入恢复。确认保存后的书签更新失败不会把已完成的写盘变回可直接重试。 |
| 自动备份、备份位置、上次保存接续 | [备份规则](../../../crates/vault_application/src/backup.rs)、[Unix 备份事务](../../../crates/vault_storage/src/backup.rs)、[Windows 备份事务](../../../crates/vault_storage/src/windows_backup.rs)、[备份位置租约](../../../crates/vault_native/src/backup_location.rs) 和 [恢复策略](../../../crates/vault_native/src/unlock_handoff.rs)。 | 两端共用 Application 的日内复用与轮换计划。平台执行索引发布和旧文件删除。必要备份失败阻断保存，活动租约期间拒绝更换位置。恢复要求精确记录，文件外改阻断恢复写入，已保存的旧记录按原证明清理。Windows 自选备份目录已实现源码接线，目录借用和位置确认仍走共享 Rust 流程。 |
| 生成密码与 TOTP | [生成器适配](../../../apps/desktop/lib/bridge/password_generation.dart)、[TOTP 适配](../../../apps/desktop/lib/bridge/totp.dart) 调用 Rust 的生成、URI 校验、验证码与复制有效期计算。 | 生成结果只插入编辑草稿。错误输入不改变原值。验证码复制以精确版本和时间窗为准。平台二维码选择只负责提供图像内容，拖入能力当前在 macOS 接通。 |
| 收藏、浏览位置、分栏宽度、应用设置 | [元数据适配](../../../apps/desktop/lib/platform/rust_workspace_metadata.dart) 和 [设置适配](../../../apps/desktop/lib/platform/preference_storage.dart) 进入 [Rust 元数据](../../../crates/vault_native/src/workspace_metadata.rs)、[分栏宽度](../../../crates/vault_native/src/pane_widths.rs)、[设置持久化与发布回执](../../../crates/vault_native/src/app_preferences.rs)。 | 迁移由 Rust 决定，关闭恢复时不读取旧浏览位置。迟到会话不能发布工作区元数据。外观、剪贴板和原生设置发布失败保留 Rust 的待回执动作。 |
| 当前库设置、更换主密码 | [设置和凭据桥接](../../../apps/desktop/lib/bridge/vault_settings.dart)、[主密码桥接](../../../apps/desktop/lib/bridge/master_password.dart) 调用 Rust 的库设置变更和凭据准备。[准备流程](../../../crates/vault_native/src/save_handoff.rs) 管理已提交版本的保存和复核。 | 脏版本先处理原提交。错版本、取消、撤销、备份或写盘失败都不能提交另一版本。Flutter 收集确认，Rust 持有凭据变更及核对结果。 |
| 原生窗口、菜单、布局及读屏基础语义 | [共享窗口布局](../../../apps/desktop/lib/application/vault_workspace_layout.dart)、[菜单投影](../../../apps/desktop/lib/application/workspace_native_commands.dart)、[平台装配](../../../apps/desktop/lib/platform/composition.dart)。 macOS Swift 将视图给出的状态映射到 AppKit。Windows、Linux 和 Android 接到各自原生窗口。 | 窗口关闭申请走共享会话流程。动态菜单事件来自系统和 Flutter 投影。Windows 自定义窗口位置恢复缺少原生接线。VoiceOver 专用产品功能按 V1 范围移除。 |

### 草稿、回收操作与撤销的源码复核

以下调用链以 `5a553444` 为基线。

- 条目编辑由 [工作区接线](../../../apps/desktop/lib/application/vault_workspace_access.dart) 读取已选条目的版本，再请求 [Rust 草稿投影](../../../crates/vault_native/src/typed_history_reads.rs)。[共享读取](../../../crates/vault_application/src/attachments.rs) 在同一文档版本内返回字段和附件首页，并复用 [条目编辑资格](../../../crates/vault_application/src/lib.rs)。回收站条目的编辑草稿被拒绝，详情入口仍可读取。字段超限或读取期间锁库时整份草稿失效，相关用例在 [合成 KDBX 回归](../../../crates/vault_native/src/typed_history_reads_tests.rs)。
- 回收入口使用 [Rust 回收计划](../../../crates/vault_native/src/api.rs) 决定是否需要选择位置、确认与重新校验目标。[修改协调器](../../../crates/vault_native/src/mutation_flow.rs) 保存已接受版本，写入失败时沿用该回执。提示中的撤销按钮由 `recycle_notice_can_undo` 匹配原会话和已保存版本，执行仍受 [结构历史游标与版本校验](../../../crates/vault_application/src/save/structural_history.rs) 约束。相同动作类型的其他版本不得替代原操作。
- 上述读取、准入、保存回执和撤销匹配由 Rust 提供。Flutter 处理显示、用户选择和取消后的界面收尾。macOS 保存入口的系统授权和文件范围仍经 [CoreBridge](../../../apps/desktop/macos/Runner/CoreBridge.swift) 接入共享协调器。该专项只提供源码证据和具名回归入口。

### 解锁、附件、保存和冲突退出的源码复核

以下调用链以 `0871cb24` 为基线。

- [解锁接线](../../../apps/desktop/lib/bridge/vault_unlock.dart) 把窗口拒收的解锁结果交给 `retire_unlock_result`。[Rust 退役流程](../../../crates/vault_native/src/unlock_retirement.rs) 按原会话撤销写授权和会话，再确认平台已撤回显示状态。[恢复解锁](../../../crates/vault_native/src/unlock_handoff.rs) 只在已恢复的会话仍有效、且失败局限于界面初始化时保留工作区。合成回归覆盖撤销顺序和初始化失败分类。
- [附件草稿](../../../apps/desktop/lib/application/draft_attachments.dart) 和 [导出接线](../../../apps/desktop/lib/bridge/attachment_export.dart) 进入 [Rust 附件入口](../../../crates/vault_native/src/api.rs)。选取、移除和导出等待平台回执后复核会话。[暂存协调器](../../../crates/vault_native/src/attachment_handoff.rs) 保留未确认清理的原令牌；导出若可能已写出文件，保留结果未确认状态。暂存令牌由 [Rust 草稿事务](../../../crates/vault_native/src/entry_workspace_flow.rs) 接收。
- [窗口保存与退出](../../../apps/desktop/lib/application/window_session.dart) 委托 [Rust 保存协调](../../../crates/vault_native/src/save_handoff.rs) 重新核对已提交版本、会话与恢复状态。只有记录过文件冲突的会话能发起冲突退出。切库或锁定使 [Rust 窗口退出票据](../../../crates/vault_native/src/document_source_handoff.rs) 失效，既阻止迟到确认关闭文档，也阻止迟到关闭回执触发系统退出。
- [提交前 AI 门禁](../../../scripts/review_first_principle.py) 审查 Git 实际选中的暂存内容。超时、进程失败、无效回执及审查期间提交内容变化均阻断。回执中的重复字段在解析时被拒绝。上述产品回归与工具反例已有源码和登记，本节未记录测试执行结果。

### 最近打开、创建、设置和结构规则的源码复核

以下调用链以 `b4d3feac` 为基线。

- [最近打开和启动恢复](../../../apps/desktop/lib/application/vault_open_flow.dart) 进入 `BridgeSelectionRetirements` 的刷新、移除与启动入口。该 [Rust 状态](../../../crates/vault_native/src/document_source_handoff.rs) 绑定列表代次和恢复票据。移除期间不开始历史读取，已返回的旧票据不能改写当前记录映射或触发旧库重开。授权释放失败仍由 [最近库索引](../../../crates/vault_native/src/recent_vaults.rs) 按原引用重试。
- [新建库协调](../../../crates/vault_native/src/creation_flow.rs) 在要求系统选择位置前执行 [输入规则](../../../crates/vault_domain/src/input_policy.rs)。[共享创建事务](../../../crates/vault_application/src/creation.rs) 保存确认后的已创建状态。文件之后丢失或被替换时，旧票据不能恢复成可写入状态。macOS、Windows 的原生能力只提供目录授权、文件发布与读回。
- [设置窗口](../../../apps/desktop/macos/Runner/SettingsWindowHost.swift) 将备份位置操作和快速解锁请求绑定到同一窗口身份。[位置选择](../../../crates/vault_native/src/backup_location.rs) 持有预约、取消与存储代次，[设置协调](../../../crates/vault_native/src/settings_flow.rs) 只为匹配已提交代次的操作提供回执。[快速解锁](../../../crates/vault_native/src/typed_quick.rs) 在窗口撤销时取消旧认证请求，并在启用回执发布前检查窗口。未确认的启用按原登记撤销，已进入持久化的停用核对实际结果。
- [域规则](../../../crates/vault_domain/src/lib.rs) 由候选投影、提交准入和 KDBX 实际写入共用。移动复用根组、当前父组、回收状态和祖先关系校验。恢复计划与写入复用原位置和显式位置选择规则。批量修改复用数量、操作类型和唯一目标限制，KDBX 层再归一化 UUID。历史上限校验、风险判断与裁剪条件共用同一个元数据决定点。
- [二维码候选](../../../crates/vault_native/src/typed_totp.rs) 由 Rust 拒绝歧义和超长输入。macOS 图像识别与 Windows 解码结果共用该规则，验证码地址校验仍在 Rust。Flutter 的原生事件订阅和消息处理器注册由 [源码门禁](../../../scripts/check_first_principle.py) 限制在平台适配层。

上述范围只做源码复核。对应回归可从 [回归清单](../../../config/first-principle-regressions.toml) 和 ABI 验证入口定位。未在该基线运行构建、回归或各平台实机。

### 最近记录写入与低层入口的源码复核

以下调用链以 `0f8d47a2` 为基线。

- [Flutter 最近库接线](../../../apps/desktop/lib/platform/rust_recent_vaults.dart) 提供文件引用观察、授权保留和释放能力。[Rust 桥接](../../../crates/vault_native/src/api.rs) 在观察前登记写入意图，[最近库协调](../../../crates/vault_native/src/recent_vaults.rs) 用该意图绑定目录，在观察后、系统授权保留前检查撤销，并在索引锁内再核对实际写入的引用。移除成功后，较早的同引用写入失效，无关引用和之后发起的新打开仍可写入。未确认的系统授权清理留在 Rust 日志中重试。回归入口见 [最近库用例清单](../../../config/first-principle-regressions.toml)。
- [macOS 来源切换](../../../apps/desktop/macos/Runner/CoreBridge.swift) 调用 `kl_scoped_selection_publish`。[Rust 来源交接](../../../crates/vault_native/src/scoped_source_handoff.rs) 在发布前撤回旧来源授权，失败直接返回原回执。原先可单独调用的撤回符号已从 [C 头文件](../../../crates/vault_native/include/keeplune.h) 和 Rust 导出移除。Windows 和 Linux 的系统锁定入口共用 `kl_system_lock_sessions_with_clipboard`，Rust 负责协调会话锁定与剪贴板清理回执。
- [解锁桥接](../../../apps/desktop/lib/bridge/vault_unlock.dart) 和 [工作区修改桥接](../../../apps/desktop/lib/bridge/mutations.dart) 经共享 Rust 协调入口处理授权和回执。[源码门禁](../../../scripts/check_first_principle.py) 拒绝正式 Dart 直接调用 `claimUnlockAttempt` 和 `mutateEntries`。[门禁用例](../../../scripts/test_check_first_principle.py) 提供对应反例，并保留共享入口的合法用例。本节仅复核源码和提交审查证据，相关回归与实机行为待执行。

### 窗口、查询和设置回执的源码复核

以下调用链以 `6d5732ca` 为基线。

- [窗口事件接线](../../../apps/desktop/lib/application/window_session.dart) 将锁定事件交给 [Rust 窗口协调](../../../crates/vault_native/src/api.rs)，由 Rust 绑定事件与一次性票据，并决定是否请求系统确认及复查恢复状态。正常关闭在整理交互前记录 [Rust 窗口代次](../../../crates/vault_native/src/document_source_handoff.rs)，在保存前、撤销文件访问前及收到结果后复核。正在锁定或重新打开同名密码库都会使旧关闭停止。macOS 的 [原生关闭回调](../../../apps/desktop/macos/Runner/CoreBridge.swift) 还绑定自身的窗口代次及系统文件引用。
- [Flutter 条目查询](../../../apps/desktop/lib/bridge/entry_queries.dart) 和 [C 分页入口](../../../crates/vault_native/src/lib.rs) 使用同一个 [Rust 文档读取校验](../../../crates/vault_application/src/lib.rs)。读取成功或失败都要重新核对会话、文档身份及修订号。条目筛选和排序在 [Rust 工作区查询](../../../crates/vault_application/src/workspace_entries.rs)，回收站根层及子分组的隔离用合成 KDBX 验证。旧分组标签仅作兼容元数据，筛选、写入和结构撤销的用例在 [共享回归清单](../../../config/first-principle-regressions.toml)。
- [正式导航接线](../../../apps/desktop/lib/platform/rust_workspace_metadata.dart) 转发类型化回执，[Rust 工作区元数据](../../../crates/vault_native/src/workspace_metadata.rs) 校验旧位置、回退已失效分组并持久化新位置。[Rust 设置解码](../../../crates/vault_native/src/app_preferences.rs) 对当前保存请求和回执要求完整字段，旧持久化值仍允许补默认值。[Rust 设置协调](../../../crates/vault_native/src/settings_flow.rs) 核对操作身份，保存、快速解锁和备份位置的被动复查共用等待上限。备份位置缺失回执时保留上次确认值，macOS [设置窗口](../../../apps/desktop/macos/Runner/SettingsWindowHost.swift) 在关闭选择器时撤销原 Rust 预约。

上述路径已做源码复核并定位回归入口。此基线的回归和实机行为待验证。

### 快速解锁补偿、历史读取与原生边界的源码复核

以下调用链以 `438f86db` 为基线。

- 关闭来源或锁库时，[快速解锁桥接](../../../crates/vault_native/src/typed_quick.rs) 保留待撤销的原操作。补偿未能调度或失败时，[Rust 维护任务](../../../crates/vault_native/src/protected_keychain/cold_recovery.rs) 重新领取原操作，[Rust 配置补偿](../../../crates/vault_application/src/quick_unlock/configuration.rs) 核对原登记的来源、记录与所有权。合成回归覆盖未调度操作的回收。持久化补偿和系统钥匙串效果仍需运行验证。
- [历史弹窗](../../../apps/desktop/lib/history_dialog.dart) 通过 [Rust 字段策略](../../../crates/vault_native/src/interaction_policy.rs) 决定是否要求显式查看。当前字段、历史、附件与草稿的 [Rust 读取桥接](../../../crates/vault_native/src/typed_history_reads.rs) 对成功和失败结果复核文档版本与会话。合成回归分别覆盖超长字段显示与复制、附件超限后锁定和历史密码字段分类。
- [源码门禁](../../../scripts/check_first_principle.py) 检查 Flutter 平台消息入口、桥接层重新公开旧锁定方法，以及 Rust 和 C 重新引入退役锁定符号。[门禁正反例](../../../scripts/test_check_first_principle.py) 覆盖平台适配层及现行接口的允许路径。本节记录源码依据，未执行回归或实机。

### 写入与授权回执的源码复核

以下调用链以 `23f7dee0` 为基线。

- [安全保存接线](../../../apps/desktop/lib/bridge/safe_save.dart) 递交系统作用域回执，[Rust 保存协调器](../../../crates/vault_native/src/save_handoff.rs) 在分类回执前复核版本、恢复状态和外部冲突。即使授权返回失败也会关闭本次借用，释放未确认时由 Rust 保留原清理操作。[合成用例](../../../crates/vault_native/src/typed_unlock_tests.rs) 覆盖系统错误与较新的文件冲突同时出现。
- [编辑授权](../../../apps/desktop/lib/bridge/editing_authorization.dart) 和[恢复目录接线](../../../apps/desktop/lib/bridge/scoped_recovery.dart) 按 [Rust 授权协调](../../../crates/vault_native/src/unlock_handoff.rs) 和 [Rust 恢复目录协调](../../../crates/vault_native/src/recovery_directory.rs) 的结果呈现撤销或结果未确认。[文档能力装配合同](../../../apps/desktop/lib/platform/document_files.dart) 要求显式提供清理授权。已有保存或恢复写入作用域的类型本身不能替代该声明。
- [新建库桥接](../../../apps/desktop/lib/bridge/vault_creation.dart) 转发选址、续期和打开回执。[Rust 创建协调](../../../crates/vault_native/src/creation_flow.rs) 在各回执返回后复核操作是否仍有效，并按原票据撤销；释放失败保留结果未确认状态。[附件导出桥接](../../../apps/desktop/lib/bridge/attachment_export.dart) 区分系统选址失败和取消，[Rust 导出入口](../../../crates/vault_native/src/api.rs) 核对原会话，分类回执并释放已取得的目标作用域。
- [平台源码门禁](../../../scripts/check_first_principle.py) 同时匹配原生方法通道的接收与发送，[能力注册表](../../../config/first-principle-platform-ports.toml) 将 `requestClose` 登记为窗口传输。回归分别覆盖已登记的关闭消息和未登记的发送方法。

上述记录来自源码和提交审查。合成回归和实机行为待验证。平台侧复核限于能力合同与调用接线。

### 网址、生成密码与 TOTP 的源码复核

以下调用链以 `965498d7` 为基线。

- [Rust 网址读取与消费](../../../crates/vault_native/src/typed_website.rs) 在发布读取失败或签发单次打开票据前复核会话和条目版本。平台接口只消费票据并调用系统打开。
- [Rust 生成器](../../../crates/vault_native/src/typed_generator.rs) 校验生成选项与编辑版本，[Rust TOTP](../../../crates/vault_native/src/typed_totp.rs) 计算有效窗口并核对会话。Flutter 在网址、生成器和 TOTP 的显示上下文失效时丢弃迟到回执。[合成回归清单](../../../config/first-principle-regressions.toml) 登记这三条接线的迟到失败用例，待运行。

## 原生入口逆向追踪

- **macOS** 检查 [CoreBridge](../../../apps/desktop/macos/Runner/CoreBridge.swift) 的文件来源、授权、保存范围、恢复、剪贴板与窗口回调，以及 [SettingsWindowHost](../../../apps/desktop/macos/Runner/SettingsWindowHost.swift)、[NativeSecureInput](../../../apps/desktop/macos/Runner/NativeSecureInput.swift)、[NativeQRCodeImageReader](../../../apps/desktop/macos/Runner/NativeQRCodeImageReader.swift)。动态菜单与锁定事件对应 [Flutter 通道接线](../../../apps/desktop/lib/platform/macos_services.dart) 和 [Flutter 命令注册](../../../apps/desktop/lib/application/workspace_native_commands.dart)。
- **Windows** 检查 [文件与内容分发](../../../apps/desktop/windows/runner/vault_methods.cpp)、[窗口分发](../../../apps/desktop/windows/runner/flutter_window.cpp) 和 [共享文档接线](../../../apps/desktop/lib/platform/windows_documents.dart)。`inspectSyntheticWindow` 受 [专用 Debug 条件](../../../apps/desktop/windows/runner/CMakeLists.txt) 限制。写入及重开决策位于 Rust。
- **Windows 备份与剪贴板补充证据**（源码复核到 `7f1540e1`）。[平台装配](../../../apps/desktop/lib/platform/composition.dart) 将备份位置接到 [WindowsBackupLocationAccess](../../../apps/desktop/lib/platform/windows_backup_location.dart)，原生 `chooseBackupDirectory` 仅返回系统选择结果。[Rust 备份位置协调](../../../crates/vault_native/src/backup_destination.rs) 管理预约、读回、取消和租约，[Windows 目录适配器](../../../crates/vault_native/src/windows_backup_port.rs) 提供路径和文件能力。[受保护剪贴板](../../../apps/desktop/windows/runner/protected_clipboard.h) 执行系统写入、所有权核验及条件清理，共享 [Rust 有效窗](../../../crates/vault_native/src/clipboard_policy.rs) 限定可写时间。Windows 系统剪贴板和文件发布的运行结果仍需单独在 Windows 验证。
- **Linux** 检查 [文档与目录作用域](../../../apps/desktop/linux/runner/my_application.cc)、[系统锁定事件](../../../apps/desktop/linux/runner/session_events.cc) 及 [剪贴板和网址](../../../apps/desktop/linux/runner/content_actions.cc)。正式装配接入创建和读取等能力，普通编辑的条件写入能力仍缺失。见 [Linux 文档接线](../../../apps/desktop/lib/platform/linux_documents.dart)。
- **Android** 检查 [SAF 文件引用](../../../apps/desktop/android/app/src/main/kotlin/dev/keeplune/keeplune/VaultDocuments.kt)、[系统内容](../../../apps/desktop/android/app/src/main/kotlin/dev/keeplune/keeplune/ContentActions.kt) 和 [JNI](../../../apps/desktop/android/app/src/main/cpp/content_bridge.cpp)。已接入文件读取和部分系统内容能力，缺少正式创建、条件写入及写入恢复、受保护剪贴板和原生安全输入。

Android SAF 的使用计数覆盖同一进程中各适配器的已选文件、进行中的密文读取和系统元数据查询。有使用方或系统释放失败时，原生返回未确认，稍后的重试由 [Rust 最近库记录](../../../crates/vault_native/src/recent_vaults.rs) 持久化协调。适配器销毁只撤回自身的借用，未结束的系统读取继续持有借用直至返回。Activity 重建期间的授权释放需要 Android 实机验证。

原生字面通道及 JNI 入口按平台和能力归到 [仓库清单](../../../config/first-principle-platform-ports.toml)。[源码门禁](../../../scripts/check_first_principle.py) 检查清单与可识别的源码入口是否对应，包括由 Windows 发给 Flutter 的 `requestClose`。动态事件依代码及其消费者核对。C 与 FRB 使用 `--rust-inventory` 反查，包含产品入口、低层能力及独立验证入口。审计使用 Git 跟踪的正式源文件，生成绑定、历史设计工作台、第三方依赖、临时工作区与构建缓存有各自用途。

macOS 菜单命令从 [原生菜单](../../../apps/desktop/macos/Runner/CommandAvailability.swift) 到 [Flutter 命令入口](../../../apps/desktop/lib/application/workspace_native_commands.dart)，核对原窗口的来源、会话和条目操作标记。快捷解锁请求经 [窗口通道](../../../apps/desktop/lib/platform/macos_services.dart) 转发。[macOS 系统锁定](../../../apps/desktop/macos/Runner/CoreBridge.swift) 调用 Rust 作用域撤销，[Linux D-Bus 信号](../../../apps/desktop/linux/runner/session_events.cc) 和 [Windows 系统消息](../../../apps/desktop/windows/runner/flutter_window.cpp) 调用 [Rust 多主机系统锁定入口](../../../crates/vault_native/src/lib.rs)。原生事件通道保留待送达的回执，[Flutter 共用接收器](../../../apps/desktop/lib/platform/session_lock_events.dart) 解码并转发。撤销未确认使用 `vault_revocation_unconfirmed`。[合成 ABI 用例](../../../foundation/harness/local_product_smoke.swift) 覆盖多主机撤销、剪贴板失败与原库重解锁。[macOS 合成通知用例](../../../foundation/harness/system_lock_events_smoke.swift) 覆盖回执在订阅变更时的传递。系统事件仍需实机验证。

Android 的[原生事件接线](../../../apps/desktop/android/app/src/main/kotlin/dev/keeplune/keeplune/SystemLockEvents.kt) 在进程内监听页面熄屏事件，并在 Activity 恢复及停止时检查设备当前锁定和交互状态。可确认的系统状态经 [JNI](../../../apps/desktop/android/app/src/main/cpp/content_bridge.cpp) 进入同一 Rust 撤销入口，再向 Flutter 发送回执。系统可能延后向缓存进程投递动态广播，后台熄屏再唤醒的回执时序须在真机核查。[Android 广播投递说明](https://developer.android.com/develop/background-work/background-tasks/broadcasts)

Flutter 尚未接管关闭请求时，macOS [窗口接线](../../../apps/desktop/macos/Runner/CoreBridge.swift) 和 Windows [启动窗口接线](../../../apps/desktop/windows/runner/flutter_window.cpp) 调用同一个 [Rust 启动窗口关闭入口](../../../crates/vault_native/src/source_departure.rs)。该入口拒绝冲突退出、已呈现工作区和已知来源或候选；Windows 还核对 Rust 主机清单。允许路径进入共享来源撤销并返回平台清理回执。[合成 ABI 用例](../../../foundation/harness/local_product_smoke.swift) 覆盖空启动窗口及已呈现工作区的拒绝路径。

## macOS Chrome 自动填充

V1 §4.6 的正式入口是 [扩展弹窗](../../../apps/chrome/choose.js)。[扩展后台](../../../apps/chrome/worker.js) 采集活动标签页、主文档和表单观察值，在获准的文档内核对观察值并执行写入。[签名宿主与沙箱监听器](../../../apps/desktop/macos/Runner/ChromeAutofill.swift) 核对系统提供的对端身份，传输有界帧。[CoreBridge](../../../apps/desktop/macos/Runner/CoreBridge.swift) 转发当前库的会话凭证。[Rust C 接口](../../../crates/vault_native/src/chrome_autofill.rs) 接收帧并进入 [Rust 填充流程](../../../crates/vault_application/src/autofill.rs)，由后者决定来源匹配、过期、单次凭据发放以及完成回执是否仍属于同一会话和文档版本。

在 `a1671a9f` 的源码中，Rust 在发布候选时复核会话和密码库版本，发布成功后才允许领取。原生连接断开后销毁该连接的 Rust 请求状态。Chrome 在原写入结果返回前等待上一条操作。锁定前发出的完成回执在发布时重新核对 Rust 会话。macOS 的 [Foundation 验证](../../../scripts/verify_foundation.py) 使用临时合成库运行 [C ABI 用例](../../../foundation/harness/chrome_autofill_smoke.swift)，覆盖同一请求重复领取或确认、文档变化、标签页变化和锁定后的迟到回执。[独立 Chrome 合成探针](../../../tools/chrome_autofill_probe/verify.mjs) 验证签名身份、真实浏览器写入和切换行为。

## 证据等级

17 组的失败、取消、迟到回执和撤销失败重试见 [可执行回归清单](../../../config/first-principle-regressions.toml)。每个用例的通过结果由 [本地门禁](../../../scripts/verify_first_principle_regressions.py) 从测试进程核对。动态 macOS 菜单与锁定事件登记及其 Flutter 消费者由 [源码门禁](../../../scripts/check_first_principle.py) 核对。平台 TODO、Windows 真机事务、独立 KeePassXC 互操作与共享自动化各需对应证据。
