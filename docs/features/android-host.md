# Android 14+ 宿主设计

> 状态：A1–A4 核心宿主与移动端能力已接通；Android 14+ 真机人工验收与独立 KeePass 客户端互操作待执行。

本文定义 Android 14（API 34+）宿主接入 Keelune 共享核心的原子能力映射、存储访问边界、安全配置与构建门禁。架构原则见[架构边界](../architecture.md)，产品行为见[产品清单](../product.md)，视觉与安全区规则见[UI 标准](../ui.md)。

## 1. 目标与范围

- **最低版本与架构**：Android 14（API 34+）。Debug 与 Release APK 仅打包 `arm64-v8a`。原生库启用 16 KB 页对齐（`-Wl,-z,max-page-size=16384`）。
- **代码复用**：直接复用共享 Rust（`keelune_core`、`keelune_facade`）与 Flutter 移动端界面（`app/lib/`）。平台只实现[能力清单](../architecture.md#能力清单)中的系统操作，不持有业务状态，也不复制产品流程。
- **不在本轮范围**：Chrome 本地进程通信、桌面多窗口与系统菜单、屏幕截图采集（`captureScreenImage`）、Passkey 写入与创建。
- **Android 系统自动填充**：已接入 `AutofillService` 与 Android 14+ `CredentialProviderService`（只读填充，不含 Passkey），详细分层与安全设计见[Android 自动填充设计](android-autofill.md)。

## 2. 已批准的关键决定

1. **SAF 原地读写与非原子边界**：使用存储访问框架（SAF，`ACTION_OPEN_DOCUMENT` / `ACTION_CREATE_DOCUMENT`）原地读写本机与第三方同步目录中的密码库。因为单文件 `content://` 句柄不支持同卷父目录 `renameat`，平台改用 `ParcelFileDescriptor` 写入并调用 `fd.sync()`，随后由 Rust 读回解密验证。
2. **本机数据目录与备份隔离**：`applicationSupportDirectory` 映射到 `Context.noBackupFilesDir`。`access-v2.json`、`workspace.json`、`settings.json` 与诊断日志均为明文设备绑定状态，且 SAF 授权与硬件密钥不可跨设备迁移。快速解锁密文文件同样保存在 `noBackupFilesDir`。`AndroidManifest.xml` 设置 `android:allowBackup="false"`，关闭系统自动云备份。
3. **宿主窗口与截屏防护**：主 `Activity` 继承 `FlutterFragmentActivity` 以承载 `BiometricPrompt` 验证界面。启用端到端布局并由 Flutter 的 `MediaQuery` 与 `KWindowChrome` 消费状态栏、挖孔区、导航栏与软键盘安全区。Release 构建启用 `FLAG_SECURE` 限制系统截屏与近期任务缩略图泄露；Debug 构建可按需关闭。

## 3. 平台原子能力映射

平台通道（`keelune/platform` 与 `keelune/platform/events`）只使用操作系统名词与结构化错误码，遵守[禁用词约束](../architecture.md#禁止出现在平台层的内容)。

### 3.1 Android 宿主接入能力

| 能力 | Android 实现边界 |
| --- | --- |
| `applicationSupportDirectory` | 返回 `Context.noBackupFilesDir` 的绝对路径。 |
| `pickOpenFile` | 调用 `ACTION_OPEN_DOCUMENT` 选定单个文件。因 Android `MimeTypeMap` 不识别 `.kdbx` / `.keyx`，传入自定义扩展名时传 `*/*` 以防选择器灰显。取得持久读写或只读 URI 权限，返回 URI 字符串作为 `reference`，附带系统 `COLUMN_DISPLAY_NAME` 与 `writable` 状态。 |
| `readFile` | 通过 `ContentResolver.openFileDescriptor(uri, "r")` 在单个描述符上限量流式读取不超过 `maxBytes` 的字节，同时提取 `FileIdentity` 与可写状态。失败或中途超限时立即清零局部缓冲区。 |
| `releaseReference` | 释放 `ContentResolver.releasePersistableUriPermission` 持久权限。 |
| `pickSaveFile` | 调用 `ACTION_CREATE_DOCUMENT`。因系统立即建立 0 字节占位文件，宿主登记单次写授权 `grant` 与目标 URI，并按规范化 URI 去重，避免创建库与密钥文件选到同一位置时绕过 `create.rs` 的 `same_destination` 校验。 |
| `writeNewFile` | 核对 `grant` 未消费且目标文件当前大小为 0 字节（非空返回 `alreadyExists`）。写入字节并调用 `fd.sync()`，申请持久 URI 权限，再读回 `FileIdentity` 与引用。 |
| `discardSaveGrant` | 注销未使用授权，并通过 `DocumentsContract.deleteDocument` 清理未写入的 0 字节占位文件。 |
| `atomicReplace` | 通过 `openFileDescriptor(uri, "rwt")` 或读写截断写入并调用 `fd.sync()`，再重新提取 `FileIdentity` 返回给 Rust 核对与读回验证。 |
| `biometricCapability` | 使用 `BiometricManager.canAuthenticate(BIOMETRIC_STRONG)` 查询强生物识别可用性，不发起认证界面。 |
| `keychainPut` | `biometryCurrentSet` 使用 `AndroidKeyStore` 非对称封装：RSA-OAEP 密钥对（私钥启用 `PURPOSE_DECRYPT`、`setUserAuthenticationRequired(true)`、`setInvalidatedByBiometricEnrollment(true)` 与 `setUserAuthenticationParameters(0, AUTH_BIOMETRIC_STRONG)`），写入时仅用公钥加密（直接封装或包裹临时 AES-256-GCM DEK），无需生物识别弹窗。`whenUnlockedThisDeviceOnly` 使用对称 AES-256-GCM（`setUnlockedDeviceRequired(true)`）。密文落盘到 `noBackupFilesDir` 按 `account` 索引的隔离文件。 |
| `keychainGet` | 若 `prompt` 为空，禁止弹出系统认证，直接尝试读取并解密（`biometryCurrentSet` 在无授权会话时返回 `unavailable`）。`prompt` 非空时拉起 `BiometricPrompt` 并携带私钥 `CryptoObject` 完成解密。生物识别集合变更导致 `KeyPermanentlyInvalidatedException` 时，清理失效密钥与密文并返回 `notFound`。 |
| `keychainDelete` | 删除对应密钥别名与 `noBackupFilesDir` 密文文件。 |
| `keychainList` | 仅列出本应用在 `noBackupFilesDir` 安全存储命名空间下登记的 `account` 列表，不解密内容、不触发验证。 |
| `clipboardWrite` | 写入 `ClipboardManager`。`concealed` 为真时在 `ClipDescription` 附加 `ClipDescription.EXTRA_IS_SENSITIVE`，并返回单调递增或随机所有权令牌。 |
| `clipboardClearIfToken` | 核对当前系统剪贴板仍匹配传入令牌时调用 `clearPrimaryClip()`。令牌不匹配或内容已变更时返回 `false`（`OwnerChanged`）。 |
| `openURL` | 只允许 `http` 与 `https` 协议，使用系统浏览器 `Intent.ACTION_VIEW` 打开。 |
| 系统事件流 | 通过 `EventChannel` 上报 `screenLocked`（`ACTION_SCREEN_OFF` / `KeyguardManager` 锁定广播）、`appActivated`（`onResume` 时发送，并触发 `effect_host.dart` 按墙钟立即重算 Doze 期间过期的 `WakeAt` 自动锁定与剪贴板清除期限）、`appDeactivated`（`onStop`）、`willSleep` 与 `didWake`。桌面 `requestClose` / `applicationWillTerminate` 关闭流程不适用于 Android。 |
| `pickPhotoImage` | 调用系统相册 `PickVisualMedia` 选取单张图片，仅按有界像素尺寸下采样并编码为有界 PNG 字节数组返回，不解析图片内容。 |
| `captureCameraImage` | 拉起沉浸式 `CameraCaptureActivity`，使用 CameraX 绑定预览、单帧拍摄与后台预览帧分析。预览帧在内存中检测二维条码出现以自动触发快门，同时提供手动快门回退、点按对焦与手电筒开关。自动或手动触发均只交付单帧完整的有界灰度 PNG 字节数组（不写磁盘临时文件、不输出连续视频流、不裁剪单码区域、不解析条码载荷或筛选候选）。 |
| `clipboardReadImage` | 从系统剪贴板读取 `image/*` 项的有界 PNG；无图像返回 `empty`，超限返回 `tooLarge`，只读不解码业务内容；移动端 TOTP 设置页已接入「读取剪贴板」入口。 |

### 3.2 移动端二维码采集（复用 `totp::qr`）

- 共享 Rust `totp::qr` 核心已接入 `PickVisualMedia` 相册选图（`pickPhotoImage`）、CameraX 单帧拍摄（`captureCameraImage`）与剪贴板读图（`clipboardReadImage`）整条链路，移动端 TOTP 设置页已提供「扫描二维码」「从相册选图」「读取剪贴板」与「手动输入」入口。
- 相机预览可检测 Y 平面中二维条码出现以自动触发快门，并立即丢弃探测所得文本；自动触发与手动快门均编码并交回完整图像帧的有界灰度 PNG（不裁剪单码区域），使条码内容解码、`NotOtpAuth`、`MultipleQrCodes`、`UnsupportedHotp`、参数校验及会话/草稿修订撤销仍由共享 Rust 独占判定。
- 跨层链路覆盖 `docs/architecture.md`、`crates/keelune_platform`、`crates/keelune_core/src/session/draft/totp_setup.rs`、`crates/keelune_facade`（`make frb`）、`app/lib/platform/platform_channel.dart`、`app/lib/host/effect_host.dart`、`app/lib/pages/workspace_totp_setup.dart`、Android Kotlin 宿主（`MobileImageCapture.kt`、`CameraCaptureActivity.kt`、`QrFrameTrigger.kt`、`BoundedImageCodec.kt`），以及 macOS `app/macos/Runner/MainFlutterWindow.swift`（显式返回 `unsupported`）。

### 3.3 明确返回 `unsupported` 的能力

以下能力在 Android 不适用或本轮不做，Kotlin 通道方法表仍完整登记并在调用时明确返回 `unsupported`（与[能力清单](../architecture.md#能力清单)保持双向一致）：

- 桌面文件拖放句柄：`createReference`、`discardHandle`（后续若接入平板拖放再补 TODO）。
- Chrome 本地进程通信：`localIpcListen`、`localIpcStop`、`localIpcSend`、`localIpcClose`。
- 屏幕截图：`captureScreenImage`。
- 桌面菜单、常驻图标与窗口管理：`setMenuItems`、`setStatusItem`、`activateWindow`、`hideWindow`、`requestApplicationTermination`、`revealInFileManager`。

### 3.4 仅 UI 窗口端口与桌面专属界面适配

- `openWindow`、`closeWindow`、`stateChanged`、`windowInsets`、`startWindowDrag`、`performTitlebarDoubleClick` 与 `setSecureInputActive` 属于桌面可选端口。Android 上 `usesDesktopWindows` 为 `false`，设置页走应用内路由，安全区由 Flutter `MediaQuery` 与 `KWindowChrome` 直接消费，不请求桌面窗口端口。
- `app/lib/pages/vault_info_panel.dart` 与 `app/lib/pages/unlock_page.dart` 中「在 Finder 中显示」（`showReveal`）仅在 `usesDesktopWindows` 成立时显示；当 Android SAF 未返回人类可读目录路径或 `directory` 为空时，隐藏「所在目录」行或按安全文本呈现，不展示空白占位。

## 4. SAF 文件身份、非原子写入与错误映射

### 4.1 文件身份（`FileIdentity`）

- `scope` 固定为 `uri.authority`（例如 `com.android.externalstorage.documents`）。
- `value` 仅包含稳定文档标识：取 `DocumentsContract.getDocumentId(uri)`；对本机存储提供器（例如 `com.android.externalstorage.documents`）且 `Os.fstat(fd)` 返回非零 `st_dev` / `st_ino` 时可附加 `st_dev:st_ino`。
- **禁止**把 `st_size`、`st_mtim` 或 `lastModified` 放入 `FileIdentity`：Rust 在锁定状态重启、重试或解锁时会把历史身份与新读取身份做严格相等比对（见 `crates/keelune_core/src/session/access/files.rs`），纳入大小或修改时间会导致跨设备同步修改后被误判为「文件已被替换」而拒绝解锁；解锁后的外改与读回核对由 Rust 通过内容 SHA-256 完成。
- 无法提供稳定 `documentId`（例如临时内容或无稳定标识的提供器）时返回 `null`；Rust 按现有规则允许只读解锁并阻断写入。

### 4.2 非原子写入边界与保护

1. **写前核对**：保存前 Rust 先通过 `readFile` 核对目标 `FileIdentity` 与内容 SHA-256 哈希；发现外部修改时立即阻断覆盖并保留草稿。
2. **原地写入与刷盘**：SAF 单文件授权没有父目录写权限，无法执行 POSIX 同卷 `renameat`。Android 写入通道经 `ParcelFileDescriptor` 写入完整密文后必须执行 `fd.sync()`。
3. **写后核对**：写入结束后，Rust 重新通过 `readFile` 读回新文件并解密验证，确认完整后才向 UI 报告保存成功。
4. **中断风险**：在 `ParcelFileDescriptor` 截断并写入过程中若发生设备断电、进程被杀或同步盘强行中断，目标文件可能处于部分写入或截断状态。写入或刷新步骤异常且结果未知时，宿主必须返回 `outcomeUncertain`，不得伪造成功或失败未改。

> [!WARNING]
> Android SAF 原地写入不是 POSIX 原子替换。断电、系统强杀或远端存储驱动异常可能截断目标密码库。依赖第三方网盘自动同步时，应在云端保留历史版本快照。

### 4.3 系统错误域白名单

- 文件描述符与底层 I/O 的 `ErrnoException` 优先映射为 `SystemErrorDomain::Posix`（`posix` + `errno`）。
- Android 生物识别与 Keystore 白名单域已扩展至 `keelune_platform::SystemErrorDomain`、`keelune_facade` FRB 类型与 `app/lib/host/effect_host.dart`：
  - `android_biometric`：透传 `BiometricPrompt` 回调的原生整数 `errorCode`（禁止传 `errString`）。
  - `android_keystore`：受控整数分类码（禁止传原始异常类名或文本）：
    - `1`：`InvalidAlgorithmParameterException`
    - `2`：`ProviderException`
    - `3`：`KeyStoreException`
    - `4`：`KeyPermanentlyInvalidatedException`
    - `5`：`UserNotAuthenticatedException`
    - `6`：`KeyMissingException`
    - `7`：其他 `GeneralSecurityException`（含加解密认证失败等）
- 禁止把原始异常文本、`errString`、`content://` URI、文件名或密钥材料写入诊断日志。

## 5. 构建链、桥接与门禁

- **Cargo 输出**：在 `crates/keelune_facade/Cargo.toml` 增加 `cdylib`，使 Rust 编译产出 `libkeelune_facade.so`。
- **Dart 动态库加载**：在 `app/lib/main.dart` 按运行平台区分 `ExternalLibrary`：Apple 平台保留 `ExternalLibrary.process(iKnowHowToUseIt: true)`，Android 加载 `ExternalLibrary.open('libkeelune_facade.so')`。
- **NDK 交叉编译**：使用 Android NDK 工具链只编译 `aarch64-linux-android` 目标。传参 `-Wl,-z,max-page-size=16384`。将产物放入 `app/android/app/src/main/jniLibs/arm64-v8a/libkeelune_facade.so`。
- **APK 架构限制**：Flutter 使用 `--target-platform android-arm64`。Gradle 设置 `arm64-v8a` 过滤，并排除其他架构的依赖库。打包排除规则适用于 Debug 与 Release。`make build-android` 检查最终 APK 仅含 `arm64-v8a`。
- **双向合约测试**：扩展 `crates/keelune_platform/tests/contract.rs`，为 Kotlin 宿主设置独立断言集合（不照搬 Swift 的 7 个桌面 UI 窗口端口与 9 类桌面/IPC 事件）：
  1. Kotlin `MethodChannel` 分发表必须精确等于 `CAPABILITIES` 的 32 项能力（无遗漏、无未登记、无禁用词）；
  2. Kotlin `EventChannel` 发送的事件集必须精确匹配 Android 声明的 5 类 `SystemEvent`（`screenLocked`、`willSleep`、`didWake`、`appActivated`、`appDeactivated`），且为 Dart 接收事件集的子集。
- **Makefile 与测试规则**：接入代码时在根目录 `Makefile` 新增 `build-rust-android`、`build-android` 与 `test-android`（运行 JVM / Instrumentation 合约单测），并同步登记到[测试规则](../testing.md#4-门禁)。

## 6. 实施切片与验收范围

Android 宿主在 GitHub 父议题 [#5](https://github.com/iamdennisme/keelune/issues/5) 下分四个切片推进（交付前以真机实测结果更新[产品清单](../product.md)）：

- **A1（[#6](https://github.com/iamdennisme/keelune/issues/6)）宿主工程、构建链与双向合约门禁**：完成 `cdylib`、Android 工程脚手架、16 KB 页对齐、`noBackupFilesDir` 通道、占位 `unsupported` 方法表、`VaultInfoPanel` 仅桌面显示「在 Finder 中显示」与空目录适配，以及 `contract.rs` Kotlin 独立断言。
- **A2（[#7](https://github.com/iamdennisme/keelune/issues/7)）SAF 原地读写、新建占位清理与文件合约测试**：完成 `pickOpenFile`（自定义扩展名 `*/*` 策略）、`readFile`、`releaseReference`、`pickSaveFile`（规范化 URI 去重）、`writeNewFile`、`discardSaveGrant`、`atomicReplace`、稳定 `FileIdentity`（不含大小与修改时间）及 Kotlin 文件合约单测。
- **A3（[#8](https://github.com/iamdennisme/keelune/issues/8)）Keystore 快速解锁、敏感剪贴板与系统事件**：完成 `biometricCapability`、`keychain*`（`biometryCurrentSet` 非对称公钥写/私钥 `BiometricPrompt.CryptoObject` 解密、`whenUnlockedThisDeviceOnly` 对称 AES-256-GCM）、`clipboard*`、`openURL`、锁屏与 `onResume` 唤醒重算 `WakeAt` 事件流，及 Kotlin 安全存储与剪贴板单测。
- **A4（[#9](https://github.com/iamdennisme/keelune/issues/9)）移动端二维码采集、端到端安全区走查与真机验收**：打通 `PickVisualMedia` 与 CameraX 单帧采集全链路跨层文件（含 `totp_setup.rs`、`make frb` 与 macOS `MainFlutterWindow.swift` 占位），完成 Android 14/15 端到端布局、三键导航、软键盘、返回手势、1.3 倍字号与独立 KeePass 客户端 KDBX 4.0/4.1 互操作真机验收。

> [!IMPORTANT]
> 单元测试与合约测试通过不代表真机 SAF 同步盘、强生物识别硬件、系统截屏阻断或独立客户端互操作已验收。最终交付必须在真实 Android 14+ 设备完成人工验收并记录结果。
