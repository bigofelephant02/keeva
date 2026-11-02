# 平台接口与应用层注入迁移

2026-11-02。架构实施清单，不是另一份UI规范；UI唯一入口为[UI指南](../design/KEEPLUNE_UI_GUIDE.md)。本轮建立最小可用接线，不宣称全部平台已支持。

## 固定边界

页面 → 跨平台应用用例接口 → Rust业务接口及平台能力接口 → 注入的实现。

Flutter应用用例不按操作系统分叉。平台选择只在composition启动装配；字体/输入密度/导航呈现属于UI适配。Rust决定密码库、认证、修改、保存与恢复状态；Swift/Kotlin只承载系统能力。禁止以Android独立页面或业务副本绕过边界。

接口应按能力分组、参数/结果类型化，不向页面暴露invoke(method, Map)、文件路径假设、bookmark或URI。取消与失败分开；未实现返回unsupported，不能返回伪成功。平台文件访问返回不透明能力标识；Android SAF是否支持安全写入需验证，不假定它等同POSIX目录或可原子替换文件。

能力声明用于呈现可用性，不是安全授权。关闭/切换/异步结果仍遵从现有session/epoch/operation撤销与保存保护。平台不能绕过Rust准入。

## 当前实现

- `lib/platform/contracts.dart`：纯Dart接口与DTO，PlatformServices、CoreRuntime、VaultLocations、PlatformFailure。
- `lib/platform/composition.dart`：唯一平台实现选择及Riverpod provider；主入口显式注入，测试可override。
- `lib/platform/macos_services.dart`：macOS旧通道的兼容适配器，读取/解析结果与异常；Rust加载移出页面启动代码。
- `main.dart`的打开、重开、关闭、最近记录读取/清空通过注入接口；原operation检查和mayLeave保存保护保留。
- Android通过组合根注入DocumentFiles与CoreRuntime，共享VaultEntryUseCase/DocumentVaults负责新建、打开、解锁与锁定；不复制Swift编排。旧macOS完整工作区仍沿原接线运行，后续按页迁移，不能宣称两端所有旧调用已统一。
- `platformCall`暂把类型化错误翻译回旧页面的PlatformException，后续提取应用用例时删除。旧CoreBridge还组合了系统能力与历史Rust接线，不是目标接口的终态。

## 按页面推进TODO（固定10组，不与V1顶层验收混算）

| 组 | 页面/能力 | 现有入口 | 待实现与验证 |
| --- | --- | --- | --- |
| P01 | 欢迎、最近库 | open/openRecent/closeSelection/recentVaults/clearRecentVaults已适配 | 两端欢迎页记录/单条forget已接入；Android用例通过DocumentFiles加载/重开/移除；macOS旧应用用例仍待统一；取消不换库、失效重选 |
| P02 | 解锁、锁定 | prepareUnlock/activateUnlocked/endUnlockEditingScope、lock/revokeUnlocked；typed Rust unlock | 提取Authentication用例和访问租约接口；全部调用迁移；取消/锁定/切库时撤销迟到结果；错误/恢复规则仍属Rust |
| P03 | 新建库 | prepareCreationScope/renewCreationScope/activateCreatedVault/endCreationScope | 输出位置能力与Creation用例；取消不创建；创建成功回执与既有Rust规则复用 |
| P04 | 主窗口/生命周期 | interfaceState、navigationLocation、windowPaneWidths、原生事件 | WindowHost、LifecycleEvents接口；订阅释放、后台锁定；桌面菜单/窗口可选，手机不伪实现窗口 |
| P05 | 详情、复制、网址 | clipboardContext/copyText、openPreparedWebsite、secure_input | Clipboard、ExternalLink、安全输入能力；作用域/过期保护；URL业务校验在Rust；平台只执行 |
| P06 | 编辑、保存、文件授权 | selectVaultWriteScope/adoptEditingAuthorization/saveScopeIdentity/refreshSavedLocation | Save用例及FileAccess租约；平台只提供访问，Rust负责冲突/保存/恢复；Android SAF故障与耐久性验证 |
| P07 | 附件、二维码 | stageAttachment/discardStagedAttachment、prepareAttachmentExportScope、select/pasteTotpQrImage | ImportExport、ImageInput能力；相机作为可选能力；取消/权限撤销/明文临时文件生命周期 |
| P08 | 备份、恢复、另存 | backup/recovery/sessionCopy各scope与completion接口 | 分别提取应用用例，复用Rust事务票据；平台只选址/访问，不复制Swift业务流程到Kotlin |
| P09 | 设置、快速解锁 | preferences/setPreferences、quickUnlockContext、keychain provider | Preferences、ProtectedKeyStore、Biometric能力；注册/撤销属Rust；系统认证取消和不可用统一结果 |
| P10 | 宿主启动与依赖 | CoreRuntime；macOS process库；Android目录初始骨架 | Android动态库加载/打包与原生通道实现；iOS等按需求；API26+模拟器；测试注入/入口生命周期；Settings独立入口纳入装配 |

库内条目、分组、历史、生成器、TOTP、保存/恢复判定等是共享业务，不新建“平台业务”接口。现有typed Rust桥接保留，并通过应用层接口逐页收拢。

## 每页完成条件

1. 页面的行为只有一份，依赖应用用例接口；没有新增平台业务分支。
2. 该页需要的平台调用进入适配器；删除对应旧直调，不用通用MethodChannel接口假装收敛。
3. 使用合成数据定向检查取消、错误、迟到结果和能力缺失；仅测本页相关风险，不反复跑全库。
4. macOS运行检查，Android在能力实现与API26+环境就绪后检查真实输入/返回/安全区。
5. 记录实现与验证状态。代码完成、构建成功、用户视觉确认分别标记。

缺失能力只列TODO，随着页面实现。当前仅基础接线完成，P01–P10均未整体验收。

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
