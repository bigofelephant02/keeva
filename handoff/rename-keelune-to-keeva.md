# Keelune → Keeva 改名交接

## 1. 已定范围与迁移状态

- 产品展示名为 Keeva，不设中文副名。
- 全仓 Rust、FRB、Flutter、macOS、Android、Windows、Chrome 扩展、Noise v1 协议、KDBX 自定义字段键、vendor 补丁、`.agents/` 技能钩子、脚本与文档标识均已迁移至 `keeva` / `Keeva` / `KEEVA_*`，不保留旧名兼容层。
- 固定扩展 ID 保持 `ilbggiplepcnckedpafmnenhdgjobpab`（由 `manifest.json` 公钥派生的无品牌哈希）；Noise v1 域分隔符已切换为 `Keeva/Chrome/v1` 并用独立 `noiseprotocol==0.3.1` 重生成 KAT。
- 安装器方案仍待实现。H5 不证明安装、登记、配对或签名可用。
- 本交接不保证商标或域名可用性。

## 2. 已核实的旧名与目标

| 范围 | 旧标识 → 新标识 | 迁移后位置 |
| --- | --- | --- |
| Rust crates | `keelune_core` / `keelune_facade` / `keelune_platform` → `keeva_core` / `keeva_facade` / `keeva_platform` | [Cargo.toml](../Cargo.toml) |
| Rust 库 | `libkeelune_facade.a` / `libkeelune_facade.so` / `keelune_facade.dll` → 对应 `keeva_facade` 库 | [AppInfo.xcconfig](../app/macos/Runner/Configs/AppInfo.xcconfig)、[CMakeLists.txt](../app/windows/CMakeLists.txt)、[Makefile](../Makefile) |
| FRB | `rust_root: crates/keelune_facade`、loader stem `keelune_facade` → `keeva_facade` | [flutter_rust_bridge.yaml](../flutter_rust_bridge.yaml)、[frb_generated.dart](../app/lib/src/rust/frb_generated.dart) |
| Flutter 包与资源 | 包 `keelune`、导入 `package:keelune`、产品资源 Keelune → Keeva 对应命名 | [pubspec.yaml](../app/pubspec.yaml)、[main.dart](../app/lib/main.dart)、[Runner.rc](../app/windows/runner/Runner.rc) |
| 桌面产物 | `Keelune.exe` / `Keelune.app` / `Keelune.pkg` → `Keeva.exe` / `Keeva.app` / `Keeva.pkg` | [Runner.rc](../app/windows/runner/Runner.rc)、[chrome_host.py](../tools/macos/chrome_host.py)、[package.py](../tools/macos/package.py) |
| 本机助手 | `KeeluneNativeMessagingHost[.exe]` → `KeevaNativeMessagingHost[.exe]` | [chrome_host.py](../tools/macos/chrome_host.py)、[local_ipc_transport.cpp](../app/windows/runner/local_ipc_transport.cpp) |
| 环境变量 | `KEELUNE_*` → `KEEVA_*`，含构建、签名与测试配置 | [Makefile](../Makefile)、[sync_signing.py](../tools/macos/sync_signing.py)、[CMakeLists.txt](../app/windows/tests/CMakeLists.txt) |
| Bundle / 主机 ID | `tech.taicheng.keelune` → `tech.taicheng.keeva` | [AppInfo.xcconfig](../app/macos/Runner/Configs/AppInfo.xcconfig)、[protocol_constants.rs](../crates/keeva_core/src/autofill/protocol_constants.rs) |
| macOS 派生 ID | `tech.taicheng.keelune.bridge` / `.installer` / `.ipc` → 对应 `tech.taicheng.keeva` 前缀 | [LocalIPCTransport.swift](../app/macos/Shared/LocalIPCTransport.swift)、[package.py](../tools/macos/package.py) |
| Android 实际 ID | namespace、applicationId、Kotlin 包 `tech.taicheng.keelune` → `tech.taicheng.keeva` | [build.gradle.kts](../app/android/app/build.gradle.kts)、[SystemAutofillNative.kt](../app/android/app/src/main/kotlin/tech/taicheng/keeva/SystemAutofillNative.kt) |
| Android 实际库 / JNI | `LIBRARY_NAME=keelune_facade` → `keeva_facade`；`Java_tech_taicheng_keelune_*` → `Java_tech_taicheng_keeva_*` | [SystemAutofillNative.kt](../app/android/app/src/main/kotlin/tech/taicheng/keeva/SystemAutofillNative.kt)、[android_autofill_jni.rs](../crates/keeva_facade/src/android_autofill_jni.rs)、[android_tls.rs](../crates/keeva_facade/src/android_tls.rs) |
| 数据目录 | `Keelune` → `Keeva`，包括 LocalAppData 与信封目录 | [file_store.cpp](../app/windows/runner/file_store.cpp)、[secure_store.cpp](../app/windows/runner/secure_store.cpp) |
| IPC / 通道 | `Keelune.` 管道、`keelune/platform[/events]` → Keeva 对应名称 | [local_ipc_transport.cpp](../app/windows/runner/local_ipc_transport.cpp)、[platform_channel.cpp](../app/windows/runner/platform_channel.cpp) |
| Noise v1 / KDBX 键 | `Keelune/Chrome/v1` → `Keeva/Chrome/v1`；`Keeplune.Type` / `Keeplune.Icon` → `Keeva.Type` / `Keeva.Icon` | [channel.rs](../crates/keeva_core/src/autofill/channel.rs)、[template.rs](../crates/keeva_core/src/template.rs)、[view.rs](../crates/keeva_core/src/view.rs) |
| vendor / 技能钩子 | `README.keeplune.md` / `keeplune.patch` → `README.keeva.md` / `keeva.patch`；`.agents/skills/keelune-mode/` → `.agents/skills/keeva-mode/` | [README.keeva.md](../vendor/keepass/README.keeva.md)、[hooks.json](../.agents/hooks.json) |
| URI / Dropbox | `keelune://`、`keelune://auth/dropbox` → `keeva://`、`keeva://auth/dropbox` | [auth.rs](../crates/keeva_core/src/remote/dropbox/auth.rs)、[build.gradle.kts](../app/android/app/build.gradle.kts)、[web_auth.cpp](../app/windows/runner/web_auth.cpp) |

## 3. 执行顺序

1. 迁移 Rust crates、依赖与库名。更新 FRB 配置，重新生成绑定。
2. 迁移 Flutter 包、导入、通道与展示资源。同步设计令牌产物。
3. 迁移 macOS Xcode 产品、Bundle、助手、IPC、PKG 与卸载登记。
4. 迁移 Android Gradle ID、Kotlin 目录、Manifest、JNI 符号与资源。
5. 迁移 Windows 产物、DLL、命名空间、IPC、助手与安装器登记。
6. 同批迁移 Chrome、文档、工具、测试和固定路径引用。

每批先核对调用方，再运行对应门禁。不靠只替换展示文案完成迁移。

## 4. 迁移注意项

- 外部 Dropbox 控制台同步登记 `keeva://auth/dropbox`。
- 同步本机环境变量与签名配置。不得提交秘密或读取真实密码库。
- 迁移 Bundle / Android ID 会影响签名、授权与应用身份，须独立验收。
- 先决定旧合成数据重建还是迁移。Windows 信封 KEK 密钥名已迁移为 `Keeva.EnvelopeKek.v1`。
- 涉及真实旧数据兼容或覆盖写入时，先获用户授权并补恢复验证。
- 固定扩展 ID 为 `ilbggiplepcnckedpafmnenhdgjobpab`，当前不更换。
- 若更换扩展 ID，同步清单来源、配对身份与发布配置，重新配对并验收。
- 登记不依赖 Chrome 或扩展已安装；登记不是安装扩展或完成配对。
- 清理旧登记须核对归属。不得删除其他安装或用户的数据与登记。

## 5. 验收与交付

| 检查 | 必须验证 |
| --- | --- |
| 生成 | `make frb`、`make tokens` 后生成产物同步，无手改绑定。 |
| 基础门禁 | `make check`、`make test`，覆盖包名、架构与调用链。 |
| 专项测试 | `make test-swift`、`make test-android`、`make test-extension`。 |
| 原生构建 | `make build-macos-release`、`make test-package-macos`、`make build-android-release`；验证新产物名与 ID。 |
| Windows 构建 | x64 / arm64 分别编 Facade DLL 与 `fenv exec flutter build windows --release`；核对助手、安装路径及包内架构。 |
| Windows 原生测试 | 对 [tests](../app/windows/tests/CMakeLists.txt) 执行 CMake configure/build；运行 `ctest --test-dir <build-dir> -C Release --output-on-failure`。 |
| 旧名残留 | 检索 `Keelune`、`keelune`、`KEELUNE`；核对路径、登记、生成产物和脚本。交接中的旧名需单列。 |
| 人工验收 | 双范围安装、升级、卸载、旧登记归属、新协议冷启动与重复回调、真实 Chrome 配对。只用合成库。 |

记录实际退出码与未覆盖项。门禁不能代替真机、签名与系统服务验收，边界见[测试规则](../docs/testing.md)。本轮已在 macOS 完成 `make frb`、`make tokens`、`make check`、`make test`、`make test-swift`、`make test-extension` 与 `make build-macos`；Android、Windows 构建与真机/签名人工验收待对应环境执行。
