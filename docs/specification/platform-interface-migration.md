# 平台接口与应用层注入迁移

本页记录架构迁移与代码现状。视觉与交互基准见 [UI 指南](../design/KEEPLUNE_UI_GUIDE.md) 和 Keelune 设计稿。以下十组用于逐页跟踪，独立于 V1 的 37 项顶层验收。

## 固定边界

职责以 [第一原则](architecture-boundaries.md) 为准，切片核对与交接以 [变更门禁](change-gates.md) 为准。本页只记录实际接线、欠账和平台能力，不另立规则。当前视觉基准为 [统一 H5](../design/reference/keelune-review.html)，旧 Flutter 设计工作台已废弃。

## 当前页面与能力清单

以下按当前迁移进度更新。源码可达与共用不代表实机已验证。2026-11-10 已构建并启动 Android Release。完整解锁待用户操作验证。

| 组 | 页面与功能 | 当前代码 | 剩余处理 |
| --- | --- | --- | --- |
| P01 | 欢迎、打开、切库、启动重开 | 欢迎与解锁共用 VaultAccessPage。候选接管后由 Rust 更新最近库索引并保留二十条。库标题和已知格式存入同一索引，平台提供私有目录及文件访问引用。启动仅尝试第一条，旧索引仍可读取。未确认的旧授权在替换前重试撤销 | 最近列表和库信息浮窗已进入 macOS 本地 Release，实际窗口、开库与重启待用户验证。Linux 和 Android 已接入同一接口，未实机验证 |
| P02 | 主密码解锁、锁定、自动恢复预检 | Rust 决定恢复预检后的动作，并统一锁定时的会话撤销。两类宿主均保留已选来源，Flutter 负责认证交互和工作区发布。切到后台保留已解锁会话，并撤销在途认证 | 两类宿主仍分别准备文件授权、刷新加密源和交接回执。macOS 待验证锁屏、休眠、后台、空闲、安全输入及撤销失败后重开。Android 已接入恢复目录读取，清理及恢复写入待接入 |
| P03 | 新建密码库 | 共用 Flutter 表单、提交和重试结果、撤销回执及创建后的授权交接。macOS 与 Linux 注入目标选址 | 两类宿主均在表单提交期间接管并触发解锁，仍分别绑定宿主生命周期。macOS 待验证取消、授权续期、接管失败和重新打开。Android 尚未注入创建能力 |
| P04 | 主窗口、菜单、导航与生命周期 | 共用响应式工作区与命令表。macOS 系统菜单及标题经类型化窗口接口，其他宿主使用 Flutter 顶栏。共享控制器管理会话发布、初始化与清理 | 栏宽目前由 macOS 与 Linux 分别持久化，待迁入 Rust 共享存储。macOS 待验证菜单、快捷键、宽窄重排、窗口活动与迟到授权事件 |
| P05 | 侧栏、收藏、搜索、列表、详情、复制与网址 | 共用工作区。收藏和浏览位置按接口注入。敏感复制要求可撤销授权，网址由宿主消费 Rust 一次性许可 | 继承标签去重和来源优先级仍在 Flutter，待由 Rust 输出。macOS 核对视觉、分页、键盘、自动清除与系统浏览器 |
| P06 | 条目编辑、分组、回收站、生成器、当前库设置和主密码 | 共用 Flutter 表单与类型化 Rust 修改。保存要求原版本与文件授权 | 生成器选项校验在 Dart 与 Rust 重复，短语分隔符仅接独立入口，待统一。macOS 核对保存故障、冲突及主密码修改。Linux 产品装配暂未注入普通与恢复写入工厂，Android SAF 回写待接入 |
| P07 | 附件、历史、验证码与二维码 | 共享弹窗和当前工作区。附件选择、导出和二维码图像通过平台能力，验证码校验及历史修改由 Rust 处理 | macOS 验证文件面板、弹窗关闭后的撤销及图像权限。Android 未注入附件导出，二维码图像适配目前只注入 macOS |
| P08 | 自动备份、已提交修改接续、外部冲突 | Rust 决定轮换和事务。两套入口共用接续保存及仅提供退出的冲突对话框。手动备份、备份浏览、KDBX 导入与导出、CSV 导出、另存和恢复副本均已撤下。已移除无调用的显式丢弃 Rust 接口 | macOS 待验证权限失效、事务接续和退出。文档宿主尚未注入应用退出能力 |
| P09 | 应用设置、备份目录与快速解锁 | 宿主显式声明设置呈现位置。独立窗口与内嵌设置共用 Flutter 表单、保存状态、读回确认和备份位置操作。macOS 额外校验窗口和操作回执。平台提供目录选择与生物识别 | macOS 待验证窗口焦点、目录权限、回执丢失后的读回和生物识别取消 |
| P10 | 宿主启动、遮蔽输入与依赖 | 启动要求注入真实 Rust 运行时和文件能力。macOS 启动明确等待作用域宿主确认，并独立读取应用设置。macOS 与 Android 注入系统安全输入，Linux 调用该能力时明确失败 | macOS 验证焦点、输入法、锁定清空和系统菜单。Linux 安全输入待接入，Android 原生安全输入待用户验证，Windows 与 iOS 无产品 runner |

十组均待当前版本的用户验证。先完成 macOS 的界面与安全门禁，再接其他宿主的缺失接口。历史合成验证继续作为对应提交的证据。

### 会话入口现状

主窗口通过 [统一入口合同](../../apps/desktop/lib/application/vault_entry_binding.dart) 接入两种文件来源。打开与启动重开共用 [打开流程](../../apps/desktop/lib/application/vault_open_flow.dart)，解锁、恢复续存、工作区初始化、锁定及冲突退出共用 [会话控制器](../../apps/desktop/lib/application/window_session.dart)。两种来源共用表单、选择意图检查、创建目标保留规则及接管流程。

系统文件授权与文档密文暂存仍需各自提供来源准备、文件授权交接和资源撤销。后续核对 [系统授权接线](../../apps/desktop/lib/application/scoped_vault_source.dart) 与 [文档来源接线](../../apps/desktop/lib/application/document_vaults.dart) 时，应区分原子能力差异和重复的应用流程。特别检查文档创建目标状态、认证失败后的宿主关闭，以及系统窗口退出时的会话许可。以上实现待用户验证。

## Rust 接口与宿主能力盘点

当前 [Flutter–Rust 桥接源文件](../../crates/vault_native/src/api.rs) 包含启动、查询、命令、回执及撤销函数，C ABI 单独维护。按产品用途分组如下。

| 业务 | Rust 接口 |
| --- | --- |
| 启动与会话 | `unlock_vault`, `prepare_unlock_attempt`, `claim_unlock_attempt`, `close_unlock_attempt`, `abandon_vault_unlock`, `bridge_abi_version`, `host_state_typed`, `create_document_host`, `close_document_host`, `lock_vault_sessions`, `open_document_source` |
| 最近密码库 | `recent_vaults`, `remember_recent_vault`, `name_recent_vault`, `startup_recent_vault`, `vault_source_format` |
| 应用设置与备份位置 | `app_preferences`, `update_app_preferences`。系统备份目录通过 C ABI 的 `kl_backup_location_read`、`kl_backup_location_write` 使用同一 Rust 存储 |
| 创建与恢复 | `restore_vault`, `abandon_recovery_unlock`, `cleanup_saved_recovery`, `query_recovery_state`, `plan_unlock_recovery`, `prepare_vault_creation`, `query_vault_creation`, `run_vault_creation`, `cancel_vault_creation` |
| 内容查询 | `query_entry_field`, `query_attachment_text_preview`, `query_entry_history_page`, `query_history_detail`, `query_history_field`, `query_entry_attachments`, `query_entry_page`, `query_vault_settings`, `query_entry_detail`, `query_group_page` |
| 内容修改 | `commit_entry_workspace`, `discard_staged_attachments`, `query_structural_history`, `execute_structural_history`, `mutate_entries`, `mutate_group`, `mutate_metadata`, `mutate_entry_content`, `empty_recycle_bin`, `entry_template_fields`, `check_draft_field`, `check_vault_metadata`, `mutation_retry_action`, `accepted_mutation_revision` |
| 授权与保存 | `query_session_write_state`, `query_save_state`, `change_master_password`, `safe_save`, `authorize_vault_editing`, `confirm_editing_authorization`, `abandon_editing_authorization` |
| 生成器、验证码及系统交接 | `generate_password`, `generate_passphrase`, `generate_standalone_password`, `generate_standalone_passphrase`, `prepare_entry_website`, `validate_totp_uri`, `query_entry_totp`, `export_entry_attachment` |
| 生物识别快速解锁 | `query_vault_quick_unlock`, `enable_vault_quick_unlock`, `disable_vault_quick_unlock`, `cancel_vault_quick_unlock`, `quick_unlock_vault` |

以下状态以 [产品装配](../../apps/desktop/lib/platform/composition.dart) 和对应宿主的能力注入为准。已接表示源码中存在产品接线，运行与实机表现由用户确认。

| 平台能力 | macOS | Linux | Android |
| --- | --- | --- | --- |
| Rust 运行时、打开和重开 | 已接，文件面板与安全书签 | 已接，本地文件 | 已接，SAF 与加密暂存 |
| 新建文件授权 | 已接 | 已接 | 缺 |
| 恢复目录读取与清理 | 已接 | 已接 | 读取已接，清理未接 |
| 普通写入、恢复写入及附件暂存 | 已接 | 适配器存在，产品未注入两类保存工厂 | 缺 SAF 安全回写及附件暂存 |
| 附件导出目标 | 已接 | 已接 | 缺 |
| 安全输入 | 已接 | 缺 | 原生遮蔽输入已接，待用户验证 |
| 剪贴板、清理与打开浏览器 | 已接 | 已接 | 已接 |
| 二维码图像读取 | 已接 | 缺 | 缺 |
| 应用偏好、收藏和浏览位置 | 已接 | 已接 | 已接 |
| 备份目录 | 独立设置窗口已接 | 内嵌设置已有类型化入口，宿主能力未注入 | 同 Linux |
| 生物识别与安全凭据 | 独立设置窗口和快速解锁已接 | 缺，内嵌设置接线待补 | 同 Linux |
| 锁定事件与后台撤销 | 已接系统事件和共享后台撤销 | 已接 logind 和共享后台撤销 | 已接熄屏和共享后台撤销 |
| 应用退出 | 已接 | 缺 | 缺 |
| 导航与窗口布局 | 系统菜单、独立设置窗口、分栏存储已接 | Flutter 顶栏、内嵌设置和分栏存储已接 | Flutter 顶栏和内嵌设置已接，分栏存储未注入 |

Linux 具备部分写入底层代码，完整产品写入仍待接线。Android 的文件选择、恢复目录读取及安全输入已有接线。KDBX 导入导出、CSV 导出、手动备份、备份浏览、另存和恢复副本不列入能力需求。

### 本轮代码清理与验证

已下线的密码库操作在正式 Flutter、Rust 桥接和 macOS 通道中无对应业务入口。上表列出 14 组平台能力，macOS 均有产品接线。创建授权在精确撤销旧解锁回执时保留，显式清理剪贴板会撤销旧令牌。

历史切片的轻量验证包括 Flutter 启动、保存、恢复、快速解锁和剪贴板定向测试，Rust 文档解锁、工作区与快速解锁定向测试，以及 macOS 本地 Release 构建。原生剪贴板探针使用独立的合成粘贴板，确认所有权、遮蔽标记、写入时间窗口和实际过期。原生授权交接和用户操作仍待实机确认。上文新增的共享接线待用户验证。

### 宿主接线入口

| 平台 | Flutter 适配 | 原生入口 | 后续定位 |
| --- | --- | --- | --- |
| macOS | [宿主服务](../../apps/desktop/lib/platform/macos_services.dart) | [应用代理](../../apps/desktop/macos/Runner/AppDelegate.swift)、[主窗口](../../apps/desktop/macos/Runner/MainFlutterWindow.swift) | 以当前 macOS 接线为基准，由用户确认流程及授权撤销行为 |
| Linux | [文档适配](../../apps/desktop/lib/platform/linux_documents.dart) | [Linux runner](../../apps/desktop/linux/runner/my_application.cc) | 普通和恢复写入工厂从产品装配接入。安全输入、目录选择、应用退出等能力由宿主提供 |
| Android | [文档适配](../../apps/desktop/lib/platform/android_documents.dart) | [MainActivity](../../apps/desktop/android/app/src/main/kotlin/dev/keeplune/keeplune/MainActivity.kt) | 核对普通解锁，再接创建、授权回写及附件输出 |

## 历史记录

以下内容记录当时的迁移切片。当前行为与范围以上表为准。

## Android版本基线

用户要求最低API26（Android8.0）；截至2026年10月采用Android17正式API37，compileSdk=37、targetSdk=37。依据[Android17正式发布](https://android-developers.googleblog.com/2026/06/Android-17.html)与[SDK配置](https://developer.android.google.cn/about/versions/17/setup-sdk)。本机37.0元数据为正式17、PreviewSdkInt=0，不以37.2目录名推断正式版本。当前已创建并运行Keeplune_API_37（ARM64）；API26及其他ABI运行验收仍为TODO。

## 第一批：进入欢迎页

| 接口 | 用途 | 当前状态 |
| --- | --- | --- |
| PlatformServices.capabilities | 声明可用能力，统一入口选择是否能进入完整业务 | 已接入 |
| AppEntry | 共享启动路由；无Core时仍渲染同一个WelcomePage | 已接入，禁止按OS分叉业务 |
| VaultEntryUseCase.open / DocumentFiles.choose | 系统选择KDBX，取消不变更当前库 | Android已接入；macOS旧VaultLocations适配仍在 |
| VaultLocations.recent | 读取已添加库的名称/标识 | macOS已有；Android由DocumentFiles.recent提供；两端欢迎列表已接入 |
| forgetRecent(id) | 仅移除单条记录，保留文件与恢复资料 | 已接入两端，移除仅影响列表/持久读取授权 |
| VaultEntryUseCase.create / DocumentFiles.publish | 名称/凭据确认后选择位置，Rust创建 | Android已接入；macOS旧流程待迁移 |
| CoreRuntime.initialize | 进入解锁/创建前加载共享Rust | macOS与Android ARM64已有，懒加载不阻断欢迎页显示 |

欢迎页已在真实Android宿主显示，新建/系统文件选择/只读解锁已接入。最近列表与单条移除已接入；其他未实现能力明确保留TODO，不在产品加入示例或调试入口。

## 2026-11-02：Android新建与打开切片

- 平台端口 `DocumentFiles`：choose / stage / publish / release；只传应用私有的密文暂存定位和不透明ID，不传主密码给Kotlin。Android使用系统SAF，无全盘权限；取消返回null，错误保留明确结果。最近记录使用有界平台定位索引，Android保留SAF读取授权；移除或淘汰记录释放该持久授权，不删除文档。
- 应用用例 `VaultEntryUseCase`：open / create / unlock / lock / close。Flutter页面只依赖该用例；具体平台与动态库只在composition/适配器选取。无平台业务分支。旧VaultLocations仍为macOS兼容端口，并未伪称已删除所有旧接线。
- Rust复用CoreHost新建、KDBX生产编码、source快照和既有unlock attempt所有权。创建仅产生经过核对的私有密文候选；系统新文档写后重读SHA-256一致才返回成功。成功自动解锁。取消、切换与锁定拒绝迟到UI结果；关闭释放源与会话，不删除用户文件。
- Android私有存储适配：固定Rust1.92的std File::try_lock不支持Android，改用rustix非阻塞flock。创建新文件的发布使用renameat2 NOREPLACE，避开Android硬链接限制；事务端口新增publish_new，其他平台默认仍使用原硬链接方法，恢复资料归档的link语义未改变。
- APK Gradle前置增量编译ARM64 Rust库，变化时重建；jniLibs为忽略的产物，不提交二进制。当前开发脚本适用macOS主机、NDK28.2与API26，其他ABI/正式发布构建仍待接入。
- 当前打开为只读源：可认证、锁定、显示首批条目标题；条目详情、分页、编辑保存、备份、最近记录/单条移除仍按页面TODO。不得把此入口当作完整Android密码管理器完成。

Android文档创建采用[官方SAF新建协议](https://developer.android.com/training/data-storage/shared/documents-files)，不提供覆盖现有文档路径。写后校验不等于云盘崩溃耐久性或并发覆盖安全验收。


### 最近记录补齐

WelcomePage复用同一RecentVaultList，macOS经VaultLocations.forgetRecent、Android经DocumentFiles.recent/reopen/remember/forget访问平台定位元数据。Android仅在Rust接受选择后记入，URI去重、最多10项、最近使用前置；删除后持久化空索引。macOS仅修改既有recent.index，保留.location、恢复资料及原文件。记录不包含主密码或条目内容。关闭当前库保留记录，移除记录不关闭会话；访问失效保留记录并要求重选。
