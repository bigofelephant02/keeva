# Android 14+ 宿主设计

本文定义 Android 14（API 34+）宿主对共享核心的原子能力映射、SAF 存储边界、安全配置与合约门禁。通用平台签名见[架构边界](../architecture.md)，产品范围见[产品清单](../product.md)，视觉与安全区规范见[UI 标准](../ui.md)。

## 1. 目标与范围

- **最低版本与架构**：Android 14（API 34+），Debug 与 Release APK 仅打包 `arm64-v8a`，原生库启用 16 KB 页对齐（`-Wl,-z,max-page-size=16384`）。
- **分层复用**：直接复用共享 Rust（`keelune_core`、`keelune_facade`）与 Flutter 界面（`app/lib/`）。Kotlin 宿主只实现[能力清单](../architecture.md#能力清单)中的系统原子操作，不持有业务状态，不复制产品流程。
- **系统自动填充**：`AutofillService` 与 `CredentialProviderService`（只读填充，不含 Passkey）见[Android 自动填充设计](android-autofill.md)。
- **平台不适用项**：Chrome 本地进程通信、桌面多窗口与系统菜单、屏幕截图采集（`captureScreenImage`）。

## 2. 宿主基础边界

1. **SAF 原地读写**：通过存储访问框架（`ACTION_OPEN_DOCUMENT` / `ACTION_CREATE_DOCUMENT`）原地读写本机与第三方文档提供器中的密码库。单文件 `content://` 句柄无父目录 `renameat` 权限，写入通过 `ParcelFileDescriptor` 落盘并执行 `fd.sync()`，再由 Rust 认证读回。
2. **数据目录与备份隔离**：`applicationSupportDirectory` 映射为 `Context.noBackupFilesDir`。`access-v2.json`、`connections-v1.json`、`remote-cache/`、安全存储信封与诊断日志均绑定当前设备且不随云备份迁移；`AndroidManifest.xml` 固定 `android:allowBackup="false"`。
3. **窗口安全区与防截屏**：`MainActivity` 继承 `FlutterFragmentActivity` 以承载 `BiometricPrompt`。启用端到端布局，由 Flutter `MediaQuery` 与 `KWindowChrome` 消费状态栏、挖孔区、导航栏与软键盘边距。Release 构建启用 `FLAG_SECURE`。
4. **TLS 系统校验器装配**：宿主启动时为 `rustls-platform-verifier` 初始化 JVM 与应用上下文，使共享 Rust HTTP 传输直接使用 Android `TrustManager` 校验证书链。

## 3. 平台原子能力映射

通用参数、回执契约与禁用词规则见[架构边界](../architecture.md#能力清单)。下表仅列出 Android 特有实现约束：

| 能力 | Android 特有实现约束 |
| --- | --- |
| `pickOpenFile` / `readFile` / `releaseReference` | 自定义扩展名（`.kdbx` / `.keyx`）传入 `*/*` 防止系统选择器灰显，申请或释放持久 URI 权限；`readFile` 在单描述符上按 `maxBytes` 流式限读并提取 `FileIdentity` 与可写状态，失败或超限立即清零缓冲。 |
| `pickSaveFile` / `writeNewFile` / `discardSaveGrant` | `ACTION_CREATE_DOCUMENT` 会立即创建 0 字节占位文件：宿主登记单次 `grant` 并按规范化 URI 提供 `destinationIdentity`；`writeNewFile` 核对目标仍为 0 字节后写入并 `fd.sync()`；`discardSaveGrant` 调用 `DocumentsContract.deleteDocument` 删除未消费的空占位文件。 |
| `atomicReplace` | 通过 `openFileDescriptor(uri, "rwt")`（或读写截断）写入完整密文并调用 `fd.sync()`，返回更新后的 `FileIdentity` 供 Rust 读回校验。 |
| `biometricCapability` | 调用 `BiometricManager.canAuthenticate(BIOMETRIC_STRONG)` 查询强生物识别可用性，不弹出认证界面。 |
| `keychainPut` | `biometryCurrentSet` 要求非空本地化 `prompt`：使用 `AndroidKeyStore` RSA-OAEP 密钥对（私钥要求 `AUTH_BIOMETRIC_STRONG` 且随生物识别集合变更失效），封装前先通过 `BiometricPrompt.CryptoObject` 完成生物识别验证，验证通过后再用公钥封装临时 AES-256-GCM 密钥与载荷并原子写入 `noBackupFilesDir/secure_store/`；空 `prompt`、取消或验证失败均不落盘并清零缓冲。`whenUnlockedThisDeviceOnly` 传空 `prompt`，使用对称 AES-256-GCM（`setUnlockedDeviceRequired(true)`）。 |
| `keychainGet` / `keychainDelete` / `keychainList` | `keychainGet` 在 `prompt` 为空时禁止弹窗（`biometryCurrentSet` 直接返回 `unavailable`），非空时通过 `BiometricPrompt.CryptoObject` 解密；捕获 `KeyPermanentlyInvalidatedException` 时清理失效密钥与信封并返回 `notFound`。`keychainDelete` 同时清理密钥别名与信封文件；`keychainList` 仅枚举信封头部登记的 `account`。 |
| `clipboardWrite` / `clipboardClearIfToken` / `clipboardReadImage` | 敏感文本附加 `ClipDescription.EXTRA_IS_SENSITIVE` 并签发所有权令牌，`clipboardClearIfToken` 区分 `cleared`、`ownerChanged` 与 `failed`；`clipboardReadImage` 校验像素与字节上限后返回有界 PNG，不识别二维码。 |
| `pickPhotoImage` | 使用 `PickVisualMedia` 选定单张静态图片（无需存储权限），校验尺寸与字节预算后返回有界 PNG，不解析条码。 |
| `captureCameraImage` | 拉起沉浸式 `CameraCaptureActivity`，绑定 CameraX 预览与 `YUV_420_888` 帧分析（支持点按对焦与手电筒，**无手动快门回退**）。`QrFrameTrigger` 节流提取有界 Y 亮度平面，经 JNI 调用共享 Rust `probeLumaQrPresence` 仅做二维码存在性探测（Kotlin 不解码二维码文本）；命中后自动定格，将完整帧按 `maxEdgePx` 等比缩小编码为有界灰度 PNG 返回并清零亮度缓冲。 |
| `openURL` / `openWebAuth` | `openURL` 仅放行 `http` / `https`；`openWebAuth` 通过 Custom Tabs 发起网页授权并经自定义协议 Activity 交回原始回调 URL、取消或失败事实，不解析令牌。 |
| 系统事件流 | `EventChannel` 上报 `screenLocked`、`willSleep`、`didWake`、`appActivated`（`onResume` 触发宿主按墙钟重算 Doze 期间到期的自动锁定与剪贴板清除）与 `appDeactivated`。 |

### 3.1 明确返回 `unsupported` 的能力与桌面专属端口

- **登记并返回 `unsupported`（12 项）**：`createReference`、`discardHandle`、`localIpcListen`、`localIpcStop`、`localIpcSend`、`localIpcClose`、`captureScreenImage`、`setStatusItem`、`activateWindow`、`hideWindow`、`requestApplicationTermination`、`revealInFileManager`。
- **桌面仅 UI 窗口端口**：Android 上 `usesDesktopWindows` 为 `false`，不调用 `openWindow`、`closeWindow`、`setMenuItems`、`windowInsets` 等桌面窗口端口；进程内多引擎通过 `"stateChanged"` 通知刷新共享状态。`VaultInfoPanel` 与 `UnlockPage` 在 Android 上隐藏「在 Finder 中显示」，目录信息缺失时不渲染空白目录行。

## 4. SAF 文件身份、非原子写入与错误映射

### 4.1 文件身份（`FileIdentity`）

- `scope` 取 `uri.authority`；`value` 取稳定的 `DocumentsContract.getDocumentId(uri)`（本机存储提供器在 `Os.fstat(fd)` 返回非零 `st_dev` / `st_ino` 时附加 `st_dev:st_ino`）。
- **禁止**把文件大小或修改时间放入 `FileIdentity`，否则跨设备更新后会被误判为文件被替换；外部修改由 Rust 通过内容 SHA-256 校验。无法取得稳定 `documentId` 时返回 `null`，由 Rust 按规则降为只读打开。

### 4.2 非原子写入边界与保护

1. **写前核对**：保存前 Rust 先经 `readFile` 核对 `FileIdentity` 与原件 SHA-256；检测到外部修改时阻断写入并保留草稿。
2. **原地写入与刷盘**：SAF 单文件授权无法执行同卷 `renameat`，Kotlin 经 `ParcelFileDescriptor` 写入完整候选密文后强制执行 `fd.sync()`。
3. **写后认证读回**：落盘后 Rust 重新调用 `readFile` 读回并认证解密，核对一致才报告保存成功。
4. **不确定结果保护**：截断或写入中途若遇断电、系统强杀或提供器异常，结果未知时宿主必须返回 `outcomeUncertain`，严禁伪造成功或未修改。

> [!WARNING]
> Android SAF 原地写入不是 POSIX 原子替换。断电、进程强杀或云盘提供器中断可能留下截断文件。使用第三方同步目录时应在云端开启历史版本保留。

### 4.3 系统错误域白名单

- 底层 I/O `ErrnoException` 映射为 `posix` + `errno`；生物识别错误映射为 `android_biometric` + 原生整数 `errorCode`（禁传 `errString`）。
- Keystore 异常映射为 `android_keystore` 受控整数码：`1` `InvalidAlgorithmParameterException`、`2` `ProviderException`、`3` `KeyStoreException`、`4` `KeyPermanentlyInvalidatedException`、`5` `UserNotAuthenticatedException`、`6` `KeyMissingException`、`7` 其他 `GeneralSecurityException`。严禁将异常文本、`content://` URI 或密钥材料写入日志。

## 5. 构建链与合约门禁

- **产物与加载**：`keelune_facade` 编译 `cdylib` 产出 `aarch64-linux-android` 的 `libkeelune_facade.so`（带 16 KB 页对齐），打包进单 ABI `arm64-v8a` APK；Dart 在 Android 通过 `ExternalLibrary.open('libkeelune_facade.so')` 加载。
- **双向合约测试**：[contract.rs](../../crates/keelune_platform/tests/contract.rs) 静态校验 Kotlin 宿主通道：
  1. Kotlin `MethodChannel` 分发表（`PlatformChannelHandler.kt` 及 5 个子分发器）精确覆盖 `CAPABILITIES` 的 32 项原子能力加宿主状态通知 `"stateChanged"`，共 **33** 项；
  2. Kotlin `EventChannel` 发送的 `SYSTEM_EVENTS` 精确匹配上述 5 类系统事件，且全部在 `effect_host.dart` 中处理；
  3. 专用自动填充通道 `keelune/system_fill` 与 Dart 侧方法集合双向一致，且 `completeFill` 不向 Dart 传输明文密码或 TOTP。
- **门禁与真机边界**：`make build-android` 与 `make test-android` 登记见[测试规则](../testing.md#4-门禁)。合约单测与 APK 构建通过不代表真机 SAF 提供器、强生物识别硬件、`FLAG_SECURE` 或独立客户端互操作已验收，交付前须在 Android 14+ 真机完成人工验证。
