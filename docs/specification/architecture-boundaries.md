## 2026-11-08 跨平台最终边界

macOS、Linux、Android 的宿主代码只保留必须调用操作系统的能力。Flutter 共用内容页面、响应式布局、导航与交互流程；Rust 共用密码库状态、规则、校验、读写事务、备份恢复和生命周期。平台能力通过适配器注入，平台名称不决定业务流程或 UI 页面。以 7b003eb 的 macOS 正式工作区和用户截图为对照，直到内容页及命令完成合并、能力逐项核对才结束迁移。

## 2026-11-08 共享选库与启动恢复

平台适配层只实现依赖系统的能力，包括文件选择和访问权恢复、原生窗口、系统事件、剪贴板、系统安全存储与生物识别。选库或重开、最近记录刷新及启动恢复的顺序由共享 Flutter 应用流程统一编排，密码库状态、校验和保存仍由 Rust 管理。平台保存的位置凭据按各自系统接口处理。

## 2026-11-08 统一响应式工作区

macOS、Linux 和 Android 共用一套 Flutter 密码库工作区。单栏、双栏和三栏由实际可用宽度决定。Rust 会话与平台能力决定能否执行编辑、保存和系统操作，只读是一种会话能力，不对应另一套界面。各宿主继续负责各自的原生窗口和系统适配。

# Flutter / Rust / Swift 职责边界

决策日期：2026-10-30。用户明确确认；与 Keelune_V1_SPEC.md §13 和 AGENTS.md 同步。此文规定目标和验收，不宣称现有代码已完成迁移。

| 所属层 | 应承担 | 不应承担 |
| --- | --- | --- |
| Flutter + Riverpod + ActionRegistry | 全部内容页面、应用设置/当前库设置、表单、导航、输入草稿、确认/取消/重试交互、业务状态的最小展示投影 | KDBX 业务状态源、保存/恢复是否安全的最终判断、第二套业务状态机 |
| Rust Application/Domain 与适配器 | 密码库状态、能力与校验、修改、历史修剪、保存/备份/恢复规则、冲突与撤销；以类型化 FRB 暴露请求/结果/稳定错误 | Flutter/Swift 类型或平台 UI；直接把第三方 KDBX 类型泄露到 Domain/Application |
| Swift macOS 适配器 | NSWindow/交通灯/原生菜单与 Toolbar、系统文件面板、security-scoped bookmark/授权与文件协调、安全输入、剪贴板、系统事件及经批准的系统安全能力 | SwiftUI 内容页面、密码库业务规则、备份/恢复业务策略、按业务 JSON kind 重建命令流程、解密模型缓存或另一份业务状态源 |

界面需要的草稿、焦点、导航和加载状态属于 Flutter；会话是否有效、修改是否接受、能否安全保存及何时撤销属于 Rust。Swift 可保存平台句柄、授权、窗口生命周期及必要的同步撤销信息，这些不能演变成独立密码库业务模型。

原生窗口与系统能力仍保留。使用 NSWindow 承载 Flutter 内容符合此决策；调用 NSSecureTextField/系统文件面板属于平台能力，不等于另写一套 Swift 表单。系统菜单仅派发统一动作和展示当前可用性，不独立实现该动作的业务流程。应用偏好的存储可使用平台存储适配器，设置内容与用户交互由 Flutter 实现。
以现有 macOS 正式工作区的布局、信息层级与交互为产品基准，从中提取跨平台 Flutter 内容。Android 使用同一页面在窄宽度下的布局，Linux 同样按实际宽度选择栏数。


## 当前迁移债务

- 应用设置内容已迁至 Flutter SettingsWindowApp；AppDelegate/SettingsWindowHost仅承载独立原生窗口、系统菜单与平台能力。F-03仍有完整辅助功能/设置能力验收缺口，不能把内容迁移等同完整设置验收。
- 当前已交付typed普通保存/每日备份、组织与条目修改/风险分类、主密码、普通及恢复解锁、备份浏览/验证/恢复、已保存恢复记录清理及附件导出；对应Swift产品业务入口已删。普通另存与文件切换已由A-05ax迁typed并删除旧Swift普通入口，见typed-session-copy-contract.md；剩余创建、私有恢复副本、丢弃/记录管理等依据当前CoreBridge继续迁移，同一Rust HostRegistry/Application保持唯一状态源。
- 通用mutation与条目工作区的风险分类/候选接受已由Rust承担，不能再在Swift增加业务分类；本文件后面的时间线仅是历史快照，不可据旧段落重复开发已经迁移的命令。
- Flutter 侧已有类型化 HostState、列表、分组及设置读取；其他查询/写入仍有 MethodChannel 路径。界面改成 Flutter 不等于 FRB 迁移已完成。

上述债务分别归入既有 A-05、B-07、F-03；应用设置内容迁移在 F-03r 明确跟踪。B-04 既有证据只证明独立窗口/密度等限定行为，不能用于声称 SwiftUI 内容已迁至 Flutter。固定顶层计数仍为 37 项，迁移没有完成前保持对应顶层项目未勾选。

## 每次迁移的验收

1. 以一个完整用户流程为单位，先核对产品需求和原权限/事务/撤销合同，不能为了删 Swift 而缩减需求或降低安全约束。
2. Flutter 负责展示与交互，Rust 返回权威能力/状态/结果；所有窗口和引擎继续引用同一 Rust 状态源。
3. 新路径验证通过后删除对应旧实现和回退；不能以两套页面、两套模型或异常时退回旧业务实现作为长期完成状态。
4. 覆盖取消、失败重试、冲突、lock/shutdown 在途撤销，以及适用的真实原生授权、独立客户端和界面验收。构建/单测不能替代实际系统行为。
5. 按可验证切片提交并记录证据；剩余旧路径明确列出。没有纯粹的 Swift 行数削减目标，也不通过把同一编排整块搬进 Dart 来冒充 Rust 业务迁移。

## 保存入口迁移的执行约束（2026-10-30复核）

下一步类型化`safe_save`必须引用现有HostRegistry和精确LocalContext，显式匹配host/session/epoch及authority；不得取第一个host或context。先从`kl_local_save`抽取共用Rust scoped helper，保持base检查、加密恢复候选、save ticket、原子提交和save_complete顺序。类型化入口直接调用此helper，不回调Swift执行保存业务。

平台租约通过同步scope provider借用。注册表只保存有所有权的provider对象，不保存FD或借用指针；FRB worker调用provider，在其当前同步栈内执行Rust action，目录scope不越过回调。Provider只捕获Native access/capability，不能捕获CoreBridge或writer自身造成保留环，不能弹文件面板或解释业务JSON。授权不足返回类型化结果，由Flutter另发起系统文件选择。Dart只传不透明writer标识，不传FD。

回调执行前拒绝与执行后的协调失败必须分开：Rust已返回成功或提交不确定后，外层租约失败仍是CommitUncertain，不能降级为可直接重试的普通IO错误。这项判断最终也归Rust。调用前后核对epoch/generation/authority，注册表锁不得跨越Swift回调或Core操作；注销后在途Arc只保留平台对象直到返回，不得发布迟到成功。

此合同已由A-05y用于普通typed安全保存并真实验收，见typed-safe-save-contract.md。风险分类、修改、另存为和恢复等仍归A-05开放项，不能把普通保存迁移等同整个VaultPersistenceService完成。

## 2026-10-31：备份位置平台能力

F-03w新增NativeBackupLocationSelection仅保存系统授权选择与缓存的展示元数据，按同步操作借目录能力；不保存backup due、轮换索引、密码库模型或业务游标。所有产品备份入口使用既有Rust scoped ABI，旧backupList/verify/restore业务MethodChannel仍待A-05迁移。每outer独立coordination purpose与nested同步继承用于平台防自等，不降低授权、目录见证和发布栅栏。见backup-location-acceptance.md。

## 2026-10-31：主密码类型化候选

30ea6d9 将主密码修改及其强制保护点迁至 Rust，删除 CoreBridge 产品 changeCredentials 分支。Flutter 负责双输入确认和已接受 revision 的保存重试；Swift 安全输入与目录授权仍是平台能力，内部四凭据 ABI 仅用于兼容性验证。Native67、Flutter595、独立四旧凭据迁移及 Release29 构建通过；实机新凭据提交未确认，正式仍28，不据此关闭 A-05/F-03。旧结构撤销保存回执的跨流程清理另补回归。

## 2026-10-31：条目工作区候选接线

Rust/平台合同3fd4e23之后，Flutter edit/create/独立add均接真实FRB，Swift产品旧三业务分支与明文暂存表删除；Native仅系统选择/后台借权读取/同步导入Rust。Rust保留token预算/消费/生命周期与原子候选，Flutter仅保留输入草稿及单一accepted revision回执。613 Flutter及最后41定向、Native74、独立六快照、Swift四凭据harness和Release31有限合成GUI保存通过；新建UI/完整故障/主密码实际提交与整体A-05/B-07仍待验。正式安装另记。

## 2026-10-31：主密码typed实际提交完成

Release32由用户亲自提交合成新主密码后，官方完整比较/独立重存与附件保真、新密码可开旧密码拒绝、原cipher高风险备份及冷重开均通过。无代理代输入新凭据，实际成功路径不再待验；完整GUI失败/冲突及全产品迁移仍归既有开放项。证据evidence/typed-master-password-2026-10-31/release32-gui-state.json。

## 2026-10-31：当前业务迁移快照（Release35后）

已交付typed读取包括HostState、统一条目/分组分页、条目详情/字段、历史与附件列表、当前库设置、结构历史和TOTP；typed修改包括组织/库元数据/历史操作、结构撤销、普通安全保存、主密码重设与条目工作区/附件暂存。早期段落将edit等列为待迁移是当时的历史状态，不能据此重复实现。

仍应依据当前CoreBridge产品路由继续迁移库打开/解锁/创建、备份浏览/校验/恢复、另存及崩溃草稿流程；openURL内部仍有权威URL字段读取，不能只因已删除field/copyField通道就宣称Swift没有业务读取。Native书签、文件面板、剪贴板、安全输入、窗口和本地平台存储适配继续保留，但不得扩展业务策略。类型化生成器及已无调用的5个分页旧通道清理由A-05af完成，Release36与证据见typed-generator-contract.md；这不替代其余业务迁移。

2026-11-01 系统目标选址收敛：文件名是原生系统文件面板的附属控件，和目录在同一窗口一次确认；只承载路径选择及授权，不扩展为库内容表单或Swift业务状态机。目录bookmark恢复是平台能力恢复，业务准入/冲突/提交仍由typed Rust处理，见interaction-simplification.md。

## 2026-11-02：统一接口与注入

Flutter业务用例同样不得按平台分叉。页面依赖应用接口，应用接口依赖Rust与类型化平台能力；实现仅在composition装配，缺失能力统一返回unsupported。当前接线和按页TODO见[平台接口迁移](platform-interface-migration.md)，不能据最小接线宣称全平台能力已迁移。

## 2026-11-03：文档提供方工作区能力

共享内容经VaultWorkspaceAccess访问Rust会话；敏感复制、普通偏好使用SensitiveClipboard/PreferenceStorage窄平台端口。复制动作读取精确会话字段而非使用列表投影；Kotlin只做OS剪贴板传输/所有权清理和普通偏好存储，不承担密码库规则。一次性密码与生成器仍由Rust生成。

DocumentPublication规定加密候选发布端口：能力绑定来源见证；发布需一次事务标识、精确来源条件与核对回执；不确定结果用同一事务reconcile，不重复发布。候选和恢复规则最终由Rust应用层持有，平台只借文件能力/传输加密数据。提供方无法提供所需条件发布/恢复合同则没有写能力，不退化为直接截断原URI；本次仅定义合同，未将SAF注册为可写。私有缓存落盘不能作为原密码库保存成功回执。新回写实现仍须遵守F2独立客户端及故障恢复门禁。
