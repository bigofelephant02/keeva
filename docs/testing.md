# 测试规则

## 1. 目的

测试只回答两个问题：
1. **用户数据会不会出事**：KDBX 读写无损保真、保存不损坏源文件、lock/shutdown 后在途结果被可靠撤销。
2. **第一原则有没有被破坏**：换 UI 不用重写业务，加平台不用复制流程（见 [架构边界](architecture.md)）。

不能回答上述任一问题（或不属于第 5 节令牌防分叉静态检查）的测试，不写。

## 2. 允许的测试类型

| 类型 | 位置 | 验证内容 | 运行入口 |
| --- | --- | --- | --- |
| Rust 单测与假平台流程测试 | `crates/**` 内 `#[cfg(test)]` 与 `tests/` | 业务规则、KDBX 编解码保真、效果状态机、epoch/generation 撤销、仅靠 32 项原子能力跑通完整业务流程 | `make test-rust` / `make test` |
| KeePassXC 互操作验收 | `tests/interop/` 独立 Rust 工作区 | KeePassXC CLI 和 Keeva Core 在临时目录读写合成库，核对字段和附件字节 | `make test-interop` |
| 平台合约测试 | `crates/keeva_platform/tests/contract.rs` 及各端原生测试 | 四端能力名称与禁用词双向核对；单项原子能力的输入、回执与错误分类映射 | `make test-rust`、`make test-swift`、`make test-android` |
| Dart / Flutter 单测与交互测试 | `app/test/`（`test` 与 `testWidgets`，注入 `RustLib.initMock`） | 宿主转发、回执映射、给定 Rust 投影下的可用操作与意图提交、焦点/忙碌/草稿及相对布局不溢出（不写死易变文案或像素值） | `make test-desktop` / `make test` |
| Swift 原生单测 | `app/macos/` `PlatformContracts` scheme（无窗口宿主） | macOS 正式文件与登录钥匙串适配器的错误映射、句柄归还与临时文件身份 | `make test-swift` |
| Kotlin JVM 单测 | `app/android/app/src/test/` | Android 原生适配器的回执编解码、SAF 边界、安全存储与系统自动填充请求转换 | `make test-android` |
| Chrome 扩展单测与互操作测试 | `extensions/chrome/test/*.test.mjs` 与 `extensions/chrome/test/interop` | WASM 构建、Node.js 字段选择/配对/加密协议，以及独立 Rust 清单与客户端核心的互操作 | `make test-extension` |
| 无窗口评审截图 | `app/test_shots/`（不纳入 `make test`） | 渲染各页面浅色/深色/高对比 PNG 到 `target/shots`，供人工对照 [统一 H5](../design/keeva-review.html) 评审（不做像素断言，PNG 不入库） | `make shots` |
| 真实窗口与人工验收 | `app/integration_test/` 及交付说明 | macOS Runner 真实窗口调用链、原生文件面板、Touch ID/生物识别、真机自动填充与独立 KDBX 客户端互操作 | `make test-ui` 及人工验收 |

**禁止**：一次性验证探针脚本（`verify_*`）；只断言固定文案或像素坐标的脆弱 UI 测试；为测试给产品加开关、ABI 或 feature；读取真实密码库或真实凭据；用模拟鼠键识图（computer use）替代 `integration_test`；用 `#[ignore]`、`.skip`、`@Ignore` 等跳过失效测试。

## 3. 准入条件与先写测试

新增测试须同时满足：明确指出防范第 1 节哪类风险；属于第 2 节允许类型；只用合成数据库、合成凭据与测试 fixture 内的低成本 KDF；归入第 4 节固定 Makefile 目标或人工验收项；失败信息能直接定位被破坏的契约。

- **TDD 与回归**：Rust 业务、平台原子能力与 Flutter 交互改动先写失败测试，确认因预期原因失败后再写实现；修 Bug 先写复现根因的回归测试（见 [AGENTS.md](../AGENTS.md#bug)）。仅给既有行为补测试时在提交说明注明「补测试，未先失败」。
- **视觉改动**：新界面先在 [统一 H5](../design/keeva-review.html) 评审，已有页面运行 `make shots` 对照设计稿；`make test-ui` 会弹窗抢焦点，仅在用户要求验收时最后执行。

## 4. 门禁

在 `app/` 运行 `fenv exec flutter run` 或 `fenv exec flutter build` 时，Xcode、Gradle 和 Windows CMake 会在 Flutter 编译前调用 Cargo。各模式均使用 Release Rust 库。Cargo 按需重编，失败时终止构建。修改 Rust 后请重新运行应用。Dart 热重载和热重启不会更新原生库。Windows 显式指定 `KEEVA_FACADE_DLL` 时使用该预编译库。

仓库全部 33 个 Makefile `.PHONY` 目标按用途登记如下，不另起需单独记忆的散落脚本：

| 类别 | Makefile 目标 | 作用与触发时机 |
| --- | --- | --- |
| 综合静态门禁 | `make quick` | 等同 `make check`，每次迭代与提交前必跑。 |
| 综合静态门禁 | `make check` | 依次运行 `check-tokens`、`check-ui`、`check-arch`、`check-rust`、`check-desktop`。 |
| 细分静态门禁 | `make check-tokens` | 运行 `gen_tokens.py --check`，校验 Flutter 与 H5 令牌生成产物未过期。 |
| 细分静态门禁 | `make check-ui` | 运行 [check_ui.py](../tools/check_ui.py)，检查页面/组件/主题零手写尺寸、零固定字重、零直接 Material 控件与共享入口约束。 |
| 细分静态门禁 | `make check-arch` | 运行 [check_arch.py](../tools/check_arch.py) 与 Hook 自测，检查通道边界、依赖方向、禁私接 HTTP、五端禁跳测、能力登记与文档断链。 |
| 细分静态门禁 | `make check-rust` | 在根工作区与 `tests/interop/` 运行 `cargo fmt --check` 与 `cargo clippy --all-targets --locked -- -D warnings`。 |
| 细分静态门禁 | `make check-desktop` | 对 `lib`、`test`、`test_shots`、`integration_test` 运行 `dart format` 检查与 `flutter analyze --fatal-infos`。 |
| 综合与细分单测 | `make test` | 依次运行 `test-rust` 与 `test-desktop`，功能完成必跑。 |
| 综合与细分单测 | `make test-rust` | 运行 `cargo test --workspace --locked`（并行执行，确需互斥的用例在测试内加锁）。 |
| 独立互操作验收 | `make test-interop` | KDBX 读写改动时单独运行。仅输出 CLI 版本、测试名、统计与脱敏错误。 |
| 综合与细分单测 | `make test-desktop` | 运行 `flutter test`（覆盖 `app/test/` 下的 Dart 单测与 Widget 交互测试）。 |
| 原生与扩展测试 | `make test-swift` | 先同步签名配置，再运行 Xcode `PlatformContracts` 原生无窗口单测并输出 `.xcresult`（零用例判失败）。 |
| 原生与扩展测试 | `make test-android` | 运行 `./gradlew :app:testDebugUnitTest` Kotlin JVM 合约单测并统计结果（零用例判失败）。 |
| 原生与扩展测试 | `make build-extension` | 以 `wasm32-unknown-unknown` 编译 Chrome 扩展加密模块并生成扩展产物。 |
| 原生与扩展测试 | `make test-extension` | 先执行 `build-extension`，再跑 Node.js 扩展单测与 `extensions/chrome/test/interop` 独立 Rust 互操作测试。 |
| 代码生成 | `make tokens` | 从 `design/tokens.json` 重新生成 Flutter `tokens.g.dart`、图标与 H5 CSS 变量。 |
| 代码生成 | `make frb` | 重新生成 `flutter_rust_bridge` Rust/Dart 绑定并执行 `cargo fmt` 与 `dart format`。 |
| macOS 构建与打包 | `make sync-macos-signing` | 从 `.signing.env` 同步生成 git 忽略的 `LocalSigning.xcconfig`（未配置时回退 `-` ad-hoc 签名）。 |
| macOS 构建与打包 | `make build-rust` | 编译 macOS 链接的 `target/release/libkeeva_facade.a`（关闭 strip 规避 `rust-lang/rust#157750`）。 |
| macOS 构建与打包 | `make build-macos` | 同步签名并构建 macOS Debug `Keeva.app`，由 Xcode 调用 `build-rust`。 |
| macOS 构建与打包 | `make build-macos-release` | 同步签名并构建 macOS Release `Keeva.app`，由 Xcode 调用 `build-rust`。 |
| macOS 构建与打包 | `make package-macos` | 将现有 Release `Keeva.app` 与系统级 Chrome Native Messaging 主机清单封装为品牌 Distribution `Keeva.pkg` 并生成 `SHA256SUMS.txt`。 |
| macOS 构建与打包 | `make test-package-macos` | 先执行 `package-macos`，再解包校验 Distribution XML、浅/深色资源、应用签名（要求实名叶证书）、脚本、清单与 `SHA256SUMS.txt`。 |
| Windows 打包 | `make package-windows` | 基于 `installer/spec.json` 渲染 Inno Setup 6.6+ 脚本与位图（传入 `WINDOWS_PACKAGE_ARGS=--render-only` 可在非 Windows 仅渲染校验），在 Windows 上调用 `ISCC.exe` 编包并输出 `SHA256SUMS.txt`。 |
| Windows 打包 | `make test-package-windows` | 校验 `WINDOWS_PACKAGE_DIR` 内渲染后的 `keeva.iss`、24 位 RGB 位图、合成清单预览及产物 `SHA256SUMS.txt`。 |
| Android 构建 | `make build-rust-android` | 交叉编译 `aarch64-linux-android` 的 `libkeeva_facade.so`，写入 `app/build/app/generated/keeva/jniLibs/arm64-v8a` 并用 `llvm-readelf` 校验 16 KB 页对齐。 |
| Android 构建 | `make build-android` | 先执行 `build-rust-android`，再构建仅含 `arm64-v8a` ABI 的 Android Debug APK。 |
| Android 构建 | `make build-android-release` | 先执行 `build-rust-android`，再使用外部正式签名配置构建 `arm64-v8a` Release APK（未配正式签名时明确拒绝回退 debug 签名）。 |
| 评审与本机运维 | `make shots` | 在 macOS 加载系统 SF / 苹方字体，无窗口渲染 UI 评审截图到 `target/shots`。 |
| 评审与本机运维 | `make test-ui` | 生成合成密码库并在 macOS Runner 真实窗口运行 `integration_test`（会抢焦点，仅按需执行）。 |
| 评审与本机运维 | `make register-chrome-dev` | 将开发版 `Keeva.app` 写入当前用户的 Chrome Native Messaging 主机清单。 |
| 评审与本机运维 | `make unregister-chrome-dev` | 移除开发用用户级 Chrome 主机清单（验收系统级 PKG 清单前须先注销）。 |
| 评审与本机运维 | `make uninstall-macos` | 移除已安装的 `/Applications/Keeva.app` 与系统级 Chrome 主机清单（须先获用户授权）。 |

`make test-interop` 使用 `KEEVA_KEEPASSXC_CLI` 指定的可执行文件。显式配置为空、路径无效或不可执行时立即失败。仅在未设置时依次查找 `PATH` 中的 `keepassxc-cli`、`/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli` 和 `~/.cache/keeva/tools/keepassxc/KeePassXC.app/Contents/MacOS/keepassxc-cli`。缺少依赖、`--version` 失败或测试进程失败时，门禁失败。缺少测试汇总、通过总数为零、存在失败或忽略用例时，门禁也失败。`make test` 和 `make test-rust` 可独立离线运行。

## 5. Hook、UI 静态门禁与维护

- **Agent Hook（4 类事件）**：[.agents/hooks.json](../.agents/hooks.json) 覆盖 `SessionStart`（复杂任务工作流路由）、`PreToolUse`（拦截真库/秘密访问与提交，对高风险命令触发 `force_ask`）、`PostToolUse`（编辑后按路径即时运行静态检查）与 `Stop`（正常结束时单次收尾复核，防死循环）。Hook 不跑全量编译测试，也不替代第一原则人工代码审查。
- **UI 令牌防分叉检查**：`make check-ui` 默认检查 `app/lib/main.dart` 及 `app/lib/pages/`、`app/lib/ui/`、`app/lib/theme/` 全部手写 Dart 文件。布局尺寸只允许字面量 `0`、`1`、`2`（画布绘图坐标除外）；字重、颜色透明度、渐变与时长一律引用令牌；`pages/` 只允许通过 `app/lib/ui/ui.dart` 使用共享组件。
- **失效清理**：测试与现行契约脱节或功能退役时直接重写或同批删除，绝不保留僵尸测试。本机暂不启用 GitHub Actions，所有门禁在本地提交前手动跑通。

## 6. 本地 Release、签名与边界

- **本地签名配置**：macOS 与 Android 签名变量统一存放在仓库根目录 `.signing.env`（模板 `.signing.env.example`，git 忽略，建议权限 `0600`），私钥与证书放在仓库外 `~/.signing/`。首次配置可分别运行 `tools/macos/setup_signing.sh`（填写 `KEEVA_MACOS_SIGN_IDENTITY`）与 `tools/android/setup_signing.sh`（填写 `KEEVA_ANDROID_*`）。
- **交付纪律**：不自动覆盖正式应用，默认不启动应用抢焦点；编译、FRB 生成与打包串行执行避免争锁；保留的构建与运行日志不入库且严禁含密码、字段、投影、路径书签或令牌。
- **检查通过不代表什么**：自动化门禁的能力边界以 [AGENTS.md「检查通过不代表什么」](../AGENTS.md#检查通过不代表什么) 为准；声称真机、签名、系统服务或互操作成立必须附上实际执行的本地 Release 或人工验收记录。
