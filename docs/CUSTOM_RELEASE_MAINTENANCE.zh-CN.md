# Keeva Android、Windows 与 Chrome 自定义发布维护指南

本文记录基于官方 Keeva 的自定义 Android 自动填充修复、验证证据、版本映射、长期签名保护、签名限制和后续同步官方更新的流程。当前自定义发布号为 `1.2.1-custom.1`；`1.2.0-custom.1` 是本分支上一轮 Windows/Chrome 自定义发布，`1.1.0` 仅用于指代官方基线或手机反馈所用的来源版本。

## 基线与范围

| 项目 | 值 |
| --- | --- |
| 上游仓库 | `https://github.com/iamdennisme/keeva` |
| 个人 fork 与分支 | `https://github.com/bigofelephant02/keeva`，`fix/windows-extension-compat` |
| 本轮基线提交 | `11ef2440b76f5da57ef573f4b9215bda4fcce13d` |
| 自定义发布号 | `1.2.1-custom.1` |
| 本轮构建工作树 | `E:\Worktrees\keeva\_root\temp-worker-01a2-android` |

本轮只在获批的隔离工作树中修改 `app/android` 的 Kotlin 服务与测试、同步版本契约和维护文档，并重建 Android arm64 APK。初次构建的临时签名包随后由长期自定义密钥重签替换；Chrome 与 Windows 仅同步版本映射并通过契约测试，未重建对应产物。没有提交、推送、创建 PR，也没有修改本机已安装应用、Chrome、手机或用户数据。

## 手机现象与根因判断

用户提供的现场信息如下：

| 项目 | 现场值或现象 |
| --- | --- |
| 设备 | Android 16，`2410DPN6CC`，构建 `BP2A.250605.031.A3` |
| 浏览器 | Chrome `159.0.8154.81` |
| Keeva | 从开源版本下载的 `1.1.0` |
| 开关状态 | Android 自动填充服务列表已勾选 Keeva；Chrome 已选择“使用其他自动填充服务” |
| 复现 | 彻底关闭并重开 Chrome 后，普通登录页仍无钥匙图标，也无 Keeva 或“解锁 Keeva”入口 |

基线 `KeevaAutofillService.kt` 的填充异常边界不完整：`onFillRequest` 没有在调用异步执行器前统一捕获异常；调度器只捕获 `RuntimeException` 并以 `onSuccess(null)` 吞掉；后台任务中的 `prepareBackend`、`parseForm`、`backend.query` 抛错会直接逃逸；主线程中的 `sinkFactory`、RemoteViews/PendingIntent/Dataset/FillResponse 构建也没有错误回调。Android `AutofillService` 约定每次请求必须最终且仅一次完成 `FillCallback`，异常逃逸或回调缺失时，Chrome 可能只收到空响应或超时，从而完全不显示填充入口，甚至使服务进程异常退出。

该缺口属于可由源码与失败注入测试直接证明的确定缺陷；但由于本轮没有访问 adb 或手机 logcat，尚不能证明它就是该台设备本次无入口的唯一触发原因。没有密码库、库锁定但查询未形成可用入口、库已解锁但没有匹配站点时，合法返回空响应或特定锁定项也会影响界面表现；OEM 自动填充限制、Chrome 159 行为、凭据提供器配置和站点匹配均不能在没有现场日志时被排除。`compatibility-package`、Manifest 权限、Rust/vault 逻辑和 `READ_USER_DICTIONARY` 均未改动。

## 修复内容

| 编号 | 模块名 | 代码位置 | 具体增删改 | 预期行为 |
| --- | --- | --- | --- | --- |
| 01 | `app/android` | `KeevaAutofillService.kt:102-168` | 为 `onFillRequest` 增加外层异常捕获、主线程投递失败回退和原子一次性完成保护 | 同步调度、权限监听注册、取消或空结构处理都不会泄漏异常，也不会重复回调 |
| 02 | `app/android` | `KeevaAutofillService.kt:175-273` | 重构 `executeFillRequestAsync`，覆盖后台准备、解析、查询、主线程响应构建与投递异常 | 任意异常只触发一次 `FillCallback.onFailure`；成功、取消和无结果路径仍只发送一次 |
| 03 | `app/android` | `KeevaAutofillService.kt:470` | 新增通用失败文案 `Keeva 无法完成自动填充请求` | 不向系统回调、日志或用户暴露异常对象、内部堆栈、凭据或站点信息 |
| 04 | `app/android` | `SystemAutofillAdapterTest.kt:111-171`、`544-636`、`648-697` | 新增统一失败断言辅助函数和 4 个失败注入测试，并给原异步测试补充 `deliverFailure` 断言 | 覆盖调度器、`prepareBackend`、`parseForm`、`backend.query`、`sinkFactory`、`addDataset` 与 `mainPoster` 异常 |
| 05 | `app` | `pubspec.yaml:19` | 版本从 `1.2.0+4` 升至 `1.2.1+5` | Android `versionName=1.2.1`、`versionCode=5`，并为 Windows/Linux/macOS 版本来源提供统一数值 |
| 06 | `installer` | `spec.json:5`、`tools/tests/test_check_installer.py:36-39` | 发布号升至 `1.2.1-custom.1`，固定 Chrome 与 Flutter 映射断言 | 打包和发布契约拒绝旧版本或自定义号漂移 |
| 07 | `extensions/chrome` | `manifest.json:5` | Chrome manifest 版本升至 `1.2.1.1` | 保持 Chrome 纯数字版本规则，第三段对应自定义序号 |
| 08 | `website` | `index.html:100` | 当前发布徽标改为 `v1.2.1-custom.1` | 网站展示与发布号一致 |
| 09 | 仓库文档 | `CHANGELOG.md:5-15`、本文件 | 记录 Android 异常回调修复、版本映射、设备现象、验证、签名和官方同步建议 | 后续维护者可复现版本、校验产物并安全同步上游 |

异常路径用以下规则处理：

```mermaid
flowchart TD
    A["onFillRequest"] --> B{"同步初始化或调度异常?"}
    B -- 是 --> F["completeFailure: onFailure(通用文案), 仅一次"]
    B -- 否 --> C["后台 prepareBackend -> parseForm -> backend.query"]
    C --> D{"取消、无结构、解析为空或 InvalidRequest?"}
    D -- 是 --> S["onSuccess(null), 仅一次"]
    D -- 否 --> E{"后台异常或主线程构建异常?"}
    E -- 是 --> F
    E -- 否 --> R{"Locked 或 Candidates 产生数据集?"}
    R -- 是 --> G["onSuccess(FillResponse), 仅一次"]
    R -- 否 --> S
```

外层 `onFillRequest` 与内部 `executeFillRequestAsync` 各自持有 `AtomicBoolean`，分别防止系统回调重复和异步结果重复投递。`mainPoster` 本身抛错时仅执行一次同步回退，`FillCallback` 已消费后即使回调实现再抛异常也不会重试。

## 版本策略与映射

自定义版本以官方语义化版本为基线，ASCII 发布号使用 `<upstream>-custom.<revision>`。每次发布同时更新下表全部来源，并由 `tools/installer/spec.py` 在打包时交叉校验。

| 使用位置 | `1.2.1-custom.1` 的实际值 | 约束与来源 |
| --- | --- | --- |
| 可读发布号、产物名、Release 标签 | `1.2.1-custom.1` / `v1.2.1-custom.1` | `installer/spec.json` 的 `release_version` |
| Flutter、Android 与 Windows 版本来源 | `1.2.1+5`；Android `versionName=1.2.1`、`versionCode=5` | `app/pubspec.yaml`；Android 版本号必须为数字 |
| Chrome 扩展 manifest | `1.2.1.1` | `extensions/chrome/manifest.json`；Chrome 只接受 1–4 段纯数字 |
| Windows 安装器版本资源 | `1.2.1.5` | Inno `VersionInfoVersion`；第四段对应 Flutter build number |
| Linux 与 macOS 文件名 | `1.2.1-custom.1` | 由共享安装器规范生成；Apple Bundle 字段使用 `1.2.1` 与 `5` |

版本递增规则：

1. 日常自定义修订递增 `-custom.N`，同时分配新的 Flutter build number，并更新 Chrome 与 Windows 数值映射。
2. 同步上游新发布后，以新的上游 `X.Y.Z` 为基线重新开始 `-custom.1`。
3. 不得复用已经交付的自定义号；产物错误时递增 `custom.N`，不覆盖旧产物或旧标签。

## 验证记录

以下检查均在本轮隔离工作树中完成。源码与 Android 构建工具位于 `.tooling`；长期密钥重签使用仓库外临时目录中的 build-tools，结束后均已按要求清理。

| 检查 | 命令或方法 | 结果 |
| --- | --- | --- |
| 安装器与打包契约 | `python -B -m unittest tools.tests.test_check_installer tools.tests.test_check_chrome_package tools.tests.test_check_windows_installer tools.tests.test_check_linux_installer` | 32/32 通过 |
| Android Kotlin JVM 单测 | `gradlew.bat --init-script <孤立工具初始化脚本> :app:testDebugUnitTest --no-daemon --console=plain` | 174/174 通过，0 失败、0 跳过；4 个失败注入用例通过 |
| Flutter 自动填充定向测试 | `flutter test --no-pub test/autofill_pairing_test.dart test/autofill_picker_test.dart test/autofill_settings_test.dart test/wave_e1_access_autofill_test.dart test/wave_e1_autofill_picker_test.dart` | 83/83 通过 |
| Rust 自动填充流程 | `cargo test --config config/cargo-china.toml --locked --offline -p keeva_core system_autofill` | 3/3 通过 |
| Flutter 静态分析 | `flutter analyze --fatal-infos` | 无问题 |
| Rust 格式与 Clippy | `cargo fmt --all -- --check`；`cargo clippy --config config/cargo-china.toml --locked --offline -p keeva_core --all-targets -- -D warnings` | 通过，无警告 |
| 仓库静态检查 | `tools/check_arch.py`、`tools/check_ui.py`、`tools/gen_tokens.py --check`、`git diff --check` | 通过；UI 检查覆盖 142 个 Dart 文件，令牌文件最新 |
| Release APK 构建 | Flutter `3.52.0-0.2.pre`、Rust `1.92.0`、JDK 21、Gradle 9.5、Android SDK 36、Build Tools 36.0.0、NDK `28.2.13676358`，目标 `android-arm64` | 构建成功 |
| 长期密钥重签与签名契约 | build-tools 35 `apksigner sign` 写入 v2+v3 块，build-tools 36 `apksigner verify` 按 API 24–27 与 28–36 分段核验 | v2 与 v3 均通过；仅 1 个新证书签名者；旧临时证书 DER 不存在于最终 APK |
| APK 包信息与完整性 | `aapt2 dump badging`、Python `zipfile` 完整性测试 | 包名、版本、SDK、ABI、5 个原生库及修复文案符合预期 |
| 原生库对齐与入包 | `llvm-readelf -l`/ELF 程序头解析、`zipalign -c -P 16 -v 4` | 4 个 `LOAD` 段均为 `0x4000` 对齐；`libkeeva_facade.so` 已入包；16 KB ZIP 对齐通过 |

本轮未修改 Java 文件，Java 控制语句大括号门禁不适用；Kotlin 新逻辑使用完整块结构。

本次长期密钥重签只替换 APK 签名块，未改动已验证的源码、资源或原生库，因此沿用前述 Kotlin、Flutter、Rust 与 Release 构建证据，并重新执行安装器契约、仓库静态检查及完整的 APK 内容、签名和 16 KB 对齐核验。

## Android 产物与签名

| 项目 | 值 |
| --- | --- |
| APK 绝对路径 | `E:\Worktrees\keeva\_root\temp-worker-01a2-android\target\package\android\Keeva-1.2.1-custom.1-android-arm64.apk` |
| 大小 | `41922941` 字节 |
| SHA-256 | `1301061e879171ff98d65cf81cf624bf7cfdef440970d5519b8ecf6c091adf81` |
| 包名与版本 | `tech.taicheng.keeva`，自定义发布号 `1.2.1-custom.1`，`versionName=1.2.1`，`versionCode=5` |
| SDK 与 ABI | `compileSdk=36`、`targetSdk=35`、`minSdk=31`，仅 `arm64-v8a` |
| 原生库 | `libapp.so`、`libflutter.so`、`libimage_processing_util_jni.so`、`libkeeva_facade.so`、`libsurface_util_jni.so` |
| 修复入包证据 | `classes.dex` 存在通用失败文案 `Keeva 无法完成自动填充请求`，且 APK 仅含 `arm64-v8a` 原生库 |
| 签名方案 | APK Signature Scheme v2 与 v3 签名块均存在；API 24–27 以 v2 验证通过，API 28–36 以 v3 验证通过；无 v1/v3.1/v4；RSA 4096 |
| 长期自定义证书 | `CN=Keeva Custom Android Release, OU=Android Distribution, O=Keeva Custom, L=Local, ST=Local, C=CN` |
| 长期自定义证书 SHA-256 | `17:79:03:77:8A:77:7F:D8:69:31:02:F3:5E:85:4B:F3:49:E9:FA:1F:8D:0A:F9:7B:14:45:8B:21:F4:20:33:32` |
| 官方 `v1.1.0` 证书 SHA-256 | `05:EE:37:ED:4F:81:B0:A8:D3:DE:84:67:E9:A3:D7:7B:F0:11:8A:DC:15:B7:8A:80:E4:B5:82:53:2F:CD:01:41` |

签名升级必须注意以下限制：

- 本轮没有官方签名私钥，最终 APK 使用指定用户配置目录中的长期自定义 PKCS12 密钥重签；旧临时证书 `93:00:1A:AF:16:16:57:C3:FC:B9:51:86:27:41:7A:4E:47:22:63:18:FD:A7:73:19:38:0C:7B:F5:3A:4A:8F:A7` 及对应私钥不再属于最终交付，APK 中也已确认不存在旧证书 DER。
- 长期自定义证书与官方 `v1.1.0` 证书不同。Android 会拒绝把该 APK 覆盖安装到官方 Keeva 上；不能通过 `adb install -r`、系统安装器升级或保留官方应用数据。若要在测试设备上安装，必须先明确接受卸载官方版会造成应用数据清除，或等待官方签名版本。
- 后续所有自定义 Android 版本必须复用同一长期密钥并保留连续升级链；重新生成密钥会导致后续 APK 同样无法覆盖当前自定义安装。

## 长期签名密钥与保护

| 项目 | 值 |
| --- | --- |
| 签名目录 | `C:\Users\xiangqi\.config\keeva\android-signing` |
| 私钥库 | `keeva-custom-release.p12`，PKCS12，alias `keeva-custom-release`，RSA 4096，`SHA256withRSA`，有效期 36500 天至 2126-11-30 |
| 密码密文 | `store-password.dpapi`，随机高熵密码的 Windows DPAPI `CurrentUser` 密文；同一随机密码同时保护 PKCS12 存储与私钥，不保存明文 |
| 公开证书 | `keeva-custom-release.pem`，用于公开指纹核对与备份恢复校验 |
| ACL | 目录与三份文件均禁用继承，仅允许 `BIGELEPHANT-Y90\xiangqi`、`NT AUTHORITY\SYSTEM`、`BUILTIN\Administrators` 完全控制 |
| 仓库边界 | 密钥、DPAPI 密文与明文密码均不位于工作树或仓库，不写入日志、文档、测试或 Bot 记忆，也不得复制进提交产物 |

备份与迁移要求：

1. 至少备份 `keeva-custom-release.p12`、`store-password.dpapi` 与 `keeva-custom-release.pem` 三份完整文件，并对备份介质启用加密及同等最小权限；不要单独备份证书而遗漏私钥或密码密文。
2. DPAPI `CurrentUser` 密文只能在原 Windows 用户配置文件与同一 Windows 安全主体的上下文中解密；迁移到其他用户或其他机器时，密文通常不能直接解封。应在受控离线环境用原账户解密到内存，再为目标 `CurrentUser` 重新生成 DPAPI 密文，或改用受强恢复密钥保护的离线密码保险库。
3. 迁移或恢复后必须先用 `keytool` 核对 alias、`PrivateKeyEntry`、RSA 4096 与证书 SHA-256 未变化，再执行签名；任何指纹变化都意味着不能再覆盖已有自定义安装。
4. 恢复演练应在隔离 Windows 配置文件或独立机器上用备份副本完成，确认能够解密密码并加载私钥；不得在演练或排障输出中打印密码。
5. 不轮换、不删除长期密钥；只有在明确接受所有已有自定义安装无法升级时才可将新密钥视为另一个发布身份。

## 无需 adb 的现场诊断

1. 打开 Keeva，确认是否存在密码库：分别观察“未创建库”“已有库但未解锁”“已解锁但当前站点无匹配项”时 Chrome 的入口变化，并记录 Keeva 进程是否被系统杀掉。
2. 重新核对 Android 设置中的自动填充服务和 Chrome 的“使用其他自动填充服务”；在最近任务中彻底划掉 Chrome，再在系统应用信息中强制停止 Chrome 后重开。
3. 在 Keeva 中创建一个只用于测试的库和测试站点条目，或在 Keeva 内已解锁密码库；使用包含标准 `autocomplete=username` 与 `autocomplete=current-password` 字段的普通 HTML 登录测试页，避免使用真实账号页面，防止其他站点策略干扰。
4. 点击输入框后检查密码管理器键盘条、输入框下方建议和键盘工具栏；分别测试 Keeva 锁定时是否出现“解锁 Keeva”、解锁并有匹配项时是否出现候选条目、无匹配时是否只显示“打开 Keeva”或空白。
5. 若仍无入口，保存一张包含 Chrome 版本、系统自动填充服务、Chrome 第三方自动填充状态和当前页面输入框类型的截图；不要提供真实账号、密码或密码库文件。

若后续能取得 adb 且用户明确授权，可只采集非敏感元数据，并在复现后过滤日志：

```text
adb shell getprop ro.build.version.release
adb shell getprop ro.build.display.id
adb shell dumpsys package com.android.chrome | grep -E "versionName|versionCode"
adb shell dumpsys package tech.taicheng.keeva | grep -E "versionName|versionCode|signatures"
adb shell settings get secure autofill_service
adb shell dumpsys autofill
```

复现前执行 `adb logcat -c`，复现后仅按进程、标签和错误级别筛选，例如 `KeevaAutofillService`、`AutofillManager`、`AutofillService`、`FillCallback`、`FillResponse`、`RemoteViews`、`PendingIntent`、`com.android.chrome`、`AndroidRuntime`、`SecurityException`、`BadParcelableException`、`IllegalArgumentException`。日志可能间接包含站点地址或表单字段，分享前必须人工脱敏，不要导出完整 logcat、Keeva 数据目录或凭据。

## 官方同步与后续维护建议

1. 同步官方代码前先建立长期自定义分支，并把当前提交拆成清晰的 Android 修复提交；不要向 `upstream` 推送，也不要携带自定义发布号或临时签名材料进入上游。
2. 向上游提议时只保留 `KeevaAutofillService.kt` 的异常边界修复与 `SystemAutofillAdapterTest.kt` 的一次性失败注入测试。上游版本号和 `CHANGELOG` 由维护者按其发布节奏决定。
3. 同步更新时先合并或变基到上游最新 `main`，再按本文件“版本策略与映射”分配下一个 `custom.N`；冲突热点是 `KeevaAutofillService.kt`、`SystemAutofillAdapterTest.kt`、`app/pubspec.yaml` 和发布契约测试。
4. 只有在取得 Android 16、Chrome 159 或相近版本的真机日志并能复现异常后，才考虑调整 `autofill_service_config.xml` 的 `compatibility-package`、Manifest 权限或 Chrome 第三方自动填充协议适配；不要为解决单一现象盲目放宽兼容包上限。
5. 上游若接受修复，应把失败注入测试一起纳入 CI，并持续检查成功、取消、无结果、后台异常、主线程构建异常和主线程投递异常都只完成一次 `FillCallback`。
6. 发布自定义 APK 前核对长期证书 SHA-256 未变化，并同时记录 APK SHA-256、版本映射、签名方案和设备验证结果；后续版本继续复用同一长期密钥与备份。

## 仍需真机验证

本次代码与产物验证不能替代用户手机上的 Android 16 + Chrome 159 真机链路。仍需在测试设备安装这份长期签名 APK 后完成：

- [ ] 确认 APK 安装后系统自动填充仍选择 Keeva，Chrome 仍启用第三方自动填充。
- [ ] 在未创建库、库锁定、已解锁无匹配、已解锁有匹配四种状态下记录 Chrome 的实际入口与回调行为。
- [ ] 确认 Chrome 重开、Keeva 进程被回收后重新唤醒、站点域名匹配和表单字段识别均符合预期。
- [ ] 如有条件，采集脱敏 logcat，确认 `FillCallback` 在成功和异常路径都只完成一次，且没有内部堆栈或凭据输出。
- [ ] 记录真机结果后，再决定将修复推送到个人 fork、向上游提交 PR，或继续针对 OEM/Chrome 行为追加证据。
