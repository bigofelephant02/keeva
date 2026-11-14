# V1 验收队列历史复核

> 历史材料：本文的队列、验收计数和阻断项对应当时版本，不能直接执行。现行任务见 [TASKS](TASKS.md)，接续见 [开发交接](AGENT_HANDOFF.md)。

核对日期：2026-10-30。只读复核基于 HEAD `c77c434` 及当时共享工作树中的详情 FRB、回收站产品改动；这些未提交改动不能视为已交付。函数名是定位依据，行号会随并行集成变化。本轮未运行 Cargo、Flutter 或 GUI，也未更改 TASKS/progress。

## 接续时先读：当前交付与验收现状

本文件下方保留最初审计的定位证据，不能将已修复的问题重复当作未实施。当前权威清单为TASKS.md，固定 **28/37完成、9项未完成**；正式应用已更新Release28，见current-application-installation.json。

| 已处理的初始发现 | 当前证据 | 仍未完成的边界 |
| --- | --- | --- |
| 历史恢复只暂存即返回成功 | 已修复一次mutation+save；Release26补手动历史删除、容量独立触发及图标fallback保真，真实故障/重试/冷重开和独立完整比较通过；见entry-history-acceptance.md | C-07已关闭；完整P0、Sandbox及发布范围仍归G |
| 每日备份关闭跳过高风险点 | 824fe22：高风险始终备份；实际失败阻断/解除故障重试及精确密文快照 | 自定义备份目录、完整恢复/故障矩阵 |
| Swift每日due再create分支 | 212057e：Rust每日ensure、并发索引锁及坏point拒绝；Native27/Storage83和两条Swift入口通过 | 高风险分类、保存/另存为/恢复业务编排及typed写入口仍迁移中 |
| 凭据修改只暂存、回收配置未接产品 | 3b5b3b2/824fe22：一次保存、失败仅save重试；Native独立比较与限定GUI通过 | Release22仅主密码表单及用户亲自提交已验；完整设置/故障矩阵仍缺 |
| 详情元信息仍旧通道、SwiftUI设置内容 | e866a10与既有F-03r：详情typed且删除Swift detail；设置内容是Flutter | 字段值/历史/附件等typed合同与完整辅助功能仍缺 |

Release23已将普通保存完整迁至Rust并通过真实off/on/失败重试/冷重开与独立比较；Release22仅主密码重设及用户亲自提交的实机验证已通过。后续优先高风险修改分类/命令、另存为/恢复等剩余Rust业务迁移；不要重跑已证明的相同合成矩阵来代替剩余功能。下面最初审计中的“尚缺”若与本表冲突，以本表及TASKS/progress的新证据为准。

D-05已完成Rust有界逆向事务、typed Flutter/薄原生菜单及Release27实机验收，19场景126份独立快照及实机18份完整比较通过；正式应用已更新。详见structural-undo-acceptance.md。下方最初审计的“只有草稿撤销”不再描述当前实现。下一步从剩余9个顶层缺口重新核对，优先A-05/B-07的剩余业务编排迁移与B-06/F-03辅助功能，不重复执行已过的结构矩阵。

F-03w已补外部自动备份位置与所有现有scoped入口，Release28两合成库/专用APFS卷冷启动、离线无fallback、显式默认恢复、auto-off强制点及恢复精确密文通过，见backup-location-acceptance.md。下方初始审计的“缺备份位置选择”不再是当前实现结论；F-03完整设置/当前库与辅助功能仍缺，A-05的backup业务typed迁移也仍开放。

## 计数必须先纠正

读取 TASKS 的固定顶层编号共 **37 项**，当前文件勾选 28、未勾选 9。复核发现 **C-07、D-05 的顶层承诺本身没有满足**，建议由 root 一次重开这两项，改为 **26/37 完成、11/37 未完成**，分母不变。它们是原 PRD 的未完成范围，不是新需求，不能继续用既有切片数抵消。

- **C-07** 承诺 ENTRY/HIST 端到端以及“保存成功才更新详情”。`apps/desktop/lib/main.dart::showHistory` 的 restore 回调只调用 `mutate`，更新 dirty 后返回 true；返回后刷新详情，没有安全 save。`history_dialog.dart` 明写“应用后仍需保存密码库”；`test/editing_test.dart` 也将历史恢复命名为 manual-save modification。这直接矛盾于规格 §5“写入完成才报告成功”，不是仅缺一张截图。
- **D-05** 承诺完成撤销/重做边界。当前 `application/draft_history.dart` 与 `main.dart::undoWorkspace/redoWorkspace` 只保存编辑草稿栈；没有发现规格 §11 所需的“已持久化结构操作→逆向命令→新的安全事务”、冲突拒绝及重做链。现有 `verify_recycle.py` 的恢复/删除/附件引用比较不证明已提交操作的 Undo/Redo。

根 Agent已确认并开始纠正高风险快照开关问题：检查时 `CoreBridge.swift::createBackup` 的 `guard preferences.backupEnabled` 会连 highRisk 一起跳过，与设置文案“高风险前始终备份”冲突。后续工作树已改为 highRisk 或 backupEnabled，但仍需定向回归/实际快照证据，不能仅凭改了一行认定 E-01 已重新验证。此修复归既有 E-01/BACKUP-01，不新增顶层项。

## 已勾选顶层承诺的逐项边界

“保留”指没有发现该项**明示限定承诺**被当前代码直接否定，不表示全部 PRD 或当前 HEAD 重新验收通过。

| 顶层项 | 建议 | 当前实现/证据与边界 |
| --- | --- | --- |
| A-01 | 保留 | 固定 vendor/适配层与 Domain/Application 分层存在，Foundation 有历史完整运行。最新那轮已按用户要求退出 130，不可当作新通过。 |
| A-02 | 保留 | `vault_kdbx/src/history.rs` 双上限及 `verify_history.py` 往返属于该限定承诺；HIST 产品恢复保存另由 C-07重开。 |
| A-03 | 保留 | `interop-matrix.md` 明确原样保留/修改/拒写、XC 来源和 18 组重存限制；没有承诺全 F2 或所有算法均由 XC 原生生成。 |
| B-01 | 保留 | 原生 MainFlutterWindow/AppDelegate 标题、Toolbar、菜单切片；完整 WIN-01仍归 G-01。 |
| B-02 | 保留 | `main.dart` 自适应与分隔线拖动、`application/window_navigation.dart`；条目已明确全尺寸矩阵未验收。 |
| B-03 | 保留 | 唯一原生搜索框与 find 动作路径；真实 VoiceOver不是该项已承诺的通过条件。 |
| B-04 | 保留 | 独立窗口/密度切片存在；现已由 Flutter SettingsWindowApp 替代 SwiftUI内容，完整 F-03仍开放。 |
| B-05 | 保留批准后的替代实现 | 旧紧凑/扩窗策略已由用户取消，当前稳定窗口及 B-06as有实机证据。应将任务说明整理成“已被批准策略替代”，不能恢复旧行为来满足旧文字。 |
| C-01 | 保留 | `saveEntryWorkspace` + DraftSaveCoordinator 一次创建后安全保存，staged重试不重复创建。 |
| C-02 | 保留 | 五模板是初始字段切片；条目已明示尚缺所有模板逐一实机验证，归 G阶段。 |
| C-03 | 保留 | 同草稿字段增删和一次历史原子提交存在；不是历史版本手动删除承诺。 |
| C-04 | 保留 | 新条目目标分组与一次保存路径存在，重名路径视觉另验。 |
| C-05 | 保留 | 编辑工作区内字段/分组/附件用一次原子命令和 save；**不等于** Inspector独立 moveItem 或所有批量操作已自动保存。 |
| C-06 | 保留明确的 draft 范围 | 同草稿附件、标签、TOTP、排序、撤销与 Protected 保留有代码/证据。规格 §4.5 的有限类型附件预览不在该 checkbox 明示的 draft 承诺中，缺口须归 B-06/G-02，不应据此一刀切重开 C-06。 |
| C-07 | **重开** | 历史恢复返回成功/详情更新早于落盘；需改实现并重新做 HIST 端到端，不能只再跑现有 manual-save 测试。 |
| D-01 | 保留 | `editGroup` 用 MutationSaveCoordinator 保存；80层树切片有证据。 |
| D-02 | 保留限定 Core/互操作范围 | 80层同名路径/移动/回收/恢复的 Native脚本往返已列出；真实 GUI范围原文明确另归 G-02。Inspector独立移动的 staged-only缺口归 B-07/G-01修正，不能称用户闭环已全部完成。 |
| D-03 | 保留 | 标签进入 KDBX；收藏/最近是本地 UUID元数据，不写回库；批量标签最终保存交互另补。 |
| D-04 | 保留明确的事务原子性范围 | `vault_kdbx/src/structure.rs` Batch 单候选、整批拒绝/发布支撑该项“不保存半批”。当前批量移动/标签/复制仍有二次save交互，归 B-07/MULTI-01/G-01；不得用 D-04勾选宣布这些产品流程合格。 |
| D-05 | **重开** | 只有草稿撤销，没有已提交结构逆事务链；恢复回收站不等于通用 Undo。 |
| D-06 | 保留 | 收藏/最近逐页查询全库摘要与本地 ID筛选，范围限制/真实GUI另归 G。 |
| D-07 | 保留明确的多选交互切片 | 修饰键/选择规则/批量态不展示单条秘密/三态标签有实现；实际统一save与Action/全部P0已明确外置，未据此通过。 |
| E-01 | 保留但先完成已发现回归修复验证 | 轮换/每日/手动排除已有实现；highRisk在auto-off下不得跳过的新修复须证明。若该回归未解决，不能维持“高风险操作前快照已合格”的结论。 |
| E-02 | 保留对应主密码范围 | 历史备份不同主密码认证、恢复前保护及独立重开已有5场景证据；不把它扩成所有凭据/外部目录或全部Sandbox通过。 |
| E-03 | 保留限定冲突链路 | `verify_conflict.py` 与产品取消/另存/重载存在；非协作外部写入精确竞态仍按原文归 G-02。 |
| F-01 | 保留 | CSPRNG/拒绝采样/生成只写草稿与锁定撤销在 `vault_application/src/password.rs`、password_generator.dart；不等于完整系统辅助功能。 |
| F-02 | 保留 | RFC/6/8位/算法、URI往返及合成GUI显示/锁定有证据；新 typed迁移须保留，不必无改动重做整套。 |
| F-04 | 保留限定能力披露 | 只是如实说明“不启用”的安全决策；产品要求差距已单列 F-04b，不能以这个勾选覆盖 F-04b。 |

另有原 PRD **手动删除单条历史版本**（§5）缺实现：`HistoryDialog` 仅 restore，Domain `VaultMutation` 仅 RestoreHistory，未找到 DeleteHistory/remove_history链路。归重开的 C-07与 G-02，不能把调整 HistoryMaxItems=0 当成单版本删除。附件预览（§4.5）也未找到实际入口或明文临时文件生命周期策略；AttachmentsDialog目前是导出/删除，导出后让用户另开不自动等于预览功能。

## 最短且不缩减规格的实证队列

| 顺序 | 具体工作和可关闭的顶层范围 | 实现、缺实现、缺证据的区别 | 所需验证 |
| --- | --- | --- | --- |
| 集成同一冻结版本 | 先把详情FRB与回收站配置的在途改动收尾，形成可运行候选；支撑 A-05/F-03/后续GUI，但本步不自动关闭它们 | 当前工作树已有 typed详情、回收策略/确认/保存改动；保存证据记录417 Flutter/analyze和typed22项，Rust/Native/独立客户端/Release尚未最终通过。旧 Foundation exit130明确未完成 | 根 Agent统一Cargo队列，只跑改动对应 Rust/Native/独立客户端，最终冻结源码一次完整关卡；之后一份Release用于共用GUI走查，不给每个agent各造一套app |
| 先消除错误成功/备份遗漏 | 修 highRisk auto-off回归；统一历史恢复、凭据、独立移动及批量保存语义，补历史删除；直接推进重开的 C-07、B-07、F-03及MULTI/HIST/BACKUP | workspace保存和group编辑已有 MutationSaveCoordinator。`showHistory`、`changeCredentials`、`moveItem`、`batchMutate`、独立附件删除仍有“暂存成功就关闭/刷新，另存再生效”；这是缺实现，非只缺截图 | 每个操作明确确认→一次mutation→一次安全save；mutation成功/save失败保留已接受候选，重试只save；取消、冲突、lock/shutdown/迟到结果拒绝。Native/独立引擎确认历史/附件/UUID及精确写盘次数，实际GUI只在磁盘成功后更新 |
| 补已提交 Undo | 新增 Rust命令逆操作及有界UI命令历史，关闭 D-05；与 B-07共享Action路由 | `draft_history.dart` 可继续复用作草稿历史，但不能存整库快照回滚。当前缺已提交结构操作的逆事务链 | 移动/改名/可恢复回收操作的逆命令作为新保存；外部改写/旧revision阻断，失败不弹出原undo条目；redo、锁定清理、永久删除不可撤销；独立重开证明未覆盖无关修改 |
| 补设置剩余产品功能 | F-03最接近完整功能闭环；同时复用后面的 B-06辅助验收 | 当前通用/外观/安全/份数/备份浏览/手动备份已有。缺**备份位置选择+持久授权+失效/离线错误路径**；凭据一次save尚缺；新回收设置待最终GUI/Native验证 | `CoreBridge.backupRoot`仍固定Application Support；可复用 `kl_backup_scope_due/list/create/verify` 和已验证scoped恢复，不新造存储引擎。实际选目录、冷启动、撤销/重授、卷离线、跨库索引与轮换、恢复前快照、失败不静默回退；设置完整VoiceOver/焦点链同一次测 |
| 一次共享视觉与辅助走查 | B-06；同时补 F-03/G-02的同一缺证据范围 | build19最小设置520×440浅深/键盘滚入已测。缺真实系统高对比/大文本、全页面/内置图标矩阵、完整朗读。AX树存在≠朗读成功；旧强制主题截图≠真实系统开关 | 同一候选覆盖欢迎/解锁/列表/详情/编辑/历史/设置/备份/错误/窄窗/原生窗口操作，真实键盘/屏幕阅读输出留记录。现有工具无法取得朗读输出时明确需要可观察的人工读屏验收，不重复强制SemanticsHandle当作完成 |
| typed合同收口 | A-05与 B-07架构边界 | query_entry_detail已在当前工作树接入，同一HostRegistry/epoch/revision；不能再把“详情完全未迁”当现状。仍缺字段/历史/附件/TOTP/生成/业务写入/保存/恢复等typed业务合同；Swift业务分支尚在 | 按下节接口队列迁移并删除旧业务入口/回退；不暴露FD/秘密日志，不丢文件授权/事务/备份/撤销合同；每条真实业务命令含lock/shutdown在途矩阵，实际FRB wire/Release验证 |
| 写入放行矩阵 | A-04；支撑 FILE/CROSS/G-01 | 四凭据Sandbox正常/冷恢复、四凭据持久草稿SIGKILL、单密码八保存阶段/ENOSPC、发布前后主GUI路径已有，不能继续笼统写“无Sandbox/无崩溃证据”。其余批准矩阵组合/外部竞态/故障恢复还有缺证据 | 以interop-matrix既有列为准列出剩余组合并完成真实Sandbox/独立客户端，明确模拟掉电与物理掉电区别；错误、取消、恢复后原库有效且不静默覆盖；不能只再跑默认AES单密码循环 |
| 生物识别差距 | F-04b，独立于上述最短GUI闭环 | 当前只调用canEvaluatePolicy显示状态，没有evaluatePolicy/Keychain包装配置流程。缺实现和安全评审，不是缺一个“开启”布尔值 | 首次主密码认证、用户选择开启、安全包装/生物识别授权、失败回退、锁定/撤销/降级/重新配置；适用硬件真机及独立安全评审。仅用户明确批准范围调整才可走产品决策分支，agent不得自行降级规格 |
| 最终汇总与唯一交付 | G-01→G-02→G-03 | G-01需要每条P0实证；G-02还包括P1/全部原PRD、性能安全、签名公证。当前安装只是eca40c0的19预览，不能关G-03 | 同一冻结源码/构建hash的完整报告、人工/系统验收、独立客户端、安全性能与风险披露；Developer ID/公证/Gatekeeper等外部条件如实记录。确认正式会话安全后仅覆盖~/Applications/Keelune.app，退休验证app，不删除库/密钥/容器 |

## A-05 / B-07 的精确接口与状态缺口

1. **已实现并应保留**：`vault_native/src/api.rs::{host_state_typed,query_entry_page,query_group_page,query_vault_settings,query_entry_detail}`；`bridge/{host_state,entry_queries,group_queries,vault_settings,entry_detail}.dart`；详情包含字段描述/标签/位置/图标，无字段秘密值。`window_session`持有最小会话引用/操作代次；`window_navigation`、`draft_form/history/lifecycle/attachments` 已用Riverpod。不能为了“重构”再造第二套业务状态。
2. **仍是业务读取的旧通道**：`main.dart` 的 field、history/historyDetail/historyField、attachments、totp、generatePassword、totpValidate、writeStatus/editingState；CoreBridge的对应分支仍存在。列表已迁后，CoreBridge仍保留 search/groups/groupPage旧分支，也应先核对平台/测试调用方再删除，不能留异常回退。
3. **尚未 typed的业务写流程**：edit/createEntry/mutate/changeCredentials/save、unlock/recovery、备份校验/恢复等仍由MethodChannel进入CoreBridge业务编排。`api.rs`当前公有FRB函数清单只有上述读取，不能用给JSON字符串套typed函数名假称命令迁移。优先把高风险判定/备份准入和一次安全保存放回Rust权威命令，Swift只执行所需系统能力。
4. **应保留的窄平台能力**：系统文件面板/bookmark/目录FD借用与FileCoordinator、安全输入、剪贴板最终写入、窗口/菜单/系统事件。迁移字段读取不等于把秘密无约束铺进Dart；平台终点继续接受Rust授权、并服从generation撤销。
5. **ActionRegistry不是不存在**：条目/分组/批量、主要原生菜单和快捷键已经共享路由。还存在帮助/恢复等直接回调、不同入口各管busy/editing、以及业务保存时机不一致。补统一availability/结果/错误与命令执行生命周期；只把main.dart拆成很多文件或把Swift分支搬到Dart不能关闭B-07，也不要求把纯对话框局部视觉状态强行变成Rust状态。

## 全部 P0 的当前证明范围与下一份证据

以下19条均按规格 §15逐条列出；“已有证据”不是本轮重新运行，也不自动代表最终候选通过。

| P0 | 当前实现/已有证据 | 尚需证明或修正 |
| --- | --- | --- |
| WIN-01 | MainFlutterWindow/AppDelegate、stable-window-size证据：原生chrome/稳定认证尺寸 | 当前候选实际缩放/关闭/恢复/菜单/Toolbar及跨认证状态；不恢复旧自动扩缩 |
| UI-01 | 标题库名/无proxy图标/唯一原生搜索已有build19及之前证据 | 最终候选所有状态一致，控件无旧重复入口 |
| UI-02 | main自适应与拖动分隔线，既有宽/窄/全屏切片 | 最终候选真实三/二/一栏、连续拖动/缩放和长内容无溢出 |
| VAULT-01 | interop矩阵、既有富内容及四凭据重开 | 当前候选打开→关闭→再开及未知数据/图标/附件/历史全语义一致 |
| VAULT-02 | Native创建/凭据拒绝/原库不变与creation GUI切片 | 当前候选真实创建保存/重开，错误凭据/格式与权限错误不改源 |
| ENTRY-01 | secure输入/显示复制与保护位、URL直显已有实现/证据 | 当前typed详情迁移后仍默认遮蔽、复制授权与锁定迟到结果不泄露 |
| ENTRY-02 | workspace DraftSaveCoordinator原子提交/保留草稿已有证据 | 最终Native/GUI失败/取消/重试只save、成功才刷新，不以Widget替代实机 |
| HIST-01 | 双上限与恢复前保留当前版本的Core/独立客户端证据 | **先修历史restore staged-only**；真实save失败/重试/成功反馈，原始双上限精确保留 |
| HIST-02 | verify_history/compatibility与XC往返 | 同一新候选与XC双向，当前值/历史顺序/元数据/附件保持；不可复用旧截图作当前通过 |
| FILE-01 | A-04各Sandbox/ENOSPC/SIGKILL已覆盖的明确子矩阵 | A-04剩余批准组合和时序，恢复后有效库、候选/意图/草稿状态及独立重开 |
| FILE-02 | conflict_smoke与Flutter取消/重载/另存，source CAS | 最终GUI/Sandbox外部非协作写入精确时序；不覆盖外部字节 |
| BACKUP-01 | Rust按日/分层轮换/手动排除及既有Native证据 | **auto-off时高风险仍有保护点**；快照失败阻断，配置目录/份数和新流程实际保存验证 |
| BACKUP-02 | different-password恢复/先保护当前/自动重开已有证据 | 新目录设置后授权撤销/离线/错误旧密码与实际恢复重开；不假定当前密码适合所有备份 |
| TOTP-01 | RFC/算法/6/8位、XC URI保存、实机倒计时切片 | 当前候选导入/写回URI保持及锁定停止，完整界面/平台接线 |
| RNG-01 | password.rs CSPRNG/拒绝采样、只填草稿/锁定撤销 | 最终GUI明确使用才改草稿，取消不写盘、锁定不能使用迟到值 |
| ORG-01 | 80层/标签/回收/未知字段修改或明确拒写矩阵 | 新深层回收/disabled永久删除改动的Native/独立客户端验证，恢复UUID/内容/附件保留 |
| MULTI-01 | Rust Batch单候选原子性、范围选择/三态标签 | 批量移动/复制/标签仍staged-only，须一次动作一次实际保存且失败不留下半批或重复副本 |
| SEC-01 | epoch/generation、剪贴板代次、系统锁定/secure输入证据 | 最新typed/设置/批量/恢复所有在途结果撤销；最终包日志/临时文件/秘密字符串扫描与实际新剪贴板不被清理覆盖 |
| CROSS-01 | XC四凭据富4.1与18组重存及未知扩展拒写 | 最终候选/批准矩阵与XC双向修改，绑定构建hash及A-04放行；不把SDK来源重存说成全由XC原生生成 |

UI-03、UNDO-01在 §15标P1；它们不是“P0表没列就可以忽略”的理由：B-06/F-03/D-05/G-02及原目标仍明确要求辅助功能和逆事务撤销。附件预览与历史单版本删除同样是原有产品范围。

## 验证调度与证据可信度

- 当前保存于 `evidence/parallel-2026-10-30/validation-state.json` 的事实：417 Flutter/analyze、typed详情22项曾通过；Foundation被正常SIGINT，exit130、未完成。清理缓存不会改变这个结论，也不自动证明代码有问题；下一轮使用固定缓存、统一Cargo队列，不重复并发全量。
- `scripts/verify_release.py --full` 在调用Foundation前又运行workspace-tests与all-features Clippy，而Foundation内部已运行两者：这是真实重复。后续可用同一冻结源码/参数的结构化阶段证据复用，保留全部关卡；不能不核对源码/feature就把任何旧绿灯缓存成通过。本轮只给建议，未改脚本。
- `verify_release_evidence.py` 目前只按图片存在/体积和旧foundation日志包含任意`PASS:`且无Traceback判断，不绑定commit、构建hash、终态退出码或完整阶段。因此它不能证明这轮Foundation通过，亦不能作为关闭G-01/G-02的唯一依据。新证据应记录源码快照、运行ID/终态、完整阶段与artifact hash，并逐项指向P0实际条件。
- `release-evidence.md` 的195测试/旧SwiftUI设置截图是2026-10-27历史记录，不能覆盖当前417测试与Flutter设置新实现。`current-application-installation.json`明确正式应用为19/eca40c0预览，V1 gate=false；没有把并行工作树当成正式应用。

本队列不改变规格、不新增顶层分母、不自动勾选任何项。完成一个独立可验证流程后由root更新实际证据并小步提交；只有顶层全部明示承诺和其依赖的真实验收满足，计数才推进。

## V1产品范围复核补充（2026-10-30）

SPEC仍明确不做Key File/复合凭据，未找到后续批准。macOS解锁/新建已隐藏此入口，但当前库设置的“修改主密码或密钥文件…”及CredentialsDialog仍暴露复合/仅密钥模式，非macOS也残留控件。F-03/B-07后续须收敛产品UI和MethodChannel参数为主密码重设；不得只隐藏控件仍允许产品命令创建key模式。保留Rust/Native内部兼容及四凭据回归，不删除现有库/密钥/恢复数据；既有认证失败不能臆断一定需要密钥。此为原规格遗漏，不新增顶层任务。

2026-10-31补充：Release24已交付typed generic mutations及Rust高风险分类，Swift产品mutate删除；实际metadata改名保存/权威标题/冷重开与独立完整比较通过。其余修改GUI/故障、完整条目/凭据/另存/恢复接口仍缺；下一轮按未完成顶层的实际缺口推进，不能反复迁移已删除的Swift分支。见typed-mutations-contract.md与typed-mutations-metadata-interop.md。

2026-10-31最终补充：C-07现已关闭，新增单历史删除、容量独立触发及XC-created输入真实保存/冷重开和严格完整比较，修复独立引擎发现的CustomUUID/Builtin fallback丢失。25失败不交付，26已安装；具体见entry-history-acceptance.md与history-delete-size-gui-acceptance.md。不要把本文件历史审计中的C-07旧缺项继续当当前待办。下轮优先D-05持久化结构撤销，以及其余9个实际顶层缺口；分母仍37。
