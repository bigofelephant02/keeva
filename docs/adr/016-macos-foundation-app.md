# ADR 016：可运行的 macOS Foundation 应用

日期：2026-10-21。状态：接受可运行只读预览；隔离应用基础解锁/锁定测试通过，不放行 F4/M1。

用户明确要求继续推进到 Mac 可运行软件，因此先将现有只读 Foundation 接成可启动窗口，不扩大编辑/保存功能。`apps/desktop` 使用仓库固定 FVM Flutter。主应用暂用 MethodChannel → Swift 原生能力适配 → 现有 Rust ABI v4；Rust 仍是 source/session/epoch/投影的唯一状态源。Dart 只存视图投影、句柄和拒绝迟到结果的界面 operation generation。解锁和文件读取走原生后台队列，锁定直接撤销 Rust host，不等待 KDF 队列。

这是一条可替换的 Foundation 传输入口，不宣称已完成计划中的 FRB Native Assets、Riverpod、双真实 Engine 或 Credential Provider。未新增 Core ABI 或文件写入能力。实际系统选文件仅生成 read-only scoped bookmark；内置示例使用只允许该 bundle resource 的专用 backend，不能作为外部授权失败的无 scope fallback。fixture 的低成本 KDF 仅由显式 dev-fixtures 生成，随开发预览打包，不能用于产品新建库。

界面提供内置合成库、合成测试文件选择、主密码、条目摘要、当前页筛选、分页、锁定；当前没有 keyfile UI、秘密字段读取、编辑、保存、附件或历史操作。用户应只测试合成库。UI 定时获取 Rust 生命周期快照，发现 session/epoch 失效清除投影；这是单 Engine 快照轮询，不是有界事件桥接验收。Dart/Swift 字符串副本不能保证清零。

已执行 macOS arm64 Release 构建、ad-hoc 签名校验和实际窗口启动；Flutter analyze 与离线 widget 迟到解锁撤销测试通过。实际沙盒 Flutter integration test 能打开内置示例并显示密码框/错误密码提示，但正确密码后未出现条目，测试失败。相同 bundle 合成库用 Rust 开发工具只读解锁成功、源/资源 SHA-256 相同；该失败当时尚待定位，不将构建或窗口显示计作完整解锁验收；后续修复见下。用户随后要求自行测试，停止对应用窗口的自动操作，不重新启动或替换其正在测试的应用。

入口：`KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml --offline' python3 scripts/run_macos.py`。`--build-only` 只构建，`--test` 执行实际 macOS integration test；交互测试会启动应用，勿与人工测试并行。工具依赖和编译输出留在忽略目录。当前为 Apple Silicon 开发预览，无 Developer ID、公证、分发安装或真实凭据验收。

## 后续运行验证（2026-10-21）

用户报告手测成功。自动测试增加输入控制器的布尔断言后定位：integration_test 默认保留 OS 键盘连接，直接使用 tester.enterText 而未注册测试键盘，文本未进入控制器。显式注册/清理文档提供的测试键盘后通过；对原生后台任务使用有界状态等待，而非将帧稳定当作全部任务完成。

`scripts/verify_desktop.py` 将源复制到有生成标记的 target 目录，使用独立 dev.keeplune.integration / KeepluneIntegration.app / sandbox container；不会替换原构建或操作用户现有窗口。真实 Flutter Engine、MethodChannel、Swift 原生 I/O、Rust Core 和沙盒内置资源读取均实际运行，错误密码、正确解锁、筛选、锁定清理与二次打开通过。输入由测试键盘模拟，不将此测试冒充 OS IME/系统 OpenPanel 手工验收；用户手测另行记录。Flutter 工具仍输出一条非致命 foreground warning，但测试运行并成功结束。完整日志 target/macos-isolated-integration.log。

这只解决基础运行验收，不完成保存、秘密字段访问、FRB/Riverpod 或多 Engine。

2026-10-21 用户要求移除产品测试/调试能力：删除内置示例库、测试密码、openDemo、工程标签与内部资格诊断 UI。自动化改为正常 open 流程，不向产品添加测试入口。用户自行手测解锁时停止界面自动化；后续一次重新启动是用户明确授权，未代为输入密码。
