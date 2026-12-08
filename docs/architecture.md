# 第一原则与架构边界

本文定义分层职责与平台能力清单。当前状态见[产品清单](product.md#1-功能清单)。

产品范围见 [产品清单](product.md)。界面规范见 [UI 标准](ui.md)。设计如何落实到每次提交，见 [规范索引](README.md)。

欢迎与解锁的目标接口见[解锁页接口设计](features/unlock.md)。[能力清单](#能力清单)已登记 Chrome 自动填充所用的平台操作。各操作在通信流程中的职责见[自动填充设计](features/autofill.md#3-平台原子能力)。Android 14+ 宿主规划与 SAF 边界见[Android 宿主设计](features/android-host.md)。
Dropbox 与 WebDAV 远端来源设计见[远端来源设计](features/remote-sources.md)。
共享 Rust 传输层已接通（待人工验收）。
实际检查见[人工验收交接](../handoff/remote-sources-manual-acceptance.md)。

## 第一原则的目标：UI 可替换，平台可扩展

2026-11-14 用户明确：未来不用 Flutter，只需换一层 UI；未来支持新平台，只需补充原子级平台能力。这是分层的验收条件。

- **替换 UI**：新 UI 通过类型化应用接口提交用户意图、呈现状态与结果，复用现有 Rust 业务规则、状态、持久化及完整业务流程。UI 技术对应的桥接和装配可以调整，不能要求新 UI 重写选库、解锁、保存、恢复、授权接受、重试、取消或失败收尾的业务决策。
- **增加平台**：实现并装配文件访问、安全存储、剪贴板、窗口等操作系统原子能力，即可接入共享业务流程。平台负责完成系统操作并返回事实或类型化回执，Rust 决定业务上下一步做什么；不按平台各写一套产品规则、状态或流程。

UI 可以管理页面导航、弹窗开合、焦点、未提交输入等交互状态，也可以执行 Rust 请求的系统调用和传回回执；这些接线不能自行决定业务步骤及成功、失败、撤销的语义。需要用户选择时，由 Rust 给出业务状态和可用决策，UI 收集选择后交回 Rust。Domain/Application 不依赖 UI 框架、其组件生命周期或平台具体类型。

每次改动都沿完整用户任务核对：去掉 Flutter 后，是否仍能通过同一 Rust 应用入口完成业务；换一个平台适配器后，是否仍走同一套业务状态转换。若答案需要“在新 UI 或新平台再实现一遍判断”，该判断的归属就不符合第一原则。共用底层函数或已有 Rust API 不能替代此检查。

## 职责与依赖

| 层 | 负责 |
| --- | --- |
| Flutter | 一套产品页面、语义组件、响应式布局、导航与用户交互。维护焦点、加载、选择和未提交草稿，发起类型化请求并呈现结果。 |
| Rust | 跨平台业务规则、业务状态和应用数据持久化。拥有授权判定、校验、密码库读写、保存验证和会话生命周期。排序、去重、上限、重试与清理规则各有一个执行点。 |
| 平台适配 | 只执行下方“平台原子能力”清单中的单项系统操作，持有完成该操作所需的系统句柄，并如实返回事实或类型化回执。句柄何时打开、何时释放、是否仍有效，由 Rust 决定。 |
| 平台通道（[Dart](../app/lib/platform/)） | 能力清单的带类型薄代理：编解码参数、转发调用与事件。不含分支、重试、状态或流程顺序，按能力命名，不按业务流程命名。 |

Rust Domain/Application 依赖业务端口，具体 KDBX 库、FRB 与原生类型在适配或桥接层转换。Flutter 正式页面走共享应用入口，平台选择留在装配层，布局按可用空间和输入方式调整。能力接口表达单项操作和类型化回执。同一个用户任务增加平台时，接入对应系统操作即可运行共享流程。缺失能力在接入点标记 TODO，并在调用时明确失败。

## 平台原子能力

### 判定条件（全部满足才算原子能力）

1. **系统语义**：只用操作系统名词就能描述。方法名、参数、事件名和存储字段不得出现产品概念。
2. **单次操作**：一次调用对应一次系统操作。先后顺序、组合、失败回滚由 Rust 决定。
3. **无业务状态**：只持有系统句柄，句柄以不透明 ID 交给 Rust。不保存 epoch、generation、selection、会话、流程步骤或应用数据。
4. **如实返回**：返回原始结果或结构化错误。不重试，不降级，不伪造成功，不改写成用户文案。
5. **可独立实现**：新平台的实现者只看能力清单和合约测试就能实现，不需要理解产品流程。

上述条件也适用于参数默认值、回执类型和错误分支。平台可以接受扩展名过滤器、打开模式或系统访问策略。Rust 决定传什么值，并解释操作结果。例如，安全存储报告指定键不存在。该事实对当前操作意味着什么，由 Rust 判定。原子能力的合约测试使用系统资源即可运行。

### 调用方向：效果指令

- UI 只向 Rust 提交用户意图（如“打开库”“解锁”“新建库”“导出附件”），并呈现 Rust 给出的状态和可用决策。
- Rust 的流程状态机决定下一步需要哪项平台能力，以“效果指令”的形式返回：能力名、参数、不透明 token。
- 宿主执行器按能力名调用对应平台实现，把结果和原 token 原样交回 Rust。宿主执行器是通用代码，不认识任何流程。
- token 是否过期（lock、shutdown、切库后的 epoch/generation 撤销）只由 Rust 判定。平台和 UI 不比较 token，也不丢弃回执。
- FFI 只在宿主调用 Rust 这一个方向。Rust 不跨 FFI 回调平台。

### 能力清单

| 能力组 | 原子操作 |
| --- | --- |
| 文件选择 | `pickOpenFile` 返回文件引用。`pickSaveFile` 返回临时保存授权，不创建文件。回执提供系统显示名 `displayName`。宿主和界面不从路径解析显示名。 |
| 应用目录 | `applicationSupportDirectory` 返回应用的系统支持目录。Android 映射为 `noBackupFilesDir`（不随系统云备份迁移，且 `allowBackup="false"`）。 |
| 本地进程通信 | `localIpcListen(endpoint)` 和 `localIpcStop(endpoint)` 启停本地监听。`localIpcSend(connectionId, bytes)` 发送一帧。`localIpcClose(connectionId)` 关闭连接。双方核验对端用户、签名、团队和程序标识。macOS 还核验对端的沙箱权限和 `$(TeamIdentifierPrefix)keelune` 应用组。宿主报告 `localIpcConnected(connectionId, peer)`、`localIpcMessage(connectionId, bytes)` 和 `localIpcDisconnected(connectionId)`。 |
| 文件引用与拖入 | `createReference` 为拖入句柄签发引用。`releaseReference` 释放引用。`discardHandle` 归还未消费的拖入句柄。 |
| 文件读写 | `readFile(ref, maxBytes)` 在同一打开对象上限量读取并取得文件身份。回执包含字节、身份和可写状态。平台在返回前关闭文件并结束访问。`atomicReplace(ref, bytes)` 在同卷暂存、同步并原子替换，保留原权限。同步父目录后返回新文件身份。macOS 对候选执行 `F_FULLFSYNC`。Android SAF 单文件句柄无父目录写权限，改用 `ParcelFileDescriptor` 写入加 `fd.sync()`（非原子替换边界见[Android 宿主设计](features/android-host.md#42-非原子写入边界与保护)）。 |
| 新文件 | `writeNewFile(grant, bytes)` 使用临时授权原子创建并同步文件。目标已存在时拒绝写入。成功后返回持久引用、身份和显示名。新建库和导出附件共用此操作。`discardSaveGrant(grant)` 释放未消费的授权。Android `ACTION_CREATE_DOCUMENT` 会立即创建 0 字节占位文件：`writeNewFile` 须核对长度仍为 0，`discardSaveGrant` 须删除未使用的空文件。 |
| 安全存储 | `keychainPut` 按传入的访问策略存储字节。`biometryCurrentSet` 要求当前生物识别集合。重新登记失效的生物识别条目时，按需先删后写。`whenUnlockedThisDeviceOnly` 要求设备已解锁。该策略只存于本机，同一策略下原子更新现有条目。`keychainGet` 按系统策略读取。空提示语禁止认证界面。非空提示语用于调用方明确请求的认证。`keychainDelete` 删除指定条目。`keychainList` 只列出本应用条目的键，不读内容或触发验证。Android 对 `biometryCurrentSet` 采用 `AndroidKeyStore` 非对称封装（公钥加密无需认证弹窗，私钥经 `BiometricPrompt.CryptoObject` 解密），对 `whenUnlockedThisDeviceOnly` 采用 AES-256-GCM，密文存放在 `noBackupFilesDir`。 |
| 身份验证 | `biometricCapability` 查询当前可用方式，不发起验证。 |
| 剪贴板 | `clipboardWrite(text, concealed)` 返回所有权标识。敏感写入只留在本机（Android 附加 `EXTRA_IS_SENSITIVE`）。`clipboardClearIfToken(token)` 只清除所有权标识仍匹配的内容。宿主按原请求回报已清除、所有者已变化或平台失败。新增 `clipboardReadImage(maxEdgePx, maxBytes)` 单次读取图片并返回有界 PNG；转换前核对图像尺寸，拒绝超过边长或字节预算的内容；区分无图片、超限与系统失败，不识别二维码。 |
| 屏幕采集 | 新增 `captureScreenImage(displayId, excludeSelf, maxEdgePx, maxBytes)`。macOS 15.0+ 使用 `SCScreenshotManager.captureImage` 采集一帧。`displayId` 指定显示器；为空时取活跃窗口所在屏幕，无活跃窗口时取首个可用显示器。`excludeSelf` 只排除本进程窗口。输出有界灰度 PNG；区分未授权、取消、无屏幕、超限与失败。不持续录制，不识别二维码。 |
| 移动图像采集 | `pickPhotoImage(maxEdgePx, maxBytes)` 单次从系统相册选定一张静态图片并返回有界 PNG；超限时拒绝，区分取消、无权限、超限、不支持与失败；Android 14+ 使用 `PickVisualMedia` 无需存储权限；不识别二维码。`captureCameraImage(maxEdgePx, maxBytes)` 单次通过系统相机采集并返回一帧完整的有界灰度 PNG；不写临时文件，不输出连续视频流；允许原生预览界面检测画面中二维条码出现以自动触发快门（同时保留手动快门回退），触发后始终交回完整图像帧，不裁剪单码区域、不解析条码载荷或 URI 语义、不筛选候选；区分未授权、取消、无相机、超限、不支持与失败。 |
| 系统安全输入（仅 UI 通道） | `setSecureInputActive(active)` 只上报本窗口是否有可编辑的敏感框获焦。macOS 在应用活跃且该窗口为可见的关键窗口时调用 `EnableSecureEventInput`。退出条件成立时配对调用 `DisableSecureEventInput`。未接入此能力的平台不发送请求。 |
| 桌面窗口 | `openWindow(main, id, title)` 打开附加窗口。相同标识的窗口已打开时，将它置前。`closeWindow` 关闭调用方的附加窗口。宿主在销毁窗口引擎前通知 `windowWillClose`。 |
| 窗口外框（仅 UI 通道） | 与 `openWindow`、`closeWindow`、`stateChanged` 同属仅 UI 使用的窗口端口，不作为 Rust 效果指令。`windowInsets` 查询顶栏边距、窗口坐标下的系统控制区矩形列表，以及画布是否延伸至标题栏下；未实现的平台返回零边距与 `false`。`windowInsetsChanged` 在缩放、全屏、分辨率变化或按钮布局变化时由宿主主动推送新尺寸。`startWindowDrag` 从当前指针按下发起系统窗口拖动。`performTitlebarDoubleClick` 执行系统标题栏双击动作（macOS 读取用户 `AppleActionOnDoubleClick` 设置）。Windows 与 Linux 宿主后续按同一端口接入，不修改 Flutter 布局代码。 |
| 窗口间通知 | `stateChanged` 通知其他窗口重新读取共享状态。通知不携带业务数据。各窗口从同一 Rust 会话获取最新投影。 |
| 常驻菜单 | `setStatusItem` 以只读标题和动作列表（`id`、`title`、`enabled`）安装或更新系统图标。空值移除图标。选择动作沿用 `menuSelected`，返回不透明引用。 |
| 主窗口 | `activateWindow` 显示主窗口并置前。`hideWindow` 隐藏主窗口并保留引擎。Rust 放行主窗口关闭时先锁库。获准退出后移除图标，再结束进程。 |
| 附加窗口参数 | `openWindow` 可带不透明 `argument`。窗口收到参数后由 UI 解释。未带参数时只打开或聚焦窗口。 |
| 菜单与退出 | `setMenuItems` 应用 Rust 返回的菜单状态。宿主上报 `menuSelected`、菜单打开、快捷键和 `requestClose(requestId, scope)`。`requestApplicationTermination` 向系统提交退出请求。 |
| 系统事件 | 宿主上报锁屏、睡眠、唤醒、激活和失活。`fileDropped` 只上报文件的不透明句柄，不接收目录。 |
| 外部打开 | `openURL` 只接受 `http` 和 `https`。`revealInFileManager` 显示并选中文件。引用解析在后台执行。 |
| 交互式网页授权 | `openWebAuth(authUrl, callbackScheme)` 启动系统网页授权。回执含最终回调地址、取消或失败。macOS 与 iOS 使用 `ASWebAuthenticationSession`。Android 使用 Custom Tabs 与自定义协议回调。平台不解析或存储令牌，不持有账户状态。macOS 与 Android 已接通（待人工验收）。iOS 尚无宿主，接入点须明确报告 `Unsupported`。 |

新增能力要先更新本清单。双向核对清单、Swift 和 Dart 的通道方法；新增原生宿主（如 Android Kotlin）时须同步纳入同一双向通道核对。

### 验证码采集与共享模块

验证码采集与网页绑定已实现。
自动门禁已通过，见 [#1](https://github.com/iamdennisme/keelune/issues/1)。
macOS 15.0+ 图片剪贴板读取已接通。
macOS 15.0+ 单帧屏幕采集已接通。
真实权限、多屏与独立客户端待人工验收。

所有图片入口使用 Rust `totp::qr`。
Rust 检查格式、像素、内存与字节预算。
Rust 识别、过滤并校验配置。
相机预览可检测二维条码出现以自动触发快门，同时保留手动快门。
自动与手动快门均交回完整有界灰度 PNG 帧，不裁剪单码区域，不解析条码内容或 URI。
Rust `totp::qr` 与会话层独占内容解码、`NotOtpAuth`、`MultipleQrCodes`、`UnsupportedHotp`、参数校验与修订撤销判定。
平台不选择验证码候选。
Flutter 不解析图片或验证码密钥。

候选预览不改变草稿。
Rust 绑定候选、草稿修订与当前会话。
用户确认后，Rust 只修改有效草稿。
保存沿用原件核对与认证读回合同。
锁定或切库后，旧候选不能继续使用。

iOS 17.0+ 与 Android 14+ 尚无宿主。
相册与相机原子契约本轮先定稿。
它们交回有界图像或系统原始结果。
共享 Rust 仍负责校验、绑定与撤销。
本轮不新增移动端宿主工程。
未接入能力在接入点标 TODO。
调用时明确报告 `Unsupported`。
规划能力不伪装成当前可执行能力。

**保存合同。** Rust 在替换前通过 `readFile` 核对原件身份和内容哈希。核对一致才请求 `atomicReplace`。Rust 读回并验证候选后才报告成功。核对发现外改时停止写入，并保留草稿。用户可复制修改，再选择重新加载或放弃。

> [!WARNING]
> 核对与替换不是同一个原子操作。其他进程若在两步之间写入，Keelune 可能覆盖其修改。读回验证不能发现已被覆盖的写入。Android SAF 原地写入还存在断电或进程被杀导致截断的风险，详见[Android 宿主设计](features/android-host.md#42-非原子写入边界与保护)。

**关闭与退出。** Rust 根据请求范围、草稿与在途保存返回 `Allow`、`Confirm` 或 `Saving`。用户选择继续编辑或保存失败时，宿主回报取消。保存须等待读回验证。宿主按原请求标识完成系统回执。同一请求只完成一次。回复故障或超时应取消本次请求，不得把未知结果当成放行。宿主超时时上报 `closeRequestCancelled` 和原请求标识。放行关闭主窗口时锁定当前库。关闭附加窗口只结束该窗口的展示。仅在批准退出后执行 `shutdown`。

### 诊断日志边界

[诊断日志](features/diagnostic-logging.md)已接入应用设置。Rust 管理持久开关、本地文件、轮转、导出快照和清除。Flutter 转发回执并呈现开关与动作可用性。平台在失败回执中提供错误分类，可附白名单系统错误域和数字错误码。例：文件访问可映射 Cocoa、POSIX，身份验证可映射 LocalAuthentication 和 OSStatus。白名单使用枚举。未知域保留通用分类，不传原始域名或异常文本。系统错误对象、路径、书签及访问令牌不得写入日志。

应用支持目录和独占新文件使用已有能力。扩展错误回执时核对 Swift、Dart 和 Rust 类型并更新合约测试。此设计不增加平台写日志、读日志或清理日志的业务端口。

### 远端密码库与共享 Rust 传输层

以下接口已接通（待人工验收）。
业务状态机与传输由共享 Rust 执行。

**共享 Rust 传输。** `keelune_core` 发出 `Effect::HttpRequest { token, request }`。
该指令的 `capability_name()` 返回 `None`。
它采用 `WakeAt` 的内部指令模式。
HTTP 不进入 Swift、Kotlin 或 Dart 平台通道。
Core 保持同步，不持有网络栈或套接字。
假传输回执可确定性验证业务流程。

**跨语言隔离。** `keelune_facade` 拦截 HTTP 指令。
`pending_http` 在 Rust 内存中保留请求。
项目自有请求与响应缓冲区用 `Zeroizing`。
`Zeroizing` 在释放时清零内存。
第三方、TLS 与系统副本不保证清零。
Flutter 只收到 `EffectView::RunHttpTask { token, mutating }`。
`EffectHost` 只转发不透明任务标识。
变更请求先调用同步 `claimEffect(token)`。
随后调用异步 `run_http_task(token, now_ms)`。
该函数在后台工作线程执行请求。
传输期间不持有 Core 状态锁。
响应以 `Outcome::HttpResponse` 返回 Core。
Core 判定后续状态与撤销结果。
请求 URL、令牌与密文体不跨越 Dart FFI。

**传输安全。** 共享传输使用系统证书校验器。
实现采用 `rustls-platform-verifier`。
macOS 使用 Security.framework 系统信任。
Android 使用 TrustManager 系统信任。
TLS 最低版本为 1.2。
初始请求与每次重定向均只允许 HTTPS。
重定向最多五跳。
跨源重定向剥离 `Authorization`。
请求携带 `Accept-Encoding: identity`。
该请求头不保证服务端返回强 `ETag`。
Rust 仍须校验强 `ETag` 与条件写入能力。
下载逐段检查 `MAX_DATABASE_BYTES` 上限。
该上限当前为 32 MiB。
连接超时为 10 秒。
非写入请求总预算为 30 秒。
密码库下载也使用该预算。
写请求总预算为 120 秒。
总预算包含重定向与正文读取。

**连接与清理。** 非敏感元数据存于 `connections-v1.json`。
该文件采用 `0o600` 原子写入。
加载损坏时停止清理，不能当作空连接集。
凭据使用 `WhenUnlockedThisDeviceOnly` 安全存储。
`finish_sweep` 保留有效及在途连接的账户。
它不能误删远端连接凭据。

**诊断边界。** `SystemErrorDomain` 已扩展。
网络分类只允许白名单，如 `Http` 与 `Tls`。
分类可附数字状态码。
日志禁止 URL、路径、请求头、令牌与正文。

详细接口与门禁见[远端来源设计](features/remote-sources.md)。
真实授权与服务端验收见[人工验收交接](../handoff/remote-sources-manual-acceptance.md)。

### 禁止出现在平台层的内容

- **禁用词**（方法名、参数、事件名、存储字段）：vault、unlock、lock（系统锁屏事件除外）、entry、recycle、attachment、creation、recovery、cleanup、backup、preference、quickUnlock、editing、history、undo/redo 的文案、epoch、generation、selection、session。自动填充也遵守此约束。平台接口禁用 `browser`、`chrome`、`autofill`、`credential`。
- **禁止持有的状态**：当前库、选择、流程步骤、待关闭标志、会话 token、应用偏好、最近记录、导航位置、窗格宽度、迁移数据。
- **禁止的行为**：比较 epoch/generation，调用 `kl_scoped_*` 等流程原语，决定是否拦截关闭，计算菜单可用性，生成用户文案。

平台端口的豁免登记如下。每项须写明原因和退出计划。

| 范围 | 原因 | 退出计划 |
| --- | --- | --- |
| [MainMenu.xib](../app/macos/Runner/Base.lproj/MainMenu.xib) 的静态菜单标题 | AppKit 在 Flutter 启动前载入主菜单。XIB 提供初始标题。菜单可用性与命令校验仍由 Rust 决定。 | 当宿主支持从共享菜单定义装配初始标题时，迁移标题并删除此项。 |

## 完成标准

第一原则的落实以三道门验收：

1. **静态检查**：暂不设脚本（见 [测试规则](testing.md)），由代码审查对平台层核对禁用词、禁用状态和禁止调用，且端口配置中只有能力清单条目。
2. **合约测试**：每项原子能力有一份与平台无关的合约测试，各平台实现都要通过。
3. **假平台**：只实现能力清单的假平台能跑通全部产品流程。这证明加平台不需要复制流程。

## 容易混淆的决定

- 标签在同一个字段显示是布局。条目标签的去重与匹配是 Rust 规则。最近库、收藏、恢复浏览位置和分栏偏好属于应用数据。平台签发的文件访问引用、系统窗口几何属于平台资源。
- 认证、授权接受、回执领取和失败撤销属于同一会话流程。平台提供系统访问和资源释放，Flutter 发布页面。共用密码验证函数只能证明认证环节共用。
- 自动锁定期限由 Rust 判定，Flutter 采集活动、安排唤醒和更新界面。敏感剪贴板有效窗由 Rust 决定，到期时 Rust 发出“仅当剪贴板仍是该 token 写入的内容时清除”指令，平台原子执行并回报结果，不自行计时或判断是否敏感。
- 迁移必须保留文件权限、事务和 epoch/generation 撤销合同。退役功能要清除专用页面入口、桥接、原生通道和对应测试。复用仍为现行功能服务的代码。

核对实现时沿正式入口追到 Rust 规则执行点和平台能力装配，不能由旧文档推断流程已收敛。

## 持续成立的约束

业务结果只能由对应会话与操作发布。锁定、关闭、切库后，在途结果服从 epoch/generation 撤销；界面卸载不能代替业务撤销。平台资源生命周期由 Rust 通过效果指令和不透明 token 驱动，平台只执行打开、释放并回报结果。

保存结果、恢复和撤销遵循产品规范中的用户承诺。实现改动按本次调用链核对 Rust 业务决定与平台原子能力，具体事务行为以当前源码为准。

架构原则在迁移完成前同样适用。遇到已有例外，应在本轮交付中说明其范围，不能成为新功能复制旧路径的理由。新增平台只补能力，能力未实现时保留明确 TODO，不建立替代业务流程。

实现变化通过 Git 追溯，独立验证报告只说明对应版本与场景。

## 目录结构

生产依赖方向：`keelune_facade` → `keelune_core` → `keelune_platform`。

`keelune_platform` 定义能力清单、`Platform` trait 及统一 `Effect` / `Outcome`。假平台与合约验证只用于测试。

`keelune_core` 管理统一的业务状态转换。不依赖 FRB，不含平台专属代码或 `unsafe`。`keelune_facade` 只做 FRB 适配。

所有平台共用一个 Flutter 应用。加平台只增加 `app/<平台>/` 下的原子能力实现和能力清单条目，不复制流程，`crates/` 不按平台拆分。

```
keelune/
├── Cargo.toml / Makefile / flutter_rust_bridge.yaml
├── crates/
│   ├── keelune_core/      # 业务规则、KDBX 读写、会话、epoch/generation
│   ├── keelune_facade/    # UI 唯一入口（FRB），编为静态库
│   └── keelune_platform/  # 底层平台契约与能力清单
├── app/                   # 唯一的 Flutter 应用
│   ├── lib/               # 共享 UI；lib/src/rust 为 FRB 生成代码
│   ├── macos/Runner/      # Swift 原子能力
│   └── windows/ linux/ ios/ android/   # TODO：接入时新增
├── vendor/keepass/        # keepass-rs 0.17.0 本地补丁版（资源上限解析）
├── design/                # 统一 H5、品牌图和设计 token
├── docs/                  # 产品、架构、UI 和测试规范
│   ├── features/          # 解锁、Dashboard、自动填充和诊断日志设计
│   └── design/            # 设计说明与评审对照清单
├── handoff/               # 交接文档
└── tools/                 # 设计令牌生成和界面规范检查
```

## 运行流程

1. `make build-<平台>` 先用 cargo 编 `keelune_facade` 库，再执行 `flutter build`。只执行 `flutter build` 不会重编 Rust。
2. 平台宿主启动 Flutter 引擎。Dart 经 FRB 加载 Rust，调用 `init(app_data_dir)`。
3. UI 提交意图，Rust 返回状态和效果指令。宿主执行指令，把结果和 token 经 `report_effect` 原样交回 Rust。
