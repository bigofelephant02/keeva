# 测试规则

## 1. 目的与禁令

测试只回答两个问题：
1. **用户数据会不会出事**：KDBX 读写无损保真、保存不损坏源文件、lock/shutdown 后在途结果被可靠撤销。
2. **第一原则有没有被破坏**：换 UI 不用重写业务，加平台不用复制流程（见 [架构边界](architecture.md)）。

不能回答上述任一问题（或不属于令牌防分叉静态检查）的测试不写。

**禁止**：一次性验证探针脚本（`verify_*`）；只断言固定文案或像素坐标的脆弱 UI 测试；为测试给产品加开关、ABI 或 feature；读取真实密码库或真实凭据；用模拟鼠键识图替代 `integration_test`；使用 `#[ignore]`、`.skip`、`@Ignore`、`XCTSkip`、`GTEST_SKIP` 等跳过失效测试。

## 2. 准入条件与先写测试

新增测试须同时满足：明确防范第 1 节风险；只用合成数据库、合成凭据与测试 fixture 内低成本 KDF；归入第 4 节固定门禁目标或人工验收项；失败信息直接定位被破坏的契约。

- **TDD 与回归**：Rust 业务、平台原子能力与 Flutter 交互改动先写失败测试，确认因预期原因失败后再写实现；修 Bug 先写复现根因的回归测试（见 [AGENTS.md](../AGENTS.md#bug)）。仅补测既有行为时在提交说明注明「补测试，未先失败」。
- **视觉改动**：新界面先在 [统一 H5](../design/keeva-review.html) 评审，已有页面运行 `make shots` 对照设计稿；`make test-ui` 会弹窗抢焦点，仅在用户要求验收时最后执行。

## 3. Hook、静态门禁与本地签名维护

- **Agent Hook**：配置与脚本以 [.agents/hooks.json](../.agents/hooks.json) 为唯一事实源；`PreToolUse` 做安全与不可逆预检，`PostToolUse` 覆盖 `edit_file`/`write_file` 与常规 `apply_edits` 轻检查，`Stop` 对全量改动文件与文档断链兜底，不跑全量编译测试，也不替代独立审查。
- **UI 与架构门禁**：检查范围与规则以 [check_ui.py](../tools/check_ui.py) 与 [check_arch.py](../tools/check_arch.py) 为唯一事实源。
- **本地签名配置**：macOS 与 Android 签名变量按 [.signing.env.example](../.signing.env.example) 填入根目录 `.signing.env`（git 忽略，建议 `0600`），私钥与证书放仓库外 `~/.signing/`。
- **失效清理与边界**：测试与现行契约脱节或功能退役时直接重写或同批删除，绝不保留僵尸测试。实跑验证与禁止外推红线以 [AGENTS.md](../AGENTS.md#安全红线与边界) 为准；所有门禁在本地提交前执行。

## 4. 门禁

Makefile 全部 `.PHONY` 目标与 Windows 原生测试统一登记如下（具体命令参数、查找逻辑与产物路径以 [Makefile](../Makefile) 与对应脚本为准）：

| 类别 | 目标 / 入口 | 验证内容与触发时机 |
| --- | --- | --- |
| 综合静态门禁 | `make quick` | 等同 `make check`，每次迭代与提交前必跑。 |
| 综合静态门禁 | `make check` | 依次运行 `check-tokens`、`check-ui`、`check-arch`、`check-rust`、`check-desktop`。 |
| 细分静态门禁 | `make check-tokens` | 校验 Flutter 与 H5 设计令牌生成产物与 `design/tokens.json` 同步。 |
| 细分静态门禁 | `make check-ui` | 检查页面、组件与主题的令牌与共享组件入口约束。 |
| 细分静态门禁 | `make check-arch` | 运行架构与断链检查及 `tools/test_check_*.py` 工具与 Hook 自测（含通道边界、依赖方向、禁私接 HTTP、全端禁跳测与登记核对）。 |
| 细分静态门禁 | `make check-rust` | 校验根工作区与 `tests/interop/` 的 `rustfmt` 与 `clippy`。 |
| 细分静态门禁 | `make check-desktop` | 校验 Flutter 代码格式与 `flutter analyze`。 |
| 核心单测 | `make test` | 依次运行 `test-rust` 与 `test-desktop`，功能完成必跑，支持离线运行。 |
| 核心单测 | `make test-rust` | 运行 Rust 工作区单测、平台合约测试与假平台全流程测试。 |
| 核心单测 | `make test-desktop` | 运行 `app/test/` 下的 Dart 单测与 `RustLib.initMock` Widget 交互测试。 |
| 独立互操作 | `make test-interop` | 在临时目录运行 KeePassXC CLI 与 Keeva Core 合成库读写互操作（改 KDBX 读写时必跑）。 |
| 原生与扩展测试 | `make test-swift` | 运行 macOS 无窗口 `PlatformContracts` 原生合约单测（零用例判失败）。 |
| 原生与扩展测试 | `make test-android` | 运行 Android Kotlin JVM 合约单测（零用例判失败）。 |
| 原生与扩展测试 | `ctest --test-dir <build-dir> -C Release` | 在 Windows 运行 `app/windows/tests/` C++ 原生合约单测。 |
| 原生与扩展测试 | `make build-extension` | 编译 Chrome 扩展 WASM 加密模块并生成扩展产物。 |
| 原生与扩展测试 | `make test-extension` | 构建扩展并运行 Node.js 单测与扩展独立 Rust 互操作测试。 |
| 代码生成 | `make tokens` | 从 `design/tokens.json` 重新生成 Flutter 令牌、图标与 H5 CSS 变量。 |
| 代码生成 | `make frb` | 重新生成 FRB 绑定并格式化 Rust/Dart。 |
| macOS 构建与打包 | `make sync-macos-signing` | 从 `.signing.env` 同步本地 macOS 签名配置。 |
| macOS 构建与打包 | `make build-rust` | 构建 macOS 链接的 Release `keeva_facade` 静态库。 |
| macOS 构建与打包 | `make build-macos` | 构建 macOS Debug `Keeva.app`。 |
| macOS 构建与打包 | `make build-macos-release` | 构建 macOS Release `Keeva.app`。 |
| macOS 构建与打包 | `make package-macos` | 封装 macOS Distribution `Keeva.pkg` 与校验和。 |
| macOS 构建与打包 | `make test-package-macos` | 打包并解包校验 macOS PKG 结构、资源、签名、脚本与清单。 |
| Windows 打包 | `make package-windows` | 基于 `installer/spec.json` 渲染 Inno Setup 脚本与位图并在 Windows 编译安装包。 |
| Windows 打包 | `make test-package-windows` | 校验渲染后的 Windows 安装脚本、位图、清单预览与校验和。 |
| Android 构建 | `make build-rust-android` | 交叉编译 Android `arm64-v8a` 动态库并校验 16 KB 页对齐。 |
| Android 构建 | `make build-android` | 构建 Android Debug APK 并校验 ABI。 |
| Android 构建 | `make build-android-release` | 使用外部正式签名构建 Android Release APK（未配置时拒绝回退 debug 签名）。 |
| 评审与本机运维 | `make shots` | 无窗口渲染 UI 评审截图到 `target/shots`（不进 `make test`，PNG 不入库）。 |
| 评审与本机运维 | `make test-ui` | 用合成库在 macOS 真实窗口运行 `integration_test`（会抢焦点，仅按需授权执行）。 |
| 评审与本机运维 | `make register-chrome-dev` | 写入开发版用户级 Chrome Native Messaging 主机清单。 |
| 评审与本机运维 | `make unregister-chrome-dev` | 移除开发用用户级 Chrome 主机清单。 |
| 评审与本机运维 | `make uninstall-macos` | 移除 `/Applications/Keeva.app` 与系统级 Chrome 主机清单（须先获用户授权）。 |
