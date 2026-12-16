# 第一原则与架构边界

本文定义分层职责与平台原子能力清单，是能力契约的唯一事实源。产品不变量见 [产品边界](product.md)，协议与平台威胁模型见 [安全与威胁边界](security-boundaries.md)，视觉与交互见 [UI 标准](ui.md)。

## 第一原则：UI 可替换，平台可扩展

分层验收只有两条标准：未来换掉 Flutter 只需替换 UI 层；未来支持新平台只需补充原子级系统能力。

- **替换 UI**：新 UI 通过类型化接口提交用户意图并渲染投影，直接复用 Rust 业务规则、状态机与持久化，无需重写选库、解锁、保存、恢复、授权、重试、取消或失败收尾决策。
- **增加平台**：新平台只实现操作系统原子能力并返回事实或类型化回执；Rust 独占下一步业务状态转移，不按平台各写一套流程。

每次改动沿完整调用链核对：去掉 Flutter 后能否通过同一 Rust 门面跑完业务；换一个平台适配器后是否仍走同一状态转换。若需要在新 UI 或新平台重做判断，该代码放错了层。

## 职责与依赖

生产依赖方向固定为：`keeva_facade` → `keeva_core` → `keeva_platform`。

| 层 | 职责边界 |
| --- | --- |
| Flutter（`app/lib/pages/`、`app/lib/ui/`） | 共享页面、语义组件、响应式布局、导航与局部交互；只维护焦点、加载、选择与未提交草稿，提交意图并呈现投影。 |
| Rust Core（`crates/keeva_core`） | 跨平台业务规则、KDBX 编解码、协议状态机、图像二维码解码、校验、持久化、诊断日志脱敏与 `epoch`/`generation` 撤销；不依赖 FRB，不含平台条件编译或 `unsafe`。 |
| Rust Facade（`crates/keeva_facade`） | UI 唯一门面（FRB 绑定）与共享 HTTPS 后台传输适配器（使用系统证书校验器，URL、令牌与密文不跨 Dart FFI）。 |
| 平台契约（`crates/keeva_platform`） | 定义 `CAPABILITIES`、`Platform` trait、`Effect` / `Outcome`、`SystemErrorDomain` 与跨端合约测试。 |
| 平台通道（[app/lib/platform/](../app/lib/platform/)） | 能力清单的带类型薄代理，只编解码参数并转发调用与事件，不含分支、重试或业务状态。 |
| 各平台原生宿主 | 只执行单项系统操作，以不透明 ID 管理原生句柄并如实返回事实或结构化错误；句柄生命周期由 Rust 决定。 |

## 平台原子能力

### 判定条件（须同时满足）

1. **系统语义**：只用操作系统概念命名和描述；方法名、参数、事件名与存储字段不得含产品名词。
2. **单次操作**：一次调用对应一次系统操作；先后顺序、组合与回滚归 Rust。
3. **无业务状态**：只持有系统句柄（以不透明 ID 交回 Rust），不存 `epoch`、`generation`、选择、会话或偏好。
4. **如实返回**：返回原始结果或结构化错误，不重试、不降级、不伪造成功、不拼用户文案。
5. **可独立实现**：新平台实现者只看本清单与 [contract.rs](../crates/keeva_platform/tests/contract.rs) 即可实现，无需理解产品流程。

### 调用方向：效果指令

- UI 向 Rust 提交用户意图，Rust 状态机返回投影与效果指令（能力名、参数、不透明 `Token`）。
- 宿主执行器调用平台适配器，将原始回执与原 `Token` 原样交回 Rust；平台与 UI 不比较也不丢弃 `Token`。
- lock、切库与 shutdown 后的在途回执只由 Rust 按 `epoch`/`generation` 判定撤销。
- FFI 只允许宿主调用 Rust 单向发起；Rust 不跨 FFI 回调平台。

### 能力清单

新增或删除能力必须先更新本表与 `crates/keeva_platform/src/lib.rs`，再通过 [contract.rs](../crates/keeva_platform/tests/contract.rs) 双向核对各端宿主实现；具体 OS API 与各端威胁边界见各宿主源码与 [安全与威胁边界](security-boundaries.md#3-平台宿主威胁边界macos--android--windows)。未接入能力在接入点标 TODO 并明确返回 `Unsupported`。

| 能力组 | 原子操作与系统契约 |
| --- | --- |
| 文件选择 | `pickOpenFile` 返回文件引用。`pickSaveFile` 返回临时保存授权且不创建正式内容；回执含系统 `displayName`（缺失时明确标记，不从路径截取）与可选不透明 `destinationIdentity`。 |
| 应用目录 | `applicationSupportDirectory` 返回不参与云备份的系统应用支持目录。 |
| 本地进程通信 | `localIpcListen(endpoint)`、`localIpcStop(endpoint)` 启停本地监听；`localIpcSend(connectionId, bytes)` 发送一帧；`localIpcClose(connectionId)` 关闭连接。`endpoint` 为不透明逻辑名；核验对端同用户与程序身份并拒绝远端客户端；宿主上报 `localIpcConnected`、`localIpcMessage`、`localIpcDisconnected`。 |
| 文件引用与拖入 | `createReference` 为拖入句柄签发持久引用；`releaseReference` 释放引用；`discardHandle` 归还未消费拖入句柄。 |
| 文件读写 | `readFile(ref, maxBytes)` 在同一打开句柄上限量读取并返回字节、文件身份与可写状态。`atomicReplace(ref, bytes)` 按平台最强安全替换机制落盘同步并返回新文件身份，部分失败且结果未知时必须返回 `OutcomeUncertain`。 |
| 新文件 | `writeNewFile(grant, bytes)` 用临时授权独占创建并同步新文件（目标已有内容时拒绝），返回持久引用、身份与显示名。`discardSaveGrant(grant)` 释放未消费授权并清理空占位文件。 |
| 安全存储 | `keychainPut(account, bytes, policy, prompt)`、`keychainGet`、`keychainDelete`、`keychainList` 按策略读写删列本机安全存储项：`biometryCurrentSet`（macOS / Android）、`windowsHello`（仅 Windows）、`whenUnlockedThisDeviceOnly`（本机解锁态，无弹窗）。静默读取禁弹窗，生物识别集合失效时按失效处理，跨平台不混用不兼容策略。 |
| 身份验证 | `biometricCapability` 查询当前可用生物识别方式，不发起验证。 |
| 剪贴板 | `clipboardWrite(text, concealed)` 写入文本并返回所有权标识（敏感写入仅留本机，排除历史与同步）。`clipboardClearIfToken(token)` 仅在所有权匹配时清除，精确返回 `cleared`、`ownerChanged` 或 `failed`。`clipboardReadImage(maxEdgePx, maxBytes)` 读取单张有界 PNG，超限拒绝，不识码。 |
| 屏幕采集 | `captureScreenImage(displayId, excludeSelf, maxEdgePx, maxBytes)` 单次采集指定或当前屏幕一帧，等比缩小为有界灰度 PNG 并核对 `maxBytes`，区分未授权、取消、无屏幕、超限与失败，不录制、不识码。 |
| 移动图像采集 | `pickPhotoImage(maxEdgePx, maxBytes)` 从系统相册选单张静态图并返回有界 PNG。`captureCameraImage(maxEdgePx, maxBytes)` 将相机预览亮度帧交共享 Rust 探测二维码，命中后自动采集有界灰度 PNG（不写临时文件、不解析载荷）。 |
| 常驻菜单与主窗口 | `setStatusItem` 按只读标题、`primaryReference` 与动作列表安装、更新或移除常驻图标，点击原样经 `menuSelected(reference)` 上报不透明引用，不按 `id` 推导绑定；菜单显隐与授权归 Rust 投影。`activateWindow` 显示并置前主窗口；`hideWindow` 隐藏主窗口并保留引擎。 |
| 退出与外部打开 | `requestApplicationTermination` 发起系统退出请求。`openURL` 只接受 `http`/`https`；`revealInFileManager` 在文件管理器中显示目标。 |
| 交互式网页授权 | `openWebAuth(authUrl, callbackScheme)` 启动系统网页授权并原样返回回调 URL、取消或失败，不解析或保存 OAuth 令牌。 |
| 仅 UI 窗口与安全输入通道 | 仅供已登记顶层展示入口调用，不作 Rust 效果指令：`setSecureInputActive` 开关安全键盘输入；`openWindow`、`closeWindow`、`windowWillClose`、`setWindowPresentation`、`windowInsets`、`windowInsetsChanged`、`startWindowDrag`、`performTitlebarDoubleClick`、`performWindowControl` 管理窗口与顶栏；`stateChanged` 广播无载荷刷新通知；`setMenuItems`、`menuSelected`、`requestClose`、`coordinateTermination`、`promptWindowClose`、`hideSecondaryWindow`、`restoreSecondaryWindows`、`closeSecondaryWindows`、`completeTermination` 配合 Rust 关闭协调器排空多窗口（`closeSecondaryWindows` 不判断库状态或授权）；宿主另上报锁屏、睡眠、唤醒、激活、失活与仅限文件的 `fileDropped` 事件。 |

### 禁止出现在平台层的内容

- **禁用词**：方法名、参数、事件名与存储字段严禁含产品业务词汇，词表以 [contract.rs](../crates/keeva_platform/tests/contract.rs) 与 [check_arch.py](../tools/check_arch.py) 为唯一事实源。
- **禁持状态、网络与敏感错误**：不得持有当前库、选中项、流程步骤、会话令牌、偏好或最近列表；不得比较 `epoch`/`generation`、决定关窗放行、计算菜单可用性或拼接用户文案；严禁在平台层或 Dart 私接密码库 HTTP 请求；失败回执只传 `SystemErrorDomain` 白名单与数字错误码，严禁写入路径、URL、书签、令牌或原始异常文本。
- **登记豁免**：[MainMenu.xib](../app/macos/Runner/Base.lproj/MainMenu.xib) 仅提供 AppKit 启动前静态菜单标题，运行态可用性与命令校验归 Rust。

## 完成标准

第一原则通过三道门验证：
1. **静态门禁**：`make check-arch`（[check_arch.py](../tools/check_arch.py)）检查页面通道边界、Core 零 `unsafe` / 零平台 `cfg` / 零反向依赖、禁私接 HTTP、全端禁跳测与文档断链。
2. **跨端合约测试**：[contract.rs](../crates/keeva_platform/tests/contract.rs) 与各端原生单测核对能力名、禁用词与错误映射。
3. **假平台全流程测试**：仅实现 `CAPABILITIES` 原子能力的假平台可跑通全部产品流程。
