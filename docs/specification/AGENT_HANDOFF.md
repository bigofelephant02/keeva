## 2026-11-06 Skia 组件架构实验

`tools/skia_gallery` 独立实现 AppKit 宿主、C++ 页面状态/布局、Skia 绘制组件和原生文本输入。它参考 jojoread-native 的分层，当前使用 CPU 栅格表面，缺少绘制控件的键盘/辅助功能语义及列表滚动；不得视为生产 UI 迁移。色彩通道和纵向对齐已修复，本地实验应用已启动。已实现，待用户验证；未运行自动测试，正式产品仍遵守 Flutter/Rust/Swift 边界。

## 2026-11-06 设计工作台视觉语言收敛

用户同意整体重思 Apple 与 MD 的结合。当前结论：Apple 参考布局、导航与窗口秩序，MD3 参考配对色、填充分类图形和状态；条目身份用名称头像，命令保持轻量。工作台已统一导航可见性与两处条目样板，按钮候选明确与当前组件比较。已实现，待用户验证；正式页面迁移须在评审后逐项实施。

## 2026-11-05 列表设计稿

独立设计工作台新增列表页并默认进入：复用共享控件提供标题/账号双层列表、单选、搜索、收藏筛选、名称排序和条目菜单；内容区域达到720时并排详情，否则弹窗详情。示例仅在工作台，不接真实库。已实现，待用户验证；本地 Release 构建成功并启动，未运行自动测试或GUI代验收。

## 2026-11-04 银蓝钥匙图标同步

采用用户选定的柔和银蓝钥匙图标，同步应用内欢迎/解锁页品牌图片及 macOS、Android 图标资源，避免仅修改 Finder 图标而应用内仍显示旧图。已实现，待用户验证；通过项目本地 Release 构建交付，不覆盖 Applications。

## 2026-11-04 恢复原图标

根据评审反馈恢复蓝色月牙、星光和波浪图标。已实现，待用户验证。


## 2026-11-04 图标取色预览

设计稿使用 Material Color Utilities 提取 Keeplune 图标的候选源色。可在 Token 页面切换源色和自定配色，并在各预览页查看效果。已实现，待用户验证。

## 2026-11-04 自定设计色值

设计稿采用手定石板蓝、青绿、暖铜的深浅主题配对。已实现，待用户验证。

## 2026-11-04 设计稿色彩 Token

共享调色板补齐辅助色和对比色角色，设计稿展示主色、辅助色、对比色和反馈色的前景与背景配对。已实现，待用户验证。

## 2026-11-04 响应式设计规范

设计稿增加单栏、双栏、三栏规则及桌面、iOS、Android 共享控件指标。区分内容宽度、输入方式与平台安全区。已实现，待用户验证。

## 2026-11-04 设计稿信息层次

设计稿从设计语言进入，依次展示规范、Token 和组件。按钮与交互示例归入组件，预览采用中性表面及统一石板蓝候选。已实现，待用户验证。

## 2026-11-04 按钮文案

精简设计稿按钮和操作说明，设计指南明确按上下文省略重复对象并保留影响决定的限定词。已实现，待用户验证。

## 2026-11-04 按钮设计稿

独立按钮设计页预览石板蓝、操作层级和焦点、加载、禁用状态。候选限定在设计稿，已实现，待用户验证。

## 2026-11-04 可交互设计稿

设计稿采用独立目录、内容标题和预览配置入口，支持真实窗口宽窄切换。统一组件、设计 Token、交互状态和界面示例的命名。已实现，待用户验证。

## 2026-11-04 组件工厂评审入口

复用现有原生工作台，组件默认打开，Token 独立入口，保留反馈和页面样板。预览随真实窗口尺寸响应，平台配置调整控件指标。已实现，待用户验证。

## 2026-11-04 桌面侧栏层次

常用入口与库目录用分隔线及留白分区，库根标题加重，子分组按深度缩进并对齐图标。标签入口缩短，分组菜单使用共享控件。已实现，待用户验证。

## 2026-11-04 Android 解锁刷新

Android 每次解锁重新读取当前已授权文档，成功后替换旧加密缓存。刷新失败显示重新选择提示，锁定或切换后撤销在途结果。已实现，待用户验证。V1 验收仍为 30/37。

## 2026-11-03 内容能力接续

移动工作区新增字段/历史复制、一次性密码与复制、共享生成器内嵌预览/复制、文本附件预览。设置复用PreferencesForm并按已接能力显示外观/密度/闲置/剪贴板，PreferenceStorage持久化。SensitiveClipboard在Android敏感标记/所有权期限清理，恢复前台重试；macOS适配既有窗口代际通道。DocumentPublication仅有条件发布/核对/撤销合同，无未经验证的SAF覆盖写入实现。下一步仍需Rust权威候选/发布接续和平台文件能力，不能让Dart/Kotlin以直接写URI绕过F2。网址已接EntryWebsiteLauncher与AndroidJNI消费既有Rust一次票据；编辑、新建条目、回收站、附件导出、备份恢复及iOS接线尚未完成，见TASKS顶部；固定30/37、7未验收。

## 2026-11-03 移动工作区接续

移动入口已从欢迎/解锁后的静态标题占位改为Rust查询驱动工作区。读取端口为application/vault_workspace_access.dart，响应式内容位于vault_workspace_page.dart；双端共用EntryListRow/entry_order。详情字段、历史字段按需读取、会话撤销；锁定移除嵌套导航及浮层。尚未完成文档安全回写、编辑/新建、受保护复制、导出与设置修改；当前不展示这些无效动作。桌面旧详情/编辑仍需合并共享，不能宣称全部适配完成。接续执行TASKS顶部共享工作区队列，先打通安全回写，不另建Android/iOS业务页面或绕过Rust保存规则。固定30/37、7未验收。

## 当前任务：原生响应式设计工作台（2026-11-02，用户纠正后）

规范0.3及packages/keeplune_ui候选已接独立tools/design_gallery。用户明确不接受H5/固定画布，现为macOS Flutter原生Release窗口，随真实窗口约束响应；iOS/Android仅尺寸/输入Profile，无手机框/键盘占位，未做真机承诺。运行python3 scripts/run_design_gallery.py；本地Keeplune Design.app已打开供用户查看。原7357 Web服务已停止、Web入口和产物已移除。正式产品未引用/安装/迁移，共享组件与样板均待用户评审，不运行整套Rust/库测试。

## 当前任务：共同完善跨平台设计语言（2026-11-02）

UI与交互唯一指南：`../design/KEEPLUNE_UI_GUIDE.md`。当前已确认靛蓝#4F5BD5、Fidelity动态色、中性背景、mac气质、平台字体、少文案和任务流。具体Token、圆角、工厂边界及待评审状态统一见指南，不再沿用早期0.2草案或另建规则文档。正式产品迁入状态与验证范围按最新用户授权和progress推进。

## 当前用户要求：本地运行供用户测试（2026-11-02）

26724df文件访问失效提示/重新选择按钮已完成本地Release构建，运行路径为apps/desktop/build/macos/Build/Products/Release/Keeplune.app。Applications中的Release94正常退出但未替换；本地运行同为0.1.0(94)，请以进程路径区分，不能凭版本号推断包含修复。stdout/stderr分别/tmp/keeplune-local-release.stdout.log、.stderr.log，构建/tmp/keeplune-local-release-build.log。用户接手操作，不主动读取真实库或代做GUI验收，日志不提交。测试期间保留本地包，结束后再正常清理。

后续修复遵从这一工作流，不自动安装Applications。未运行完整测试，固定30/37、7未验收保持。

## 用户请求Release94交付（2026-11-02，最新）

Rust/Flutter Release构建与打包完成，0.1.0(94)已替换~/Applications/Keeplune.app；未运行时更新，旧包/build包移Trash，未启动应用、未做功能验收。交付为本机ad-hoc签名，未公证/真实Touch ID验收；zip和事实见current-application-installation.json。用户验收清单见release94-user-acceptance.md。只有本次构建打包重新授权，持续测试/GUI仍按用户自行验收，不因自动续接恢复。固定30/37、7未验收保持。

## 当前接续入口（2026-11-02，实现优先）

先读[current-implementation.md](current-implementation.md)：停止主动验证后的实现汇总、现有源码入口与固定7项未验收范围。TOTP typed UI/图片三入口、附件文本预览、分组拖放与分页协调、栏宽持久化、自定义字段保护/重命名均已写入代码，待用户验证，不要按下方旧“下一步”重复开发。用户仍要求不运行测试/分析/构建/GUI/审计；不自动更新应用。

## 2026-11-02 历史快照：平台真实接线与当时下一步

以quick-unlock-platform-integration.md为最新合同。当前源ABI27/FRB2，Release90编译/本地签名通过但未启动或安装，app已注销移Trash；正式仍65。Core36、Native247/4 ignored、严格Clippy、最终Foundation70/347.463s通过，三个child由父运行、joint由Foundation显式运行。旧357.156s绿测随后发现跨process缓存漏洞，不当最终证据。

Native C workspace/FD+callback已实际接在CoreBridge primary认证前；系统桥通过真实Swift内存backend与Rust/真实KDBX联合验证，未真实Keychain/biometric。最终认证必须经过Store exact-current磁盘锁→Core host/config→provider delivery门，不准退回缓存；host弱引用避免cleanup持有循环。详证据目录quick-unlock-platform-2026-11-02。

直接下一步：Rust typed query/enable/disable/quick/cancel组合现workspace和registration::operation，快速结果先挂普通unlock attempt owner再FRB返回，复用原writer准入/activateUnlocked与lostACK回收；认证材料不出Rust。设置preferences_dialog.dart现quick区接真实当前库状态，quickUnlockAvailable目前只有LAContext能力不是Enabled；settings引擎不建第二host，Swift只转发。锁定页有真实配置才加Touch ID动作，主密码始终可用，取消/失败不反复弹框、不暴露cleanup。补冷启动精确协调/外部改密及正确profile真机验收，固定30/37、7未完成。不要重复开发本轮Core/平台port，也不把ad-hoc构建当真实系统许可。

## 2026-11-02 Core快速source认证已验证

Core36定向与严格Clippy通过，见quick-unlock-source-authentication.md。普通source流程已提公共预算/快照/发布；快速认证要求Enabled+Committed，KDF后必须走Store exact-current磁盘租约再进host→config→provider delivery门，不能用缓存或仅认证前load授权。provider-only取消与所有错误回执均精确拒/回收新token，普通主密码fallback仍可。平台实际接线、70阶段Foundation/Release90共同候选证据在后续平台记录，不用本Core小项关闭F-04b；固定30/37、7未完成。

## 2026-11-02 最新已验证：配置归属、认证见证与改密撤销

已实现持久配置owner/Disabled-Enabled-RevocationPending、真实改密接受点接线；发现并修复旧主密码会话跨host重标版本漏洞。Native须在unlock前attach配置，KDF前捕获且发布session时同owner门复核；认证后bind不补权，prepare/在途/Committed/enable全程检查。所有bound改密（含None/Disabled）接受前持久推进generation，旧generation在途和未配置receipt精确清理。只有完全unbound产品改密不新增配置IO。

Core24、Native完整241（2个ignored入口由父实际调用）和全特性严格Clippy已通过；真实KDBX六场景及独立KeePass新密开/旧密拒通过。最终Foundation67/348.960s通过，证据位于evidence/quick-unlock-configuration-2026-11-02/；两轮Clippy失败及修正后的结果均保留。源码冻结后未再修改实现，不重复同一验证。见quick-unlock-configuration.md。

下一步接Native私有配置/日志scope与preauth attach、C系统原bytes回调及取消/生命周期、typed Flutter开启/禁用与主密码回退，再做正确profile的真实系统/硬件验收。仍无产品快速解锁开启、真实Keychain操作或安装，固定30/37完成、7未完成。

## 2026-11-02 最新接续：持久日志已完成有限验证

以本段更新下文历史“无跨进程日志/Swift裸delete”描述：Core持久Intent/Committed/Retired、Storage真实macOS私有文件后端和Native固定payload/owner协议已实现，Swift操作必须携带owner，无条件删除路径已删。默认16/可写16、Native provider5、macOS文件5（含父测试实际运行的三次直接退出子进程）、严格Swift注入及verifier3通过；Foundation67/338.013s、严格全特性Clippy通过。详见quick-unlock-durable-journal.md、quick-unlock-journal-storage.md、quick-unlock-keychain-ownership.md与progress.md。没有真实Keychain/生物识别/C或FRB产品接入，不设Enabled。

下一步：稳定source配置索引实现Disabled/Enabled/RevocationPending，确保同source唯一Enabled；credential version只用非秘密随机值/计数，不得把密码摘要或预KDF派生值落盘。修改主密码在接受新文档之前持久写RevocationPending，并在同Core接受门禁内禁用旧快速能力；失败保留可恢复修改，后台精确清理旧owner。enrollment receipt本身不等于Enabled。save-as新source不复制配置，普通lock不删除已登记配置。随后接C取消/原bytes系统桥、typed Flutter开启/回主密码与正确profile真机验证。固定30/37，7未完成；正式65保持。

## 2026-11-02 当前接续

Core登记所有权已实现并通过默认11/可写11及Foundation67/336.505s：随机record、exact来源/epoch/generation/revision、typed验证/幂等receipt、lock/cancel迟到清理、有界process-owned债务及foreign不误删。见quick-unlock-enrollment.md；不是inspect-only，也不设configured。下一步必须跨进程日志与稳定库身份/credentialgeneration配置owner、改密撤销，再接Native rawbytes/provider真实readback与请求取消、typed UI和profile真机。薄Swift裸delete仅在Rust证明per-request所有权后可用，不能直接满足foreign清理合同。旧创建/放弃等源码路由已清零，A-05余9入口为产品矩阵勿重复迁移；正式65不覆盖，固定30/37、7未完成。

新摘要路径独立KeePass/KeePassXC六组（三KDF×两cipher、password-only 4.1）已通过语义/历史附件/独立重存与原件不变，普通24组也另行回归通过；dev-only probe不进产品，见quick-unlock-interop.md。4.0与真实系统/生命周期不由此证明，Core登记另项见上，固定30/37、7未完成。

F-04b Rust认证材料基础已通过默认1/local-write3及Foundation67/330.509s：独立Zeroizing owner、MasterPassword/QuickUnlock/Other来源、one-shot提取、原KDF摘要解锁与readonly不升权，stage/改密不复制登记能力。见quick-unlock-authentication.md。未接Native/FRB/UI，下一步必须Core-owned准确来源/epoch/generation/revision登记与撤销/未知回执合同，再接已验证的窄OS provider/typed UI和真机profile；4.0只做头拒绝，快速路径独立互操作仍需补。勿把两底层切片声称已启用产品功能；固定30/37、7未完成。

F-04b新增独立BiometricKeyStore（DP/current-set/ThisDeviceOnly/add-only/原bytes同步借用/精确删除），strictSwift6/macOS12编译及memory-only harness、verifier3测试通过；未接产品/ABI、无真实Keychain或生物操作，单store成功不算配置完成。见quick-unlock-provider.md。后续仍须Core来源/生命周期/登记撤销、typed UI与正确签名profile真实合成库验证；不扩Swift业务。已有AppleDevelopment identity，两标准profile目录0不能推断所有Keychain不可用。固定30/37、7项未完成，正式65不覆盖。

编辑/新建亦先自动完成已提交保存；附件新增/删除与历史恢复/删除在确认时按所见exactrevision自动存旧修改再执行唯一新操作，浏览不写盘，版本变更需刷新；相关63/全量Flutter1309/analyze通过，见entry-prerequisite-save.md。三批新增前置分支尚未构建/实机联合验收，不把自动化当GUI证据；后续集中一次候选验证，正式65不覆盖，固定30/37、7未完成。

移动/回收站/批量操作入口现同样自动safe-save已提交修改，不再请用户先保存；选择/来源/会话等待后复核、失败停止及永久删除确认/备份保留。相关49/全量Flutter1287/analyze通过，新增分支GUI待补；见organization-prerequisite-save.md。后续继续编辑/附件/历史入口简化，不重复这些三路及设置入口，不声称全产品已简化完成。

当前密码库设置入口已复用原自动保存门禁，删除unsaved禁用分支与先保存提示；相关39/全量Flutter1278通过，新增前置保存分支GUI/VoiceOver待补，勿重建旧按钮。见automatic-save-before-vault-settings.md。上一提交6eab82b已修三个锁ctutils与vendor测试Tokio漏洞，在线复扫、Foundation67及24组独立保真通过，详见dependency-audit.md。正式65不覆盖，隔离89设置窗口仍为待人工朗读使用，固定30/37、7项未完成；优先继续其他入口简化/原缺口，旧文本所称已完成路径不要重复实现。

## 候选79任务流程简化接续

常驻授权action已从UI/Dart/Native实删；普通另存一次幂等finish重试；手动备份自动保存已提交exactrevision再备份；三路输出核对先原能力/自动恢复bookmark。Flutter1222/Foundation66/216.912s与79实际备份自动续存、另存冷开、6独立完整比较通过。ABI26/FRB2未变，正式65不覆盖。完整check scope失效/丢ACK桌面注入、异常“检查结果”任务重试语义仍待原A-05/B-06/G收口；不要重建已删除授权按钮。见product-operation-simplification.md，固定30/37、7项未完成。

## 2026-11-01 最新用户产品纠正（高于下面历史验收步骤）

所有功能以简洁任务流程为准，参考1Password；能安全自动完成的内部步骤不交给用户。普通解锁“四选一恢复”已删除，原件未变的已提交修改自动typed恢复+一次安全保存，失败留可用内容。真实外改才冲突，用户主动选取无原件内容后才新位置。候选78/ABI26实际验证通过；正式65未自动覆盖。见automatic-save-resumption.md、interaction-simplification.md与最新progress。旧A-05bb关联原件正常copy四选流程停止验收，不要为了旧矩阵重新增加按钮；后续对应合同从真实冲突/无原件来源验证。全产品审计4项仍在原任务范围，固定30/37、7未完成。

# Keelune V1 — 开发 Agent 执行交接

当前可勾选的实施任务和阶段进度见 [TASKS.md](TASKS.md)。每完成一项可独立验证的小任务，更新证据并单独提交、推送；不要把阶段性实现误标为 V1 验收通过。
下文 A–G 是职责分批，不要求接手者重复已完成项或机械按字母顺序开发；以 `TASKS.md` 的当前优先队列和实际阻断风险选择下一项。

## 你要做什么

在现有仓库上实现或重建一个符合 `Keelune_V1_SPEC.md` 的 Flutter + Rust 本地 KeePass 客户端。规格本身是批准的设计基线；仓库已有部分功能切片及验证记录，具体状态以 `TASKS.md` 和 `progress.md` 为准，不能推定完整 V1 已实现。

**阅读优先级**：`Keelune_V1_SPEC.md` > 本文 > 当前仓库中的旧 UI 与历史实现。当前用户明确允许：能安全复用就复用，不值得维护就重写；不要为保留旧设计牺牲目标。

## 不可更改的已决策项

2026-10-30 用户确认的实现边界：**Flutter 全部内容界面/表单/导航/交互；Rust 全部密码库业务状态/校验/修改/保存/恢复规则，通过类型化 FRB 提供能力；Swift 仅 macOS 窗口和系统能力适配**。现有 SwiftUI 设置页和 Swift 业务流程不是继续扩展的范例，须逐步迁移并删除旧路径，不能只换画面而保留两套协调逻辑。具体迁移和验收见 [architecture-boundaries.md](architecture-boundaries.md)；Native Window First 仍适用于系统窗口与控件能力，不要求内容页使用 SwiftUI。

1. 名称：Keelune；已认可的是最初深海军蓝 + 银白月牙 + 钥匙孔 + 蓝色波浪/星光的高质感图标。不要重新生成极简青绿 Logo；附带参考 PNG 是低分辨率**参考**而非正式 App Icon。
2. macOS 首发；Linux、Android 后续，整体架构通用；macOS 全 UI 以 Apple HIG 为主。**系统原生标题栏、交通灯、菜单和窗口行为优先**。
3. 2026-10-30用户反馈后采用稳定窗口尺寸：启动恢复主窗口大小，欢迎/解锁/锁定只换内容，不随状态自动resize；认证表单居中限宽，手动调整的窗口大小保留。主窗口三栏；窗口仅显示人类可读库名，不显示 `.kdbx`、Logo 或“已解锁”；不要在 Toolbar 和列表重复搜索框。
4. 技术栈：Flutter + Riverpod + flutter_rust_bridge + Rust，KDBX 第三方库 `sseemayer/keepass-rs`。不重新做技术栈优选，不自行重写完整 KDBX 引擎。
5. V1 单个本地 KDBX，主密码解锁。编辑草稿明确保存后自动安全写 KDBX；没有第二次“保存密码库”步骤。
6. 保留 KDBX 原生 `HistoryMaxItems`（新库默认 10）和 `HistoryMaxSize`（新库默认 6 MiB）；读取既有库时不覆盖原参数。
7. 自动备份新库默认开启，最多 12 份；按日常每日快照 + 高风险操作前快照，按时间分层轮换。手动备份不参与轮换。
8. 条目模板只是 UI 初始字段。收藏、最近使用为本地元数据；标签、分组、历史、回收站在 KDBX 中。
9. 保存失败保留草稿；外部修改不静默覆盖；锁定时禁用秘密操作；未知 KDBX 元数据不能默默损坏。

## 先做的事

**不要直接开始堆页面。**

1. 检查仓库内容、当前依赖/锁定版本以及现有 Flutter/Rust 桥接；列出能复用的模块与需要删除重建的旧 UI。
2. 构建兼容性 fixtures：KeePassXC 创建并含深层分组、Protected 字段、附件、历史、TOTP、回收站、标签的 KDBX；验证 Rust 读取→修改→加密写入→KeePassXC 再读取。
3. 确认 Rust 后端能在不丢失未知数据的前提下实现目标操作；凡 KDBX 4.1 写入不安全的情形进入明确的只读/阻断策略。
4. 建立 macOS 原生窗口宿主和最薄的跨平台抽象，之后才进入 Flutter 三栏 UI。
5. 用真实 macOS 运行截图和 P0 测试来驱动迭代，不以 mockup、DIL 演示、Widget 单测代替实机验收。

## 初始模块拆分（以职责而非文件数为准）

```text
app/
  ui/                      # Flutter Widgets, design tokens, navigation, drafts
  application/             # Riverpod state, ActionRegistry, command orchestration
  bridge/                  # typed FRB contracts and adapters
core/
  domain/                  # Vault/Entry/Group/History models and invariants
  services/                # unlock, generator, TOTP, mutation, persistence, backup
  infrastructure/kdbx/    # thin keepass-rs adapter, no second KDBX engine
platform/
  macos/                   # native NSWindow/Toolbar/Menu/FileCoordinator/security
  capability_interfaces/  # capabilities for later Linux/Android
```

此目录只是建议；已经存在更清楚的模块划分可沿用。

## 实施批次与每批交付

- **A — 核心可靠性**：真实 KDBX 读写、元数据与未知字段往返、安全保存、错误类型、测试报告。
- **B — macOS 窗口 + Shell**：原生标题栏/Toolbar/Menu、主题/Accent、三栏/窄窗、搜索与键盘选中、实机截图。
- **C — 单条目闭环**：创建/编辑草稿、Protected 字段、附件、历史，成功/失败场景。
- **D — 内容组织**：分组、标签、收藏、最近、回收站、多选、批量事务、Undo/Redo。
- **E — 备份与冲突**：自动备份份数/时间轮换、恢复、外部修改发现、故障注入。
- **F — 实用工具/设置**：安全随机密码生成器、TOTP、独立设置窗口、条件性生物识别。
- **G — 验收**：Apple HIG 真机、KeePassXC 跨客户端互操作、P0 验收矩阵。

每批完成时输出：变更的路径、已验证的行为、测试结果、真实截图、尚存风险；不把构建成功当成产品完成。

## 开发 Agent 禁止行为

- 不得改品牌风格为青绿扁平；不得制造假的 macOS 标题栏/交通灯。
- 不得显示 `.kdbx` 扩展名或“已解锁”作为正常状态的固定标题信息。
- 不得把 `HistoryMaxSize` 取消或替换成自创的附件上传限制。
- 不得把自动备份变回“每次保存就备份”；默认不采用机械最近 N 次备份轮换。
- 不得自动将既有库的 KDBX 元数据改成 Keelune 默认值。
- 不得把用户每次浏览、收藏、最近使用写回 KDBX。
- 不得以“已经显示 UI”为由声称数据保存/恢复已打通。
- 不得记录主密码、OTP 秘钥、Protected 值到日志/Crash 事件或应用配置。
- 不得绕过外部修改冲突检测或静默覆盖原文件。

## Definition of Done

`Keelune_V1_SPEC.md` 第 15 节中所有 **P0** 测试通过，KDBX 往返测试与保存故障注入有可复现报告，macOS 原生窗口和完整流程能在实机稳定运行；其余风险已在 Release Notes 中披露。否则只称为阶段性实现或技术预览。

## 当前交接快照（2026-11-01）

### 已验证完成

| 阶段 | 状态 |
| --- | --- |
| A-03 KDBX 互操作矩阵 | 完成：深层分组、附件、历史、TOTP、标签、回收站、XC 4.1 四凭据、XC 重存 18 组 KDF/cipher |
| B | 深色/全屏/高对比主题/150% 缩放/语义/live region/快捷键/方向键/焦点顺序；B-06ai 原生搜索 AX 名称及锁定撤销通过，VoiceOver 仍缺 |
| C | 新建与既有条目字段/附件原子提交、任意模板字段增删/撤销及实机保存通过；C-06 已收口，完整 P0/Sandbox 仍归 G 阶段 |
| D | 分组闭环、标签继承/编辑/筛选、收藏/最近、批量回收站/移动/标签/复制、撤销边界；D-07多选及D-05持久化逆向事务已通过；19场景126独立快照、实机18份完整比较与Release27交付见structural-undo-acceptance.md |
| E | 自动备份、浏览、校验、恢复、失败矩阵、冲突 |
| F-01/F-02/F-04 | 密码生成器、TOTP、生物识别条件性不启用决策 |
| G-02a–f | 证据索引、安全/性能审计、全量验证入口、12 张截图、Release 归档/签名校验 |

### 仍未完成

- **A-04已于2026-10-31通过有限关卡**：四模式×8阶段32例、当前ABI10资格、独立保真/未知拒写、ENOSPC/外改/备份失败及pre/post主GUI组合，见A04-write-recovery-acceptance.md。不要重复旧泛化缺口或新增算法×阶段×GUI笛卡尔积；完整G关仍开放。
- **A-05**：单静态库FRB已接HostState、列表/分组、详情/字段、历史/附件/TOTP/生成器、修改/普通保存/主密码及条目工作区等合同；旧详情/字段待迁说法已过期。main ABI17，普通另存/文件切换及备份浏览/校验typed、所见文件/目录/revision恢复保护见typed-backup-browser-contract.md。普通/恢复解锁已由A-05ao/ap迁typed；整库备份恢复及已保存记录清理已由A-05aq/ar迁typed并删除Swift旧路由；创建、私有恢复副本/记录管理/导入仍待收敛，普通另存与文件切换已由A-05ax验收；Swift平台能力保留。具体以frb-gap.md与最新进度为准，父项未关闭；
- **B-06**：PRD逐屏视觉与旧入口清理、真实VoiceOver/完整焦点链仍缺；B-07于2026-10-31完成Riverpod/ActionRegistry有限闭环，见command-registry-acceptance.md；
- **D-06** 已补齐：收藏/最近使用逐页读取全库摘要；真实 GUI/Sandbox 验收仍归 G 阶段；
- **F-03/F-04b**：设置功能入口已实现，当前库设置四类有限故障/接受前冲突已由F-03x/y完成；仍缺主密码GUI完整失败/冲突、设置持久化联合复核及真实辅助功能；快速解锁仍有规格§3.3可选择实现与当前禁用决策的差距。不要把旧“设置未实现”重新列为开发任务；
- **G-01/G-02**：全部 P0、人工 GUI、真实 Sandbox、完整安全/性能审计、Developer ID 签名/公证与正式安装。

需要人工/系统授权的步骤见 `blocked-acceptance.md`。

### 验证基线

```bash
python3 scripts/verify_release.py --full
```

历史完整运行结果：通过（fmt、workspace tests、Flutter analyze/test、12 张证据、clippy all-features、Foundation）；随后源码已有新的 FRB/HostRegistry 提交，不能把该历史结果当作当前 HEAD 的全量验收。最新备份切片为全量775项Flutter、最后23项视觉定向/analyze和Foundation68通过；真实恢复及最终列表视觉见typed-backup-browser-contract.md。上述仍不是完整V1验收。

### 环境注意

- 正式应用 `~/Applications/Keeplune.app` 可能正在运行；不要强制退出或修改其数据。
- 所有实机验证使用隔离 Release + 合成库；隔离 `.app` 用后终止、注销、删除。
- 不提交构建产物、真实库、密钥或凭据。

### 2026-11-01接续更新（候选55）

普通和恢复解锁都已typed，勿重写旧Swift unlock/restoreUnlock。ABI14、Native36/113/Foundation66、Flutter812及最终24/analyze；54真实恢复保存/独立完整比较与55相同Rust/Native资格，见typed-recovery-unlock-contract.md。A-05aq整库恢复已在56完成typed/冷态授权/重开，Native117/Foundation66、Flutter828及最终preferences22/analyze、exactcipher与2独立完整保真通过，见typed-backup-restore-contract.md。继续A-05打开/创建、私有恢复副本/记录管理、另存/文件切换；B/F辅助功能和完整G关仍开。固定30/37、7项剩余，正式安装版本以current-application-installation.json为准。

## 2026-11-01：已保存记录清理接续

A-05ar已完成cleanup_saved_recovery与源独占ticket，删除旧Swift清理规则；ABI14不变，Native124/Application78/Foundation66、Flutter840/analyze、57自然冗余记录冷开自动归档并继续普通解锁/最终冷开、exact归档和原cipher不变及2完整独立比较通过。见typed-recovery-cleanup-contract.md。继续创建、另存、私有恢复副本、丢弃/恢复记录管理等剩余路径；不要重写已迁的普通/恢复解锁、备份恢复与本次清理。父A-05及B/F/G仍开，固定30/37、7项剩余，正式安装见current-application-installation.json。

## 2026-11-01：附件导出接续

A-05as已交付候选58的typed附件导出，Swift旧exportAttachment业务已删；主ABI15/OutputScopePort1，readonly不需writer。Native130/Foundation66/strictClippy、Swift6四只读凭据provider、Flutter853/analyze与58真实只授权目标目录/成功/lock/冷开、独立XC字节/0600及原cipher不变通过。见typed-attachment-export-contract.md；frb-gap.md已按当前路由重列剩余创建/另存/私有副本/丢弃记录与导入/权限边界，不能据旧历史重复已迁项目。父A-05、B/F/G仍开，固定30/37、7项剩余，正式版本看current-application-installation.json。

### 最新切片 A-05at（2026-11-01）

编辑授权/重新授权已迁typed Rust，删除Swift旧生产authorizeEditing/reconcile/reauthorized业务；60实机修复设置重试资格缓存、保留接受版本，完整证据见typed-editing-authorization-contract.md。Native136/Foundation66/Flutter869与独立2产物比较通过，59失败已保留。余下以frb-gap.md当前路由为准，勿重复授权迁移；顶层仍30/37、7项未完成，完整V1不可称完成。

### 最新切片 A-05au（2026-11-01）

普通原文件的open/lock恢复状态已迁typed Rust，旧Swift检查和生产helper实删；ABI16/RecoveryReadScopePort1。Native141/Application115/Foundation66/Flutter887及61真实四状态/损坏阻断/恢复保存/清理冷开、2完整独立比较通过。下一步继续放弃票据/恢复列表/detached副本、创建/另存/导入；勿重复普通检查。见typed-recovery-state-contract.md，顶层仍30/37完成、7项未完成，V1全关卡仍未通过。

### 最新切片 A-05av（2026-11-01）

手动备份执行/检查已迁typed Rust，同一ManualBackup计划与显式absence→重试，Swift旧备份状态分支实删；ABI16保持。Native148/Foundation66/Flutter905+最终19、62真实成功/权限失败/重授权检查/明确重试/冷开与4完整独立比较通过。普通SaveAs、创建、恢复副本/票据/列表、导入继续按frb-gap当前路由推进，不重复手动备份。见typed-manual-backup-contract.md，固定30/37完成、7项未完成，全V1仍未通过。

## 2026-11-01：候选76接续

A-05bm普通writer已统一typed授权/确认/claim，旧Swift bind/state仅内部harness；A-05bn首次普通unlock返回前由Rust attempt拥有receipt，readonly/no grant均可按clientticket精确回收未知响应，ABI25/FRB2。Native11/Foundation66/Flutter1162及76首次保存、lock/reunlock、冷保存/独立完整比较通过；正式65不变。详见typed-unlock-attempt-contract.md。下一批集中已有A-05bb恢复副本关联/脱离来源全产品故障矩阵，复用现有fixture和一次构建，勿继续拆新顶层清单。完整3组9入口及V1 30/37、7项未完成保持。

## 2026-11-02 最新补充：主密码入口的已提交保存接续

主密码入口复用既有前置safe-save门禁，确定Dirty才按exactrevision保存一次，随后typed同session/revision Clean核对才开空表单；未提交草稿/不确定态不提交，保存失败或外改保留内容，锁定后不续开。新增Widget7项，相关42/全量Flutter1316/analyze通过；误列不存在测试路径的初次命令及修正证据如实保留，见[交互简化记录](interaction-simplification.md)。未构建/实机验收或更新正式应用，顶层仍30/37、7未完成；后续统一候选补联合实机验收，不重复本切片单元流程，不声称全产品已复查完成。

## 2026-11-02 用户优先级：暂停旁白专项验收

用户明确认为暂时不需要旁白。停止重复VoiceOver/字幕探测，不为本轮快速解锁接入启动旁白；保留既有语义与人工外观菜单朗读证据。原PRD完整辅助功能验收记为暂缓而非完成，优先核心流程、视觉与保存。详见settings-keyboard-focus.md。

## 2026-11-02 typed快速解锁接入（有限验收）

见typed-quick-unlock-contract.md：产品查询/开启/关闭/取消/认证复用、冷协调、活动债务重试、设置展示标识与锁页稳定位置已实现。Foundation70/291.093s、Native252/4 ignored、最终Flutter125/analyze、Release91有限GUI通过；全量1348在最后小修之前。真实Keychain/生物识别仍未验收，不重做typed管线，F-04b保持开放。app正常退出后注销/移Trash，正式65不更新。用户暂缓旁白专项，优先核心流程/视觉/保存；顶层30/37、7未完成不变。

## 2026-11-02：副本失败提示单一主操作

普通另存/恢复副本确认可打开后，弹窗已合并重复open/finish选择；未尝试打开显示“打开已保存副本”，真正打开失败显示“重试打开”。不重复创建/收尾，377相关及最终17/analyze通过；新分支实机矩阵仍缺，不重复实现。见product-operation-simplification.md末节。顶层30/37、7未完成，旁白专项暂缓，正式65未更新。

## 2026-11-02：副本接纳失败终态修复

副本open平台能力会消费请求/reset/sourceChanging后才返回文件读取失败。Flutter现按operation处理saved_not_opened，不被旧selection门吞掉，也不显示旧请求无效重试；保留现有打开库入口。fixture已按真实顺序修正，19项含锁定迟到/analyze通过，未做新GUI。先前上一节“真正失败后重试打开”的描述由此修正，勿恢复旧按钮。详见product-operation-simplification.md末节，30/37、7未完成。

## 2026-11-02 用户明确移除旁白：以本节为准

VoiceOver专用支持及朗读验收已移出V1，替代此前暂缓，不再阻断发布。已删自定义原生AX树/parent重定向和设置引擎启动预热；保留原生语义、密码安全、键盘/焦点、缩放/对比度。SPEC UI-03、AGENTS、TASKS当前缺口及发布脚本已同步；历史记录不再安排旁白任务。Native输入焦点smoke、Release93编译/ad-hoc Sandbox签名通过，未做删除后GUI或更新正式65。

92隔离仅实际普通解锁/另存取消通过，路径弹层自动化未完成，无副本保存。应用菜单退出未结束进程，已请求人工取消面板并退出；不能强制退出或删除运行的helper。93构建app已注销移Trash，92运行helper待清理，合成库/容器/归档保留。固定30/37、7未完成。详见evidence/remove-voiceover-2026-11-02/。

## 2026-11-02 Release93联合有限实机（最新）

删除旁白后的普通主密码、按需设置/独立关闭、单面板另存并自动切锁定副本、冷开副本解锁、⌘F筛选/⌘L锁定、1120/900/700三布局及700窄窗锁定/解锁保持通过。XC简单两条目完整规范化比较与参数一致、原cipher不变、输出0600，样本无历史/附件。未注入最近副本异常分支，完整故障矩阵仍缺。92/93两个helper均已正常退出注销移Trash（先前待清理已解决），容器/库保留，正式65未动。证据evidence/release93-product-2026-11-02/；30/37、7未完成。

## 2026-11-02 G-02 Dart托管依赖扫描

新增verify_dart_dependency_audit.py（开发环境PyYAML），39个公共hosted锁定包OSV Pub在线完整扫描0命中，7个SDK包未覆盖。6回归拒绝抑制/来源漏扫/分页漏读/旧绿残留与输入变化。依赖和锁未改，无构建或正式更新，证据dependency-audit.md及evidence/dart-dependency-audit-2026-11-02/；不重复已完成扫描替代下一步SDK/engine/原生框架与应用自身安全审计。G-02保持开，30/37、7未完成。

## 2026-11-02 最新用户要求：实现优先，用户自行验证

停止主动测试、静态检查、构建、GUI验收和专项审计；后续直接实现，除非用户重新要求不恢复验证。任务标“已实现，待用户验证”，每任务仍小步提交。此要求覆盖旧自动验收顺序，不能因为未跑验证再次停下反复询问。保留所有业务/安全边界，不自动更新正式应用。当前源码版本号94但未构建Release94；最后可用归档仍93。固定30/37已验收、7项未验收保持，不把新增未验证实现当作已验收。

## FRB panic实现交接（用户自行验证）

frb_handler.rs已接生成器静态handler，panic_boundary共用C/FRB撤销，private marker防二次全host drain。不要恢复默认handler或只用NoOpListener替代编码脱敏。ABI27/FRB2不变，尚未构建/交付新应用；用户要求停止验证，后续只推进实现。

## 设置自动核对实现交接（用户自行验证）

SettingsWindowHost + settings_window.dart已接偏好/备份位置写入receipt与一次自动核对。正常偏好三键{preferences,presentation,operation}，位置两键{presentation,operation}；snapshot包含窄receipt。不能恢复裸旧ACK或按值相等就误认本次成功。源版本94未构建，用户自行验证；自动继续目标不代表恢复测试/构建授权。

## 保存前按需续权（未验证实现）

main.saveCurrentSession统一原6处safeSave调用；bridge.safeSaveVault在冻结revision后获取scope，仅save_scope_unavailable且Rust保存尚未调用时执行一次renewAuthorization回调。回调通过现有typed编辑授权，并在前后查Rustrevision/needsRecovery；bad scope/未知提交结果不续权或重写。用户要求后未跑任何验证，旧测试调用顺序可能需用户自行核对。不要自动恢复测试、构建或GUI；保持实现推进，小任务提交。

## 备份设置内容简化（未验证）

PreferencesForm默认位置不再输出内部container路径，外部路径仍SelectableText；失败提示区分位置类型，Touch ID只说明当前不可用。未改实际路径/授权/备份策略，未运行验证。继续遵守实现优先及用户自行验证；不要为了旧UI断言恢复内部路径常驻显示。

## 已保存内容刷新补救（未验证实现）

main.reloadSavedContent是已确认写入后的显示重读流程，只读当前Rust会话分组/列表/详情，不重做修改或保存。结构历史与主密码保存后的读取失败先自动用一次，仍失败才显示已有错误区的“重新加载”。清除会话/关闭提示撤动作，operation/session变化撤旧结果。没有验证，继续用户自行验证政策，不以此关闭父验收。

## 2026-11-06 分类图标视觉语言

用户确认全平台采用截图中彩色圆底、填充图形的方向，但不整体切换到 MD3。共享 `KCategoryIcon` 用配对语义色，工作台 Token 页可比较桌面/iOS/Android、深浅主题与增强对比。正式页面迁移须按类别逐项判断，不用彩色分类图标替换命令或条目身份头像。已实现，待用户验证。

## 2026-11-06 LightUI 原型交接

独立框架在 `tools/lightui`，不连接 Keeplune 业务。三端宿主、共享控件、固定依赖获取脚本、核心检查和 Flutter Release 对照见其 README。macOS 本地预览目前可运行；Android APK 与 Linux 二进制在忽略的构建目录。性能采样口径不同，不能按 p95 比值宣称优势或跨端等效。用户尚未验收；不改变 V1 状态。

## 2026-11-06 Keelune UI 欢迎页

`tools/lightui` 现以 Keelune 命名本地 macOS 预览，默认渲染共享欢迎页；旧千行样例留作性能负载。共享 Theme/Role 已覆盖标题、说明和主次动作。打开/新建只输出事件 ID，文件选择、Rust 会话、最近库和错误续接尚未接线。详见 README；不要把此原型当作正式 Keeplune 业务迁移或 V1 验收。

## 2026-11-06 Keelune UI 框架继续项

当前工作在 `tools/lightui`：欢迎页默认展示，千行样例保留作历史性能负载。共享树增加 Center/Image/语义投影，Android 字体与安全区/触摸滚动、macOS 辅助功能子节点已接线。下一步优先验证 macOS 系统语义和 Android/Linux 适配、文字按真实字体换行与缩放、按钮状态和业务动作端口；不能把旧性能结果套到新版。README 记录现状。原型尚未完成用户提出的基础功能完善目标。

## 2026-11-06 Keelune UI 欢迎页继续记录

新增按宽度换行和测量高度、桌面悬停、禁用命中；macOS 原生透明语义控件经 System Events 查到两个中文按钮。Android 中英文字体/图像已截图核对，Linux Xvfb 已见 GL 帧。下一步是 Android/Linux 系统语义、原生输入/文件动作与 Rust 合同、跨端大字实际视觉和当版性能。当前目标仍未完成。

## 2026-11-06 Keelune UI 三端语义交接

Android 语义改由透明 Button/TextView 与共享快照定位，`uiautomator` 有四个中文/品牌节点；Linux GTK 透明控件经 `tests/linux_a11y.py` 的 AT-SPI 查询，两个按钮均为 push button。Android 系统字号 1.5 倍截图已核对。当前性能数据需按各自计时区间解读，不把数值比例当优势。后续继续正式打开/新建动作、准确文字整形和真机验收。

## 2026-11-06 品牌图采样

`tools/lightui/skia/skia_canvas.cpp` 的图片缩放改用线性过滤和线性 mipmap；默认 `SkSamplingOptions()` 在当前 Skia 为最近邻。三端构建及 Android 截图核对完成，正式产品资源未改。

## 2026-11-06 动作与主题交接

`tools/lightui` 共享动作有序入队，取消/换树撤销；Theme 深浅配对由三端系统偏好驱动。Android 状态栏背景及图标已随主题，深色截图在忽略的本地 build。当前打开/新建动作仅到 UI 事件边界，正式文件授权与 Rust 流程仍待接；不要把可点击原型当作已完成业务。

## 2026-11-06 图标边缘与滚动交接

原型图标通过 `tools/lightui/generate-mark.sh` 从品牌主图重生为 512px，Android 启动会刷新缓存文件。macOS Scroll 事件重排原生语义按钮，修复矮窗滚动后命中位置滞后。Mac 本地预览已启动、Android 模拟器已安装新版；两端截图位于忽略的 `tools/lightui/build`。位图在 1× 缩放下仍可能显像素边；若要彻底消除，应重新设计高质量矢量或更干净的主图。

## 2026-11-06 Flutter 设计路线交接

用户确认产品名为 **Keelune**；仓库中残留的 `Keeplune` 类名、包名与应用路径是历史标识，不能当作新产品名或未经核对直接改动安装身份。用户决定停止 C++/Skia 应用框架路线，继续以 Flutter 构建应用内容 UI。Apple 式布局/窗口秩序 + MD3 配对色/填充分类图形的已确认方向、跨平台约束、候选值与正式产品迁移差距，集中见 `docs/design/FLUTTER_DESIGN_HANDOFF.md`；稳定规则仍以 `docs/design/KEEPLUNE_UI_GUIDE.md` 为准。`tools/skia_gallery` 与 `tools/lightui` 只作历史实验，之前未完成的 LightUI 任务不再作为实施队列。此次仅整理文档，未改产品代码、未构建、未安装。
