# Windows 宿主接力交接

交接时间：2026-12-12（UTC+8）。分支：`main`。本轮提交前基线：`ba742f6c`。

先阅读 [Windows 宿主设计](../docs/features/windows-host.md)、[架构边界](../docs/architecture.md)、[产品清单](../docs/product.md) 与 [测试规则](../docs/testing.md)。本文记录接力入口，不另建产品事实源。

> [!IMPORTANT]
> 阶段 0 已完成。Windows 原生宿主尚未创建。没有 Windows Runner、安装包、代码签名或实机验收证据。macOS 上通过的共享测试不能证明 Windows 系统能力可用。

## 1. 已确定的决策

1. 支持目标为 Windows 11 22H2+，计划提供 x64 与 arm64。
2. 使用原生 DWM 着色标题栏，保留 Snap Layouts。非客户区不进入 Flutter 视口，`extendsIntoTitlebar=false`，不伪造固定顶部边距。
3. 主窗口关闭先走 Rust 关闭协调器。处理草稿后锁库并隐藏至托盘。托盘退出走共享退出排空路径。
4. 使用传统安装器，候选为 WiX MSI 或 Inno Setup。应用、DLL 与助手使用固定安装路径，安装器登记 URI 协议和 Chrome 清单。
5. 不用弱实现冒充 `BiometryCurrentSet` 或 `WhenUnlockedThisDeviceOnly`。Windows Hello 策略须先重新设计并取得批准。

## 2. 阶段 0 已完成的基础

| 内容 | 接力入口 |
| --- | --- |
| 设计与产品状态 | [windows-host.md](../docs/features/windows-host.md)、[architecture.md](../docs/architecture.md)、[product.md](../docs/product.md)、[docs/README.md](../docs/README.md) |
| 平台错误域与托盘引用 | [types.rs](../crates/keelune_platform/src/types.rs)、[contract.rs](../crates/keelune_platform/tests/contract.rs) |
| Rust 菜单绑定与一次性执行 | [menu.rs](../crates/keelune_core/src/session/menu.rs)、[菜单回归](../crates/keelune_core/src/session/menu/tests.rs) |
| FRB 投影与回执转换 | [Facade API](../crates/keelune_facade/src/api/)、[Rust 绑定](../crates/keelune_facade/src/frb_generated.rs)、[Dart 绑定](../app/lib/src/rust/) |
| 自包含托盘适配 | [MenuWindow.swift](../app/macos/Runner/MenuWindow.swift)、[AppDelegate.swift](../app/macos/Runner/AppDelegate.swift) |
| Windows 静态代理 | [proxy.rs](../crates/keelune_facade/src/proxy.rs)、[proxy/windows.rs](../crates/keelune_facade/src/proxy/windows.rs) |
| 展示维度与已接通能力门控 | [effect_host.dart](../app/lib/host/effect_host.dart) |
| Windows DLL 加载入口 | [main.dart](../app/lib/main.dart) |
| 桌面命令与文本历史 | [native_menu.dart](../app/lib/pages/native_menu.dart)、[workspace_view.dart](../app/lib/pages/workspace_view.dart) |
| Windows 共享层回归 | [windows_profile_test.dart](../app/test/windows_profile_test.dart)、[windows_menu_test.dart](../app/test/windows_menu_test.dart) |

关键变化：
- `StatusItemAction` 直接携带 Rust 签发的 `reference`。宿主点击时原样上报，不再按动作 ID 查系统菜单旁路表。
- 菜单可用性、一次性执行与锁库撤销仍由 Rust 独占。桌面快捷键复用同一菜单执行路径。
- Windows 文本 `Ctrl+Z` / `Ctrl+Shift+Z` 在匹配阶段让出，`Ctrl+Y` 使用标准文本重做意图。结构历史不抢文本历史。
- 非 macOS 桌面使用 `Ctrl`，不把 Windows 键当命令键。独立工作区与 Android 实体键盘仍保留局部快捷键。
- 新增 `win32` 与 `h_result` 错误域。只允许白名单域与有符号整数码，不传原始异常文本。
- WinHTTP 静态代理支持默认 HTTP 端口 80、HTTP URI 前缀、IPv6 和 bypass。HTTPS 目标仍使用 HTTP CONNECT，不将默认代理端口误设为 443。
- `supportsBrowserAutofill` 仍只对 macOS 返回真。Windows/Linux 未接入时不展示可用自动填充入口。

## 3. 在 Windows 开工

### 3.1 准备环境

- 拉取最新 `main`，先核对工作区是否干净。
- 使用 Rust 1.92、Flutter 3.50.1、VS 2022 C++ 工具与 Windows 11 SDK。
- 按架构准备 `x86_64-pc-windows-msvc` 或 `aarch64-pc-windows-msvc`。两个架构分别验证，不用 x64 成功代替 arm64 验证。
- 运行 `flutter doctor -v`，确认 Windows 桌面工具链。
- 当前 Makefile 和签名工具以 macOS/Android 为主。不要假设它们已经提供 Windows 构建或签名目标。

### 3.2 第一次验证

在仓库根目录运行：

```powershell
cargo test --workspace --locked
```

此命令在 Windows 会编译并链接 WinHTTP FFI。macOS 的纯解析单测没有覆盖这条分支。

再运行现有 Flutter 共享测试。若环境不使用 `fenv`，进入应用目录后使用已固定版本的 SDK：

```powershell
Set-Location app
flutter pub get
flutter analyze --fatal-infos
flutter test
```

回到仓库根目录，运行可用的 Python 架构与 UI 静态检查。原生能力接入后再补 Windows 合约测试、构建和安装包校验入口。

> [!NOTE]
> 本机曾尝试离线 Windows 目标检查。它因缺少缓存依赖 `curve25519-dalek-derive` 停止，未到达 Facade 编译。不能把该尝试记为 Windows FFI 编译通过。

## 4. 分阶段接力

### 阶段 1：核心宿主

- 新建 Windows Runner，编译最新 Facade DLL，再构建 Flutter 应用。
- 同进程多引擎共享同一 DLL 和同一个 Core，不创建第二套业务会话。
- 实现文件选择、稳定身份、限量读取、独占创建、同卷替换、文件拖入和引用释放。
- 实现剪贴板写入、历史/云同步排除、所有权清除与有界读图。
- 实现原生标题栏、窗口防采集、锁屏/睡眠事件和共享关闭排空。
- 扩展 [contract.rs](../crates/keelune_platform/tests/contract.rs) 与 [check_arch.py](../tools/check_arch.py)，双向核对 Windows 方法、事件、禁用词与禁止私接 HTTP。
- 未接入能力明确拒绝。阶段 1 只提供主密码与密钥文件解锁，不宣称 Windows Hello 已接通。

### 阶段 2：安全与桌面体验

- 先定安全存储策略，再实现 TPM 锚定的信封。无 TPM 或无法满足策略时拒绝，不静默降级。
- 先在 Rust 为 `PendingAuth` 补显式取消与有界等待，再接默认浏览器和 `keelune://` 回调。
- 接通冷启动与已运行实例转发，拒绝旧回调、重复回调和取消后回调。
- 实现 Windows Graphics Capture 单帧采集、托盘和独立设置窗口。
- PAC/WPAD 仍是 TODO。未来按 URL 在共享传输层处理，不能放到 Flutter 或 C++ 业务层。

### 阶段 3：Chrome 与分发

- 实现 Named Pipe 双向对端核验和独立 `KeeluneNativeMessagingHost.exe`。
- 复用现有扩展、Noise 配对与 Rust 凭证释放，不另写 Windows 自动填充流程。
- 接通并验收后，才在单一门控中开启 Windows 自动填充。
- 完成 Authenticode 签名和传统安装器，登记 URI 协议、助手绝对路径与 Chrome `allowed_origins`。
- 校验升级、卸载、注册表位数与残留清单。真实 Chrome 联通须独立人工验收。

## 5. 安全边界

1. Windows Hello 允许 PIN，不保证生物集合变化使应用密钥失效。`UserConsentVerifier` 不把提示框和密文解封密码学绑定。
2. 用户域 DPAPI 可随漫游配置迁移。锁屏不撤销已运行进程的解密权。严禁 `CRYPTPROTECT_LOCAL_MACHINE`，它会扩大至同机其他用户。
3. `ReplaceFileW` 不支持 `REPLACEFILE_WRITE_THROUGH`。替换后的文件身份来自替换文件。部分失败可能已经修改原件，必须返回 `OutcomeUncertain` 并交 Rust 读回核对。UNC/SMB 不自动降级为原地截断覆写。
4. Named Pipe 必须有当前用户 DACL、`PIPE_REJECT_REMOTE_CLIENTS`、对端进程句柄与预期程序身份核验。仅同 SID 或任意受信 Authenticode 发布者不足以建立信任。允许的发布者与叶证书 SHA-1 应固定并设计轮换策略。
5. 默认浏览器关闭标签页不通知应用。不得用失焦或重新激活猜取消。超时、显式取消、PKCE/state 与准确回调检查归 Rust。

TPM 设备绑定、锁屏清零与 IPC 签名核验均不能据此声称等同 macOS Hardened Runtime 或抵抗同用户注入。详见 [Windows 设计的安全边界](../docs/features/windows-host.md#5-安全存储策略不能同名弱化)。

## 6. 已运行的 macOS 验证

以下为阶段 0 最终集成工作区的实际结果，不是 Windows 验收：

| 检查 | 结果 |
| --- | --- |
| `make check`（携带中国 Cargo 配置） | 通过；Rust/Dart 零告警，287 文件格式无变化，36 项架构工具测试通过 |
| `make test-rust` | 852 项通过，包括 87 项 Facade 测试与 HTTPS 回环测试 |
| `make test-desktop` | 1192 项 Flutter 测试通过 |
| `make test-swift` | 102 项通过，0 跳过 |
| `git diff --check` | 通过 |
| 独立双路盲审 | 两项 P2 已修复并复审；最终无阻塞项 |

此前 Chrome/UI 修复批次还运行了 `make test-extension`，196 项 Node 与 2 项 Rust 互操作测试通过。阶段 0 没有再次运行该扩展目标，不要混报时间与范围。

## 7. Windows 待补的证据

- Windows FFI 实际编译链接、两架构 Runner 构建与原生合约单测。
- 本地 NTFS/ReFS、Unicode/长路径、跨卷、云同步与 UNC/SMB 的写入和不确定结果验证。
- 剪贴板换主、清除失败、历史与云同步排除。
- 无 TPM、密钥失效、锁屏在途认证、漫游迁移及 Windows Hello 策略验证。
- Dropbox 取消、超时、冷启动回调、协议冲突与真实系统代理。
- 多屏 DPI、Snap、焦点、深浅色、高对比与单帧采集。
- 真实 Chrome 首次配对、锁库唤醒、跨来源确认与一次性释放。
- 签名安装包、清单、升级、卸载与系统登记人工验收。

只使用合成数据库和合成凭据。不得读取真实密码库，日志不得包含字段、主密码、回调令牌或完整投影。未经明确授权，不安装、覆盖或启动正式应用。
