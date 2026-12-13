# Windows 11 宿主设计

本文定义 Windows 宿主的接入计划与安全边界。能力契约见[架构边界](../architecture.md)，产品范围见[产品清单](../product.md)，窗口与交互见[UI 标准](../ui.md)，门禁见[测试规则](../testing.md)。

> [!IMPORTANT]
> 仓库已有 Windows Runner、原生能力与测试源码。构建通过不等于实机验收。安装器仍为设计稿；Windows 原生能力须逐项验收，macOS 共享测试不能替代。

## 1. 范围与第一原则

- 系统基线为 Windows 11 22H2+；计划支持 x64 与 arm64。两种架构须分别构建和验收。
- Rust Core 独占 KDBX、保存核对、授权状态机、重试与 epoch/generation 撤销。Windows 不复制选库、解锁、保存或退出流程。
- Facade 是唯一 FRB 门面与共享 HTTPS 传输层。Windows 系统代理读取留在 Facade，不给 C++ 或 Flutter 私接 HTTP。
- Flutter 只维护导航、焦点、选择、忙碌与未提交输入。原生宿主只管理系统句柄并返回事实。
- 原生实现复用 C++/WinRT 与 Win32 Runner。效果回执原样返回 Token，不比较 Token，不拼产品文案。
- `CAPABILITIES` 是 32 项契约库存，不是某个平台已实现的证明。未接入项在接入点标 TODO 并明确返回 `Unsupported`；安全存储按现有错误契约返回 `Unavailable`。

### 1.1 状态与方案归属

| 内容 | 唯一拥有者 |
| --- | --- |
| 菜单可用性、一次性命令引用、关闭批准 | Rust Core |
| 快捷键与物理按键映射、文本焦点 | Flutter 桌面命令宿主 |
| HWND、文件句柄、管道连接、TPM 密钥句柄 | Windows 原生宿主 |
| HTTP/TLS、静态系统代理执行 | Rust Facade |
| 系统支持、权限与错误事实 | 平台回执 |

阶段 0 选择静态展示能力查询，而非新增运行时能力快照。桌面形态只表示窗口与按键展示方式。它不能推出安全存储、IPC 或自动填充已接通。运行时能力快照若有需要，须先登记契约，由原生返回事实、Rust 决定业务。

## 2. 已确定的桌面方案

1. 使用 Windows 11 沉浸式无边框标题栏（`WM_NCCALCSIZE`、`DwmExtendFrameIntoClientArea`），支持系统缩放、Snap Layouts、系统菜单、DPI 与每用户单实例置前激活。非客户区交由 Flutter 视口绘制，原生通过 `windowInsets`/`windowInsetsChanged` 上报 `extendsIntoTitlebar=true`、`topInset=32`、`isMaximized` 与 `controlRects`，按钮动作走 `performWindowControl`。
2. 关闭主窗口先走共享 Rust 关闭协调器。草稿确认与保存完成后立即锁库，再隐藏至托盘。托盘「退出」走同一退出排空路径。原生不能自行批准关闭。
3. Windows 设置使用独立原生窗口，与主窗口共用一个 Flutter 引擎、一个 Dart isolate 和同一 Rust Core。Flutter 通过多 View 呈现主窗口与设置窗口，不创建设置专属引擎。macOS 保留独立设置窗口。锁库关闭设置、次级窗口与浮层并回到锁定页；已锁定时仍可重新打开应用设置。超时、锁屏与睡眠锁库不被草稿确认阻断。
4. 敏感窗口使用 `SetWindowDisplayAffinity(WDA_EXCLUDEFROMCAPTURE)`。它是系统采集限制，不承诺阻止所有截屏或同用户注入。
5. 采用 Inno Setup 传统安装器。启动时选择当前用户（默认）或所有用户；后者在进入主向导前请求 UAC 授权。程序、DLL 与助手安装到同一目录，并登记 URI 协议和 Chrome 清单。Windows 开源包采用无证书分发，不公开分发自签名证书。升级、卸载与未签名信任边界见[桌面安装器规范](installer.md)。

### 2.1 窗口、图标与崩溃证据

- `WM_SIZE` 收到 `SIZE_MINIMIZED` 时不把 Flutter 子客户区缩为零；恢复或调整窗口后再更新客户区。`WM_DPICHANGED` 应用系统建议矩形并重报控制区几何。
- 窗口与托盘图标按目标 DPI 加载。构建 32 位图标 DIB 时使用合法的 `CreateDIBSection` 位图信息与透明像素，明确 HBITMAP/HICON 所有权并释放。覆盖多屏缩放与重建场景。
- 设置窗口只拥有自己的 HWND 与 View Controller。关闭设置先经共享 Rust 关闭协调器批准，再从 Flutter 树同步拆卸对应 View，排空资源归还回执，最后销毁原生 View；不得拆卸主 View、释放共享 EffectHost 或销毁主引擎。退出应用先排空所有次级窗口，再排空主窗口。
- 单 isolate 只安装一个方法通道处理器与事件订阅。窗口展示、控制区和关闭请求通过 `windowId` 路由；`openWindow` 返回原生 View ID，`windowWillClose` 附带该 View ID。迟到的打开回执不能重新挂载已关闭的 View，旧关闭回执不能拆卸新 View。主 View 使用稳定标识，设置参数在挂载前缓冲。
- 当前 Flutter 3.50.1 的 `FlutterDesktopEngineCreateViewController` 已导出，但仍是在建接口，不是稳定公共 API。Runner 隔离其 ABI 声明；升级 SDK 必须复核导出、引擎所有权、输入路由与移除 View 的排空行为。
- 已采集的崩溃证据定位到 ANGLE 渲染路径；双引擎资源竞争只是候选原因。单引擎多 View 是设计选择，不是已证实根因，也不代表实机修复已通过。须使用合成数据库验收双窗口输入、关闭、重开、锁库与持续运行。
- 菜单、主激活引用、分隔线与快捷键遵循[桌面菜单规范](desktop-menus.md)。左键或双击直接激活主窗，右键调用系统原生菜单；外观交给系统。

## 3. 原子能力映射

下表定义验收合同，不据源码存在宣称能力可用。参数、错误与清零约束以共享能力契约为准。

| 能力 | Windows 映射与验收条件 |
| --- | --- |
| `applicationSupportDirectory` | 使用系统当前用户 LocalAppData 的 Keelune 子目录，不用漫游目录。安全信封与缓存不得进入日志或安装包。 |
| `pickOpenFile` / `pickSaveFile` | `IFileOpenDialog` / `IFileSaveDialog` 返回系统显示名与不透明引用/临时授权。选择保存位置时不创建空文件。目标去重身份与文件内容身份分开。 |
| `createReference` / `releaseReference` / `discardHandle` | 仅为文件拖入句柄签发引用、释放引用、归还未消费句柄。不可在平台解释产品流程。 |
| `readFile` | 用同一打开句柄按 `maxBytes` 限读，返回字节、稳定文件身份与可写事实。文件身份考虑卷身份和 `FILE_ID_INFO`，不用大小或修改时间代替。 |
| `atomicReplace` | 在同卷同目录写入暂存文件，`FlushFileBuffers` 后 `ReplaceFileW` 替换；返回替换后的新身份。失败结果未知时返回 `OutcomeUncertain`，不重试覆写。详见 §4。 |
| `writeNewFile` / `discardSaveGrant` | `CREATE_NEW` 独占创建并刷盘，已存在则拒绝；释放未消费授权，不删除用户已有文件。 |
| `keychainPut` / `keychainGet` / `keychainDelete` / `keychainList` | 采用 CNG `MS_PLATFORM_CRYPTO_PROVIDER` 本机 TPM 不可导出 KEK 封装 per-entry AES-256-GCM DEK 信封；支持 `whenUnlockedThisDeviceOnly` 与 `windowsHello`，拒绝 `biometryCurrentSet`。只枚举键名，不解密或触发认证。无 TPM 或未满足策略时返回 `Unavailable`。 |
| `biometricCapability` | 当本机 TPM（`MS_PLATFORM_CRYPTO_PROVIDER`）与 Windows Hello（`UserConsentVerifier`）同时可用时返回 `windowsHello`，否则返回 `unavailable`。 |
| `clipboardWrite` / `clipboardClearIfToken` | 敏感写入排除剪贴板历史与云同步，序列号作为所有权事实。持有剪贴板后再核对序列号并清除，区分 `Cleared`、`OwnerChanged`、`Failed`。须测试替换竞态与清除失败。 |
| `clipboardReadImage` | 单次读取剪贴板图像，按边长与字节预算编码有界 PNG。不识别二维码，不落盘图片。 |
| `captureScreenImage` | Windows Graphics Capture 只采一帧，按预算输出灰度 PNG，排除自身。权限、无屏幕、超限与取消均如实返回，不录制、不识码。 |
| `pickPhotoImage` / `captureCameraImage` | Windows 首版不适用，登记并返回 `Unsupported`。桌面选图仍走通用文件选择。 |
| `setStatusItem` | `Shell_NotifyIconW` 安装、更新或移除托盘。左键/双击原样提交 `primaryReference`；右键用 `CreatePopupMenu` / `TrackPopupMenuEx`，按 `separatorBefore` 分组，只返回动作引用。宿主不按 ID 推导，系统决定菜单外观。 |
| `activateWindow` / `hideWindow` / `requestApplicationTermination` | 显示、隐藏或发起系统退出请求。没有业务批准权，不能在窗口销毁前绕过 Rust 排空。 |
| `openURL` / `revealInFileManager` | `ShellExecuteW` 只接受 HTTP/HTTPS；`SHOpenFolderAndSelectItems` 定位文件。URI 授权另走 `openWebAuth`。 |
| `openWebAuth` | 默认浏览器加 `keelune://` 回调。宿主只交回原始 URL、取消或失败，PKCE/state/准确 redirect 验证归 Rust。接入前置条件见 §6。 |
| `localIpcListen` / `localIpcStop` / `localIpcSend` / `localIpcClose` | 将共享逻辑 endpoint 映射为当前用户 Named Pipe；四项只启停、发帧与关连接。信任边界见 §7。 |

桌面 UI 通道复用 `openWindow`、`closeWindow`、`stateChanged`、`windowInsets`、`windowInsetsChanged`、`windowWillClose`、拖动与标题栏双击，以及共享关闭协调器的端口。`setMenuItems` 仅适用于 macOS 系统菜单栏，Windows 用统一桌面快捷键与自包含托盘动作。`setSecureInputActive` 没有可等价的 Windows 能力，不能伪装成功；首版不调用该端口。

系统事件上报 `screenLocked`、`willSleep`、`didWake`、`appActivated`、`appDeactivated`。锁屏由 WTS 会话通知产生，睡眠由系统电源通知产生，不用失焦猜测。用户活动、锁库与计时仍由共享 Rust 决定。

## 4. 文件替换与网络文件边界

- Rust 写前读取身份与内容哈希，外改立即阻断。写后重新读取并认证解密，成功前不报告已保存。
- `ReplaceFileW` 后的文件 ID 来自替换文件，必须重新查询并返回。暂存文件的生命周期只属于单次系统写操作。
- `REPLACEFILE_WRITE_THROUGH` 不受支持，不能靠该标志声称等同 macOS `F_FULLFSYNC` 与父目录刷盘。
- 某些失败可能已经移动或替换原件。宿主需按事实分类，不把所有 Win32 失败视为原件未修改。
- 首版先验收本地 NTFS/ReFS。UNC/SMB、云同步目录、重解析点和长路径须独立验证。未证明安全发布时不自动降级原地截断覆写。

> [!WARNING]
> 写前核对与系统替换之间仍有竞态。SMB API 可调用不证明服务端原子性或断电持久性。断连或结果未知时必须返回 `OutcomeUncertain`，由 Rust 读回核对。

## 5. 安全存储策略不能同名弱化

### 5.1 `biometryCurrentSet` 与 `windowsHello`

Windows Hello 允许 PIN，也不承诺指纹/人脸集合变更使应用密钥失效。`UserConsentVerifier` 只提供验证结果，不把验证与信封解密密码学绑定。`KeyCredentialManager` 主要提供签名，不是现有解密策略的等价实现。

因此 Windows **不弱化并严禁实现 `biometryCurrentSet`**（收到该策略时明确返回 `Unavailable`），而在共享跨端契约中登记独立策略 `windowsHello`（`KeychainPolicy::WindowsHello`；macOS 与 Android 收到 `windowsHello` 时明确拒绝）：

- 当 `biometricCapability` 返回 `windowsHello` 时，Rust Core 在快速解锁注册路径下发 `KeychainPolicy::WindowsHello`。
- 写入（`keychainPut`）与交互读取（`keychainGet`）均要求非空提示语，先通过 `UserConsentVerifier` 人工确认（区分 `Cancelled`、`Unavailable`、`Failed`），再由本机 TPM KEK 封装/解封 AES-256-GCM 信封；静默读取（空提示语）直接返回 `Unavailable`，不触发验证 UI；`keychainList` 只读取未加密信封头枚举账户名，不触发 TPM 或 Hello UI。

### 5.2 `whenUnlockedThisDeviceOnly`

普通用户域 DPAPI 可随漫游配置迁移，不能单独证明仅限本机。严禁 `CRYPTPROTECT_LOCAL_MACHINE`，因为它扩大至同机其他用户。

Windows 采用 CNG `MS_PLATFORM_CRYPTO_PROVIDER` 的本机 TPM 不可导出 RSA-2048 OAEP 密钥锚定每条目随机 256 位 AES-GCM DEK 信封（AAD 绑定版本、策略与账户名以防降级或替换）。信封目录与临时文件按当前用户 ACL 隔离，原子更新并清零临时材料。没有 TPM、密钥失效或无法满足策略时明确返回 `Unavailable`，绝不静默退化为普通 DPAPI 或本地机器密钥。

> [!WARNING]
> **Windows 锁屏边界**：Windows 锁屏不会撤销已运行用户进程的 TPM 密钥句柄或进程内访问权限。宿主通过 WTS 会话锁屏通知上报 `screenLocked`，由 Rust Core 立即锁库、撤销在途结果并清零密钥内存；此 OS 行为已明确登记在边界契约中，不得将锁屏误认为 Windows 提供了类似 macOS Keychain 的硬件锁定撤销。

## 6. 网页授权与系统代理

- 当前 `PendingAuth` 无等待截止时间。默认浏览器关闭标签页也不会通知应用，因此 Windows 接入前须在 Rust 补显式取消与有界超时，不得把失焦或重新激活当取消。
- URI 冷启动与已运行实例必须汇入同一 Rust 授权状态机。单实例转发只携带原始回调，不解析令牌。须覆盖注册冲突、旧回调、重复回调、取消后回调与锁库后回调。
- 回调与授权 URL 不写日志，使用清零缓冲。URI 转发管道与浏览器消息管道不能混淆对端信任要求。
- 阶段 0 Facade 仅读取 `WinHttpGetIEProxyConfigForCurrentUser` 的静态代理与 bypass，并解析 HTTPS/HTTP/SOCKS 和 IPv6。
- PAC/WPAD 尚未实现，接入点保留 TODO；未来按 URL 在共享传输层处理 `WinHttpGetProxyForUrl`。不能声称静态代理支持等于系统自动代理支持。

## 7. Chrome 本地桥接与安装器

- 新增独立 `KeeluneNativeMessagingHost.exe`，只在 Chrome stdio 帧与管道帧之间转发字节。配对、Noise、凭证释放和 epoch 撤销继续复用 Rust。
- 管道使用当前用户 DACL 与 `PIPE_REJECT_REMOTE_CLIENTS`。双方持有对端进程句柄，核验 SID、同目录与预期程序名称。采用可信 CA 签名发行时，还须核验发布者与匹配的叶证书 SHA-1；泛化 Authenticode 成功不等于可信 Keelune 对端。
- 须防 PID 复用、可执行路径替换、管道抢占与越权连接。采用可信 CA 签名发行时，证书轮换与升级的信任策略须前置设计，不能接受任意受信发布者。无证书模式的同用户安全缺口须如实记录。
- 安装器写入 `keelune://` 协议和 `Software\Google\Chrome\NativeMessagingHosts\tech.taicheng.keelune` 清单位置。固定助手绝对路径与 `allowed_origins` 必须和扩展 ID 一致；验证注册表位数、升级、卸载与残留清单。
- Windows GitHub 开源包采用无证书、无 Authenticode 签名模式，不要求用户安装自签名根证书。现行未签名态以同用户 SID、同安装目录与精确文件名核验对端，不提供发布者身份或同用户防替换保证。未来可接入可信 CA 签名，主程序与助手必须使用同一叶证书。
- 安装器制作后解包校验架构、文件、清单、路径与 SHA-256；若采用签名还须校验信任链。双范围、升级与卸载规则见[桌面安装器规范](installer.md)。这些均待实现与验收，不通过自动启动正式应用代替校验。

> [!WARNING]
> SID 与代码签名核验不等同 macOS Hardened Runtime。Windows 首版不能据此承诺抵抗同用户进程注入。该威胁模型须在原生验收中明确记录。

## 8. 分阶段实施与 Windows 交接

| 阶段 | 改动与退出条件 |
| --- | --- |
| 0 共享基础 | Rust 托盘引用与错误域、FRB、跨端桌面命令、静态代理解析及本文设计；macOS 只验证共享代码。Windows 自动填充入口仍关闭。 |
| 1 核心宿主 | 验证现有 Windows Runner、DLL 打包、文件读写与独占建新、拖入、剪贴板、原生标题栏、防采集、锁屏/睡眠事件及关闭排空；缺失能力明确拒绝。 |
| 2 安全与桌面体验 | 先决策 Windows 安全策略与 Rust 授权超时，再实现 TPM 信封、网页授权、屏幕单帧采集、托盘与单引擎独立设置窗口。 |
| 3 浏览器与分发 | Named Pipe 对端核验、原生消息助手、传统签名安装器与清单校验；通过后才在单一能力门控中开启 Windows 自动填充。 |

### 8.1 门禁与人工验收

- 在 Windows 为 x64/arm64 分别编 Rust、Flutter 与原生单测，先编最新 Facade DLL 再编 Runner。
- 补 Windows 通道方法、事件、禁用词的双向合约，并把 C++/WinRT 源码纳入架构静态门禁。
- 用合成库覆盖独占创建、外改拒绝、替换部分失败、读回不确定、长路径、Unicode、跨卷及网络共享。
- 测试剪贴板换主、云同步与历史排除，锁屏/睡眠撤销，主窗草稿确认、托盘退出与次级窗口排空。
- 测试无 TPM、PIN/生物配置变化、取消、密钥失效、锁屏在途认证与漫游迁移。未满足策略时确认拒绝。
- 验证 Dropbox 冷启动回调、超时、取消、注册冲突和 PAC/WPAD；不以网络单测证明真实系统授权。
- 用真实 Chrome 验证安装器登记、配对、跨来源确认、锁库唤醒与单次释放。自动化互操作不等于该链路验收。
- 人工验收多屏 DPI、Snap、键盘焦点、主题/高对比、屏幕采集和安装升级卸载。不得读取真实密码库作为测试材料。

以上 Windows 项按现有源码逐项验证；缺失项待实现，其余待验收。不得据 macOS 门禁通过改标 Windows「已接通」。
