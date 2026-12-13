# 第一原则与架构边界

本文定义分层职责与平台原子能力清单，是能力契约的唯一事实源。产品范围与实现状态见 [产品清单](product.md)，视觉与交互见 [UI 标准](ui.md)，文档审查索引见 [规范索引](README.md)。单项功能契约见 [解锁界面](features/unlock.md)、[自动填充设计](features/autofill.md)、[Android 宿主设计](features/android-host.md)、[Android 自动填充设计](features/android-autofill.md)、[远端来源设计](features/remote-sources.md)、[Windows 宿主设计](features/windows-host.md) 与 [诊断日志设计](features/diagnostic-logging.md)。

## 第一原则：UI 可替换，平台可扩展

分层验收只有两条标准：未来换掉 Flutter 只需替换 UI 层；未来支持新平台只需补充原子级系统能力。

- **替换 UI**：新 UI 通过类型化接口提交用户意图并渲染投影，直接复用 Rust 业务规则、状态机与持久化，无需重写选库、解锁、保存、恢复、授权、重试、取消或失败收尾决策。
- **增加平台**：新平台只实现文件访问、安全存储、剪贴板、窗口、图像采集等操作系统原子能力并返回事实或类型化回执；Rust 独占下一步业务状态转移，不按平台各写一套流程。

每次改动都沿完整调用链核对：去掉 Flutter 后能否通过同一 Rust 门面跑完业务；换一个平台适配器后是否仍走同一状态转换。若需要在新 UI 或新平台重做判断，该代码就放错了层。

## 职责与依赖

生产依赖方向固定为：`keelune_facade` → `keelune_core` → `keelune_platform`。

| 层 | 职责边界 |
| --- | --- |
| Flutter（`app/lib/pages/`、`app/lib/ui/`） | 共享页面、语义组件、响应式布局、导航与局部交互；只维护焦点、加载、选择与未提交草稿，提交意图并呈现投影。 |
| Rust Core（`crates/keelune_core`） | 跨平台业务规则、KDBX 编解码、协议状态机、校验、持久化与 epoch/generation 撤销；不依赖 FRB，不含平台条件编译或 `unsafe`。 |
| Rust Facade（`crates/keelune_facade`） | UI 唯一门面（FRB 绑定）与可注入的共享 HTTPS 低层传输适配器。 |
| 平台契约（`crates/keelune_platform`） | 定义 32 项 `CAPABILITIES`、`Platform` trait、`Effect` / `Outcome` 与跨端合约测试。 |
| 平台通道（[app/lib/platform/](../app/lib/platform/)） | 能力清单的带类型薄代理，只编解码参数并转发调用与事件，不含分支、重试或业务状态。 |
| 原生宿主（Swift / Kotlin） | 只执行单项系统操作，以不透明 ID 管理原生句柄并如实返回事实或结构化错误；句柄生命周期由 Rust 决定。 |

## 平台原子能力

### 判定条件（须同时满足）

1. **系统语义**：只用操作系统概念命名和描述；方法名、参数、事件名与存储字段不得含产品名词。
2. **单次操作**：一次调用对应一次系统操作；先后顺序、组合与回滚归 Rust。
3. **无业务状态**：只持有系统句柄（以不透明 ID 交回 Rust），不存 epoch、generation、selection、会话或偏好。
4. **如实返回**：返回原始结果或结构化错误，不重试、不降级、不伪造成功、不拼用户文案。
5. **可独立实现**：新平台实现者只看本清单与 [contract.rs](../crates/keelune_platform/tests/contract.rs) 即可实现，无需理解产品流程。

### 调用方向：效果指令

- UI 向 Rust 提交用户意图，Rust 状态机返回投影与效果指令（能力名、参数、不透明 `Token`）。
- 通用宿主执行器调用对应平台适配器，将原始回执与原 `Token` 原样交回 Rust；平台与 UI 不比较也不丢弃 `Token`。
- lock、切库与 shutdown 后的在途回执只由 Rust 按 epoch/generation 判定撤销。
- FFI 只允许宿主调用 Rust 单向发起；Rust 不跨 FFI 回调平台。

### 能力清单

新增能力必须先更新本表与 `crates/keelune_platform/src/lib.rs`，再通过 [contract.rs](../crates/keelune_platform/tests/contract.rs) 双向核对清单、Dart、Swift 与 Kotlin 四端。未接入能力在接入点标 TODO 并明确返回 `Unsupported`。

| 能力组 | 原子操作 |
| --- | --- |
| 文件选择 | `pickOpenFile` 返回文件引用。`pickSaveFile` 返回临时保存授权且不创建空文件；回执含系统 `displayName`（缺失时明确标记，不从路径截取）与可选不透明 `destinationIdentity`，供 Rust 判定目标去重。 |
| 应用目录 | `applicationSupportDirectory` 返回系统应用支持目录；Android 映射为 `noBackupFilesDir`（配 `allowBackup="false"`）。 |
| 本地进程通信 | `localIpcListen(endpoint)`、`localIpcStop(endpoint)` 启停本地监听；`localIpcSend(connectionId, bytes)` 发送一帧；`localIpcClose(connectionId)` 关闭连接。`endpoint` 是不透明逻辑名，不是文件路径或传输协议；Windows 计划映射为当前用户命名管道，双向核验用户与预期程序、固定发布者证书，拒绝远端客户端。Windows 实现与威胁边界见 [Windows 宿主设计](features/windows-host.md#7-chrome-本地桥接与安装器)。双方核验对端用户、程序标识与同叶证书 SHA-1 指纹（macOS 面向本地自签名分发关闭 App Sandbox、启用 Hardened Runtime，并核验对端的 Hardened Runtime 标志与 `~/Library/Caches/tech.taicheng.keelune.ipc/`（`0700`）目录权限）。宿主上报 `localIpcConnected`、`localIpcMessage`、`localIpcDisconnected`。 |
| 文件引用与拖入 | `createReference` 为拖入句柄签发持久引用；`releaseReference` 释放引用；`discardHandle` 归还未消费拖入句柄。 |
| 文件读写 | `readFile(ref, maxBytes)` 在同一打开句柄上限量读取并返回字节、文件身份与可写状态，上限只取 `maxBytes`。`atomicReplace(ref, bytes)` 在同卷暂存、同步（macOS `F_FULLFSYNC`）并原子替换原件、同步父目录后返回新文件身份；Android SAF 单文件句柄无父目录写权限，采用 `ParcelFileDescriptor` 写入加 `fd.sync()`（边界见 [Android 宿主设计](features/android-host.md#42-非原子写入边界与保护)）。 |
| 新文件 | `writeNewFile(grant, bytes)` 用临时授权独占创建并同步新文件（目标已存在时拒绝，Android 核对 `ACTION_CREATE_DOCUMENT` 占位文件长度仍为 0），返回持久引用、身份与显示名。`discardSaveGrant(grant)` 释放未消费授权（Android 同时删除 0 字节空占位文件）。 |
| 安全存储 | `keychainPut(account, bytes, policy, prompt)` 按策略写入：`biometryCurrentSet` 要求非空本地化 `prompt` 并先验证当前生物识别集合；`whenUnlockedThisDeviceOnly` 传空提示语、仅限本机解锁态且原子更新。`keychainGet` 按策略读取（`interactive=false` 传空提示语禁弹窗，`true` 传非空本地化提示语；生物识别集合变更时失效处理）。`keychainDelete` 删除指定键；`keychainList` 仅列键名不读密文、不触发验证。macOS 使用登录钥匙串密文信封配 `LAContext` 指纹域校验；Android 使用 `AndroidKeyStore` 非对称封装（`BiometricPrompt.CryptoObject`）与 AES-256-GCM（密文存 `noBackupFilesDir`）。 |
| 身份验证 | `biometricCapability` 查询当前可用生物识别方式，不发起验证。 |
| 剪贴板 | `clipboardWrite(text, concealed)` 写入文本并返回所有权标识（敏感写入仅留本机，Android 附 `EXTRA_IS_SENSITIVE`）。`clipboardClearIfToken(token)` 仅在所有权仍匹配时清除，精确返回 `cleared`、`ownerChanged` 或 `failed`。`clipboardReadImage(maxEdgePx, maxBytes)` 单次读取剪贴板图片并返回有界 PNG，超限拒绝，不识别二维码。 |
| 屏幕采集 | `captureScreenImage(displayId, excludeSelf, maxEdgePx, maxBytes)` 单次采集指定或当前屏幕一帧（macOS 15.0+ `SCScreenshotManager.captureImage`），按 `maxEdgePx` 向下取整等比缩小为有界灰度 PNG 并核对 `maxBytes`，区分未授权、取消、无屏幕、超限与失败，不录制、不识码。 |
| 移动图像采集 | `pickPhotoImage(maxEdgePx, maxBytes)` 从系统相册选单张静态图（Android 14+ `PickVisualMedia` 无存储权限）并返回有界 PNG，超限拒绝。`captureCameraImage(maxEdgePx, maxBytes)` 通过系统相机预览把亮度帧交给共享 Rust 探测二维码存在性，探测命中后自动采集完整有界灰度 PNG 帧（不写临时文件、不设手动快门、不裁剪单码、不解析载荷）。 |
| 常驻菜单与主窗口 | `setStatusItem` 按只读标题、Rust 签发的 `primaryReference` 与动作列表（`id`、`title`、`enabled`、`reference`、`separatorBefore`）安装、更新或移除常驻菜单图标。`primaryReference` 复用打开主窗口动作的引用；动作按 `separatorBefore` 插入分隔线。点击原样复用 `menuSelected(reference)` 上报不透明引用，不按 `id` 重建绑定或读取系统菜单旁路表。菜单显隐与执行授权由 Rust 投影决定，未解锁时省略需要库的常驻动作。`activateWindow` 显示并置前主窗口；`hideWindow` 隐藏主窗口并保留引擎。 |
| 退出与外部打开 | `requestApplicationTermination` 向系统发起退出请求。`openURL` 只接受 `http`/`https`；`revealInFileManager` 在文件管理器中显示并选中目标。 |
| 交互式网页授权 | `openWebAuth(authUrl, callbackScheme)` 启动系统网页授权（macOS `ASWebAuthenticationSession`，Android Custom Tabs 配 `manifestPlaceholders` 协议回调），接受调用方 `callbackScheme` 并原样返回回调 URL、取消或失败，不解析或保存 OAuth 令牌。 |
| 仅 UI 窗口与安全输入通道 | 不作为 Rust 效果指令，仅供已登记的顶层展示入口调用：`setSecureInputActive(active)` 配对开关系统安全键盘输入（macOS `EnableSecureEventInput`）；`openWindow`（可带不透明 `argument` 与几何参数）、`closeWindow`、`windowWillClose`、`setWindowPresentation`、`windowInsets`、`windowInsetsChanged`、`startWindowDrag`、`performTitlebarDoubleClick`、`performWindowControl` 管理桌面窗口与沉浸顶栏；`stateChanged` 广播无载荷刷新通知；`setMenuItems`、`menuSelected`、`requestClose`、`coordinateTermination`、`promptWindowClose`、`hideSecondaryWindow`、`restoreSecondaryWindows`、`closeSecondaryWindows`、`completeTermination` 配合 Rust `TerminationCoordinator` 执行菜单与多窗口关闭排空；`closeSecondaryWindows` 只关闭附加 UI 窗口，不判断库状态或业务授权；宿主另上报锁屏、睡眠、唤醒、激活、失活与仅限文件的 `fileDropped` 系统事件。 |

### 禁止出现在平台层的内容

- **禁用词**（方法名、参数、事件名、存储字段）：`vault`、`unlock`、`lock`（系统锁屏事件除外）、`entry`、`recycle`、`attachment`、`creation`、`recovery`、`cleanup`、`backup`、`preference`、`quickUnlock`、`editing`、`history`、undo/redo 文案、`epoch`、`generation`、`selection`、`browser`、`chrome`、`autofill`、`credential`、`session`。
- **禁止持有的状态与行为**：不得持有当前库、选中项、流程步骤、会话 token、应用偏好或最近列表；不得比较 epoch/generation、决定是否放行关窗、计算菜单可用性或拼接用户提示文案。
- **唯一登记豁免**：[MainMenu.xib](../app/macos/Runner/Base.lproj/MainMenu.xib) 提供 AppKit 启动前的初始静态菜单标题（可用性与命令校验仍归 Rust）；待宿主支持从共享菜单定义动态装配初始标题后移除。

## 关键跨层契约

### 保存、关闭与多窗口协调

- **保存合同**：替换前 Rust 先经 `readFile` 核对原件身份与内容哈希，一致才发出 `atomicReplace`，写后再次读回解密验证通过才报告成功；检测到外改时立即停止覆盖并保留草稿。

> [!WARNING]
> 写前核对与替换不是同一个系统原子操作；其他进程若在间隙写入仍可能被覆盖。Android SAF 原地写入另受断电或强杀截断限制，见 [Android 宿主设计](features/android-host.md#42-非原子写入边界与保护)。

- **关闭与退出协调**：Rust `TerminationCoordinator` 由主展示入口唯一驱动，按窗口标识依次询问附加窗口与主窗口，并用 `Clock` 管理 120 秒截止时间；取消、保存失败、回执故障或超时一律撤销 `PendingClose` 并拒绝退出，绝不将未知回执当作放行。放行关闭主窗口时先锁库；仅在获准退出后执行 `shutdown` 并排空引擎（原生端保留 10 秒资源排空保护，不作业务放行）。

### 二维码采集、系统自动填充与诊断边界

- **共享图像识别**：剪贴板、相册、屏幕与相机采集的有界 PNG 全部交由 Rust `totp::qr` 检查像素/内存预算、解码过滤、`NotOtpAuth` / `MultipleQrCodes` / `UnsupportedHotp` 判定与草稿修订绑定；Flutter 与原生宿主不解析条码或密钥。
- **系统表单与凭据服务**：Android `AutofillService` 与 `CredentialProviderService` 无 Flutter 引擎，系统入口固定提示置于 `res/values/strings.xml`；宿主只提取字段提示与来源事实并构造 OS 响应，OS 来源信任只使用 Rust 内置的 Google 官方签名白名单，查询、排除自填充、两阶段确认与一次性令牌释放全部由 Rust 判定，可变 `PendingIntent` 不携带预确认布尔值。
- **诊断日志**：Rust 独占持久开关、脱敏白名单、轮转、导出与清除；平台失败回执只传枚举化的 `SystemErrorDomain`（`Cocoa`、`Posix`、`LocalAuthentication`、`OsStatus`、`AndroidBiometric`、`AndroidKeystore`、`Http`、`Tls`、`Win32`、`HResult`）与数字错误码，严禁写入路径、URL、书签、请求头、令牌或原始异常文本。

### 远端密码库与共享 Rust 传输层

- **HTTP 不进平台层**：`keelune_platform`、Dart 通道、Swift 与 Kotlin 均不承载密码库 HTTP 请求；`keelune_core` 定义 `HttpRequest` / `HttpTransport`、独占只允许 HTTPS（TLS 1.2+）、最多 5 跳重定向、跨源剥离 `Authorization`、`Accept-Encoding: identity`、32 MiB 流式下载上限、超时预算（连接 10 秒 / 读 30 秒 / 写 120 秒）、强 `ETag` / `rev` 条件写入与 `OutcomeUncertain` 读回核对。
- **跨语言内存隔离**：`keelune_facade` 使用 `rustls-platform-verifier`（macOS Security.framework / Android TrustManager）在后台工作线程执行传输，传输期间不持 Core 状态锁；Flutter 只转交不透明 HTTP 任务标识，URL、OAuth 令牌与密文缓冲区（`Zeroizing`）不跨越 Dart FFI，锁库或切库时立即撤销释放。
- **连接元数据与清理**：非敏感连接记录以 `0o600` 原子写入 `connections-v1.json`（损坏时停止清理，不当作空集）；凭据以 `WhenUnlockedThisDeviceOnly` 存入系统安全存储，`finish_sweep` 保留有效与在途连接账户。

Windows 快速解锁注册独立策略 `windowsHello`（`KeychainPolicy::WindowsHello`），与 `biometryCurrentSet` 严格分离（Windows 拒绝 `biometryCurrentSet`，macOS/Android 拒绝 `windowsHello`）；`whenUnlockedThisDeviceOnly` 在 Windows 采用 CNG `MS_PLATFORM_CRYPTO_PROVIDER` 本机 TPM 密钥封装信封，无 TPM 或不满足策略时明确返回 `Unavailable`，不降级为普通 DPAPI 或 `CRYPTPROTECT_LOCAL_MACHINE`。具体边界与锁屏说明见 [Windows 宿主设计](features/windows-host.md#5-安全存储策略不能同名弱化)。

## 完成标准与目录运行流

第一原则通过三道门验证：
1. **静态门禁**：`make check-arch`（[check_arch.py](../tools/check_arch.py)）检查页面通道边界、Core 零 `unsafe` / 零平台 `cfg` / 零反向依赖、私接 HTTP、跳测与文档断链。
2. **跨端合约测试**：[contract.rs](../crates/keelune_platform/tests/contract.rs) 与各原生单测核对四端能力名、禁用词和错误映射。
3. **假平台全流程测试**：仅实现 32 项原子能力的假平台可跑通全部产品流程。

```
keelune/
├── Cargo.toml / Makefile / flutter_rust_bridge.yaml
├── crates/
│   ├── keelune_core/      # 业务规则、KDBX 读写、协议状态机、epoch/generation
│   ├── keelune_facade/    # UI 唯一门面（FRB）与共享 HTTPS 传输适配
│   └── keelune_platform/  # 32 项平台原子能力契约与合约测试
├── app/                   # 共享 Flutter 应用与各平台原生宿主
│   ├── lib/               # 页面、共享 UI、主题、效果宿主与 FRB 绑定
│   ├── macos/Runner/      # Swift 原子能力适配器
│   └── android/           # Kotlin 原子能力与系统自动填充服务宿主
├── extensions/chrome/     # Chrome 自动填充扩展与共享 Rust/WASM 适配
├── vendor/keepass/        # keepass-rs 本地补丁版（资源上限解析）
├── design/                # 统一 H5 设计稿、tokens.json 与品牌图形
├── docs/                  # 核心规范与用户指南
│   ├── features/          # 解锁、Dashboard、Chrome/Android 自动填充、Android 宿主、远端来源与诊断日志设计
│   └── design/            # H5 设计稿结构与走查清单
├── handoff/               # 人工验收清单与交接文档
└── tools/                 # 令牌生成、架构检查、UI 检查与打包签名脚本
```

**运行流程**：
1. `make build-<平台>` 先用 Cargo 编译 `keelune_facade` 原生库，再调用 `flutter build`（直接运行 `flutter build` 不会重编 Rust）。
2. 原生宿主启动 Flutter 引擎，Dart 加载 FRB 绑定并调用 `start_access(support_dir)` 初始化会话。
3. UI 提交用户意图，Rust 返回状态投影与效果指令；宿主执行原子操作，经 `report_effect` 将原始回执与 `Token` 原样交回 Rust。
