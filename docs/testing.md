# 测试规则

> 状态：2026-11-25 用户确认。2026-11-25 用户删除了以往全部自定义门禁、verify 脚本、脚本自测和 Dart 测试。之后新增的任何检查都必须先符合本文件。

## 1. 目的

测试只回答两个问题：

1. **用户数据会不会出事**：KDBX 读写不丢内容、保存不损坏源文件、锁定后在途结果被撤销。
2. **第一原则有没有被破坏**：换 UI 不用重写业务，加平台不用复制流程（见 [架构原则](architecture.md)）。

不能回答这两个问题之一的测试，不写。

## 2. 允许的测试类型

允许下表列出的测试和验收方式。新增类型先说明它验证的风险。

| 类型 | 放在哪 | 测什么 | 怎么跑 |
| --- | --- | --- | --- |
| Rust 单测 | 各 crate 内 `#[cfg(test)]` | 业务规则、效果状态机、epoch/generation 撤销、KDBX 编解码保真 | `make test` |
| Dart / Flutter 单测 | `app/test/` 中的 `test(...)` | 宿主转发、回执映射、展示数据和主题。直接调用正式代码，不构造页面 | `make test-desktop` |
| Swift 单测 | macOS 原生测试 target | 正式适配器的系统错误映射、句柄归还及临时文件身份；纯逻辑无需应用窗口 | `make test-swift` |
| 原子能力合约测试 | 与平台无关的一份合约，各平台实现共用 | 单项原子能力的输入、输出和失败行为 | Rust 假平台走 `make test-rust`，原生适配器走对应平台测试入口 |
| 假平台流程测试 | 只实现能力清单的假平台 | 每条产品流程从意图到完成/失败收尾走通 | `make test` |
| Flutter 交互测试 | `app/test/`，用 `RustLib.initMock` 注入假 `RustLibApi` | Flutter 自己负责的部分：收到某个 Rust 状态后给出哪些可用操作；用户操作后提交哪个意图；焦点、导航、忙碌状态、未提交输入。不写死易变的文案字句，不断言像素或控件树结构。可通过展示层映射函数或语义标识验证错误分类与提示一致 | `make test` |
| 评审截图 | `app/test_shots/`（不在 `app/test/` 下，`make test` 不会运行），无窗口渲染 PNG | 生成各页面、各状态、浅色/深色/高对比的截图，供对照 H5 人工评审。不做像素断言，不作为基准，PNG 不提交 | `make shots`（仅 macOS，加载系统字体） |
| 人工验收项 | 交付说明中列出 | 真实窗口、系统对话框、沙箱授权、独立 KDBX 客户端互操作 | 用户要求时执行，结果写进交付说明 |

不允许：

- 一次性探针或固定证据脚本（`verify_*_gui`、按 `phase` 分步的 harness 等）。
- 只断言某个控件存在、某段文案、某个像素布局的 UI 测试。错误分类映射测试不在此列，须调用正式展示映射并验证对应反馈，不能只核对中文常量。布局关系测试见第 6 节。
- 为了让测试能跑而进入产品的开关、ABI 或 feature。
- 读取真实密码库或真实凭据的测试。
- 用 computer use（模拟鼠标键盘、识别屏幕截图）驱动的测试。真实窗口验收由 `integration_test` 在代码里驱动。

## 3. 新增一项测试或检查的准入条件

全部满足才加：

1. 说得出它防的是第 1 节哪个问题，以及具体哪种失败。
2. 属于第 2 节列出的一类。
3. 只用合成数据库和合成凭据；低成本 KDF 只出现在测试 fixture 里。
4. 能放进第 4 节的某个 Makefile target 稳定运行，或明确登记为人工验收项。
5. 失败时能看出是哪条规则坏了，而不是只报“结果不一致”。

## 3.1 先写测试（2026-11-26 用户确认）

- Rust 业务、平台原子能力、Flutter 交互的改动都先写测试：先写一个失败的测试，确认它因为预期的原因失败，再写代码让它通过。
- 修 Bug 先写复现根因的回归测试（见 [Bug 修复约定](../AGENTS.md#bug)）。
- 提交说明写明测试先失败过；只给已有行为补测试时，写明「补测试，未先失败」。
- 视觉改动不用先写测试：先在[统一 H5](../design/keelune-review.html) 评审新界面。已有页面用 `make shots` 生成 Flutter 截图，再对照设计稿评审。
- 真实窗口验收（`make test-ui`）是最后一步，不作为 TDD 的测试。

## 4. 门禁

| 时机 | 入口 | 内容 |
| --- | --- | --- |
| 迭代、提交前（AI 每次改完） | `make quick` | 同 `make check` |
| 功能完成 | `make check`、`make test` | 架构机械门禁及 Hook 自测通过；token 未过期；页面无尺寸数字（[UI 标准](ui.md)「页面不写尺寸数字」）；Rust fmt + clippy `-D warnings`；dart format、`flutter analyze --fatal-infos`；`cargo test --workspace` 与 `flutter test` |
| 改了 Swift/Xcode 工程或要交付构建 | `make build-macos` / `make build-macos-release` | 先重编 `libkeelune_facade.a` 再执行 macOS Debug 或 Release 构建 |
| 解锁改版的 macOS 验收 | `make test-swift`，交付原生测试结果 | 运行实际 Swift 用例，记录发现、通过、失败和跳过数以及 `.xcresult`；零用例标为缺项 |
| 改了 Android/Gradle 工程或交付 APK | `make build-android`、`make build-android-release` | 先交叉编译仅 `arm64-v8a` 的 `libkeelune_facade.so`（校验 16 KB 页对齐），再构建 Android Debug 或正式签名 Release APK |
| 改了 Android Kotlin 原生适配器 | `make test-android` | 运行 Kotlin JVM 合约单测并统计通过、失败、跳过数；零用例失败 |
| 改了 Chrome 扩展或通信协议 | `make test-extension` | 用 Rust 的 `wasm32-unknown-unknown` 目标构建扩展。Node.js 验证字段选择、配对和加密通信。Rust `extensions/chrome/test/interop` 验证客户端互操作。仅构建时运行 `make build-extension`。 |
| 改了 macOS 安装包或 Chrome 主机登记 | `make test-package-macos` | 解包核对应用、主机清单和路径。实机验收另查签名、公证、安装、升级、卸载及 Chrome 首次连接。 |
| 改了页面或 H5 评审时 | `make shots` | 无窗口渲染评审截图，输出到 git 忽略的目录 |
| 用户要求时 | `make test-ui`、交付说明 | 真实窗口验收、Release 构建、KDBX 互操作、专项审计 |
| 改了设计令牌 | `make tokens` | 从唯一令牌源重生成 Flutter 与 H5 数值，再运行 `make check-tokens` |
| 改了架构机械规则或 Agent Hook | `make check-arch` | 检查当前仓库；用合成输入核对安全决策、编辑后检查和 Stop 防循环；不代替宿主真实加载验收 |
| 改了桥接接口 | `make frb` | 重生成 Rust 与 Dart 绑定，再运行对应编译和测试门禁 |
| 生成 macOS 安装包 | `make package-macos` | 只打包现有签名应用；另运行 `make test-package-macos` 验包 |
| 用户要求登记或移除开发主机 | `make register-chrome-dev`、`make unregister-chrome-dev` | 更新 Chrome 开发主机登记；不代替真实连接验收 |
| 用户要求卸载应用 | `make uninstall-macos` | 仅在用户授权后卸载；不作为自动化门禁 |

- `extensions/chrome/test/interop` 是独立 Rust 清单。
- 根 workspace 检查不代替扩展互操作检查。

- clippy 以 `-D warnings` 拦截，新增警告必须当场修掉或带理由局部放行。
- 新入口只能是 Makefile target，并登记在本节；不另起需要单独记住的脚本。

## 5. 维护

- [.agents/hooks.json](../.agents/hooks.json) 在工具执行前检查明确的风险命令，编辑后按路径运行静态检查。Stop 只对正常结束执行一次收尾检查；取消、错误和已续执行的轮次不重复触发。
- Hook 不编译、不跑全量测试、不改写命令或本机配置。仓库 Hook 按宿主文档出错时放行；不能当作完整访问控制。安全规则仍由 Agent 和宿主权限共同遵守。
- 静态架构检查不复制 Swift/Kotlin 解析器，也不以文件同时修改证明“先登记后实现”。新增平台能力仍先更新清单，再改代码并运行平台合约。

- 测试与代码脱节时直接删除或重写，不保留失效测试，不用 `#[ignore]` 长期挂起。
- 退役功能连同其测试一起删除。

## 6. 已定事项

- Android 已接入，第一原则机械检查通过 `make check-arch` 纳入 `make check`。只检查明确的依赖和名称规则，不判断业务归属。Hook 自测防止误放行、误拦截和 Stop 循环；现有平台合约测试仍负责四端名称核对。
- `keelune_platform` 定义底层契约：能力清单、`Platform` trait 及统一 `Effect` / `Outcome`。假平台与合约验证只用于测试。目标检查双向核对 Swift、Dart 和能力清单。
- Rust 假平台验证完整业务流程。Dart 单测验证自身转发和展示逻辑；Widget 测试验证页面交互。报告分别统计 `test` 与 `testWidgets`。截图通过 `make shots` 单独运行。`make test-ui` 在 macOS Runner 内从正式 Flutter 界面调用 Rust。用例覆盖打开与解锁、最近记录、重新授权、复合凭据和锁定撤销。报告标明注入的文件选取或系统能力。原生文件面板和 Touch ID 单独在隔离 Release 验收。
- Swift 的 `PlatformContracts` scheme 使用独立无窗口测试宿主，编译与正式应用相同的文件和安全存储适配器。宿主使用本地手动签名、按 `service` 隔离的登录钥匙串和临时合成文件。默认结果写入 `target/native-tests/`；交付时用 `make test-swift SWIFT_TEST_RESULT=<尚不存在的绝对路径>.xcresult` 指定报告目录。构建成功但未发现用例时门禁失败。
- 提交说明：不强制“Rust 决定点 / 失败场景”格式，写清行为变化和实际跑过的检查即可。
- CI（2026-11-26）：暂不使用 GitHub Actions，门禁只在本机跑（`make quick`、`make check`、`make test`，提交前手动运行）。需要时再恢复。
- 测试并行（2026-11-26）：去掉 `RUST_TEST_THREADS=1`。并行全量连续两次 794/794 通过，耗时 79s→41s；确需串行的测试在测试内部加锁，不再全局串行。

- 设计规范检查（2026-11-27 用户确认）：防的是「同一个尺寸在页面里另写一份，与 token 来源分叉」，属于第 1 节之外、经用户确认的例外。两项内容：
  - `make check-ui` 检查布局尺寸的字面量、表达式和局部别名。尺寸只允许直接使用 0、1、2。字重、介于 0 和 1 之间的颜色透明度、混色比例、渐变角度和启动动效时长使用设计令牌。图标路径和画布坐标按绘图数据处理。
  - 静态检查：`app/lib/pages/` 不直接使用 Material 交互组件（按钮、输入、菜单、下拉、列表行、对话框等），只用 `app/lib/ui/` 的共享组件，放进 `make check`。
  - `tools/check_ui.py` 默认检查 `app/lib/main.dart`，并递归检查 `app/lib/pages/`、`app/lib/theme/` 和 `app/lib/ui/` 的手写 Dart 文件。生成文件由 `make check-tokens` 检查。
  - 布局关系测试：放在 Flutter 交互测试中，只断言控件之间的关系，例如等宽、对齐、居中，以及最小窗口和 1.3 倍字号下不裁切、不溢出。不断言具体数值，调整 token 不需要改测试。

## 7. 本地 Release 与用户测试

- 改动需要用户验证时，先编译对应平台的项目本地 Release，构建成功后再交付；分别保留构建、stdout、stderr 日志，日志不提交，也不记录密码、字段值、解密模型、完整投影、书签原文或访问令牌。
- 不自动安装或覆盖正式应用，只在用户要求时更新。默认不启动应用、不抢焦点；需要替换正在运行的应用时先正常退出并保护未保存内容，不强退。用户测试期间保留本地构建，测试结束后再退出、注销和清理。
- 构建目录按固定用途复用，不保留每次修复的构建副本；验证结束清理旧隔离工作区的 `build`、`.dart_tool`、`ephemeral` 和废弃二进制。普通迭代保留增量缓存，不全量 `cargo clean`。Cargo、FRB 生成与 Release 构建串行执行，避免争锁。
- 真实扩展、真机运行、独立 KDBX 客户端互操作、性能与安全审计分别记录，不由构建或单元测试代替。
- macOS 应用链接 `target/release/libkeelune_facade.a`（见 `app/macos/Runner/Configs/AppInfo.xcconfig`），`fenv exec flutter build macos` 不会重建它。Release profile 关闭 strip（rust-lang/rust#157750）。改了 Rust 后用 `make build-macos` 或 `make build-macos-release`（先重编该库再构建），否则链接的是旧库。
- Android 与 macOS 的本地签名变量统一存放在仓库根目录的 `.signing.env`（模板见 `.signing.env.example`，已被 `.gitignore` 忽略，建议权限 `0600`）：
  - **macOS**：分发使用登录钥匙串中的本地自签名代码签名证书（`.p12` 备份放在 `~/.signing/macos/backups/`，仓库外），在 `.signing.env` 填写 `KEELUNE_MACOS_SIGN_IDENTITY`（或运行 `tools/macos/setup_signing.sh`）。macOS 构建前由 `make sync-macos-signing` 自动同步生成 `app/macos/Runner/Configs/LocalSigning.xcconfig`（git 忽略；未配置时默认 ad-hoc `-` 签名，可用于 Debug 验证，但 `make test-package-macos` 要求实名叶证书）。
  - **Android**：正式签名证书和私钥保存在仓库外（见 `.gitignore`）。首次打 Release 包前运行 `tools/android/setup_signing.sh` 生成 `.jks` 签名库（默认 `~/.signing/android/keelune/keelune-release.jks`）并在 `.signing.env` 配置 `KEELUNE_ANDROID_*`（仍兼容本机 `app/android/key.properties`），然后运行 `make build-android-release`；未配置签名时 Debug 构建（`make build-android`）与 Kotlin 单测（`make test-android`）仍可运行，Release 构建会明确拒绝回退 debug 签名。

## 8. 这些检查通过不代表什么

见 [AGENTS.md「检查通过不代表什么」](../AGENTS.md#检查通过不代表什么)。要声称其右列成立，走第 2 节“人工验收项”或第 7 节本地 Release，并把实际执行写进交付说明。
