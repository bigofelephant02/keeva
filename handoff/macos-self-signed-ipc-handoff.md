# macOS 自签名与 Chrome IPC 修复交接

交接时间：2026-12-11 23:03（UTC+8）。
工作区：Keelune；本轮改动未提交。
用户要求暂停执行并交接。

> [!WARNING]
> 当前 [Keelune.pkg](file:///Users/taicheng/dev/source/taicheng/keelune/target/package/Keelune.pkg) 仍是 21:57 生成的旧沙箱包。
> 本轮没有重编 Release 应用，也没有生成新安装包。
> 不得把旧产物或旧验包日志当成本轮修复的通过证据。

## 1. 目标与已拍板方案

修复安装后 Chrome 扩展无法连接的问题。
用户确认永久使用本地自签名。
用户已批准关闭产品 macOS App Sandbox，并开启 Hardened Runtime（强化运行时）。

目标安全契约：
- 双方通过 `getpeereid` 核对同一 UID。
- 从 `LOCAL_PEERTOKEN` 取得内核 audit token。
- 核对对端程序标识与同叶证书 SHA-1。
- 使用 `SecCodeCheckValidity` 验证运行程序。
- 同时核对签名 `runtime` 标志、动态 `valid` 与 `runtime` 标志。
- IPC 目录保持本用户所有、权限 `0700`。
- Rust 与 Chrome 的加密通信及用户配对流程保持不变。

初始观测：
- 系统级 Native Messaging 清单存在，路径与扩展来源正确。
- 已安装的主应用正在运行。
- Chrome 能启动辅助进程，但辅助进程很快退出。
- 共享目录没有 `ipc.sock`，只有锁文件。
- 用户确认自动填充开关已打开，设置页提示服务未启动或无法连接。

已确认的权限机制：文件读写临时例外不授予 Unix Domain Socket 的 `network-bind` / `network-outbound`。
依据为 [application.sb](file:///System/Library/Sandbox/Profiles/application.sb#L953-L958)。
本轮 `sandbox-exec` 合成实验中，只有文件写权限时 `bind()` 返回 `EPERM`；增加实验沙箱的 socket 绑定权限后成功。

**证据边界：** 上述实验验证了权限机制，不等于已复现安装应用的完整故障。
系统日志未捕获已安装主应用的对应 `Sandbox deny`。
真实已签名双端 IPC 正样本与 Chrome 首次连接仍未验收。
终端读取旧应用容器曾被拒绝；不要绕过该访问限制。

不采用未公开的 `temporary-exception.sbpl` 产品配置。
不修改系统沙箱、系统设置或全局钥匙串。
本地自签名无 Apple Team ID；主应用为加载内嵌 Flutter 框架保留 `disable-library-validation` 例外。
这意味着库验证并非完整开启，不能宣称所有注入保护均保留。
辅助进程只链接系统库，不保留该例外。

## 2. 已完成的 12 个文件改动

| 文件 | 本轮改动 |
| --- | --- |
| [Release.entitlements](file:///Users/taicheng/dev/source/taicheng/keelune/app/macos/Runner/Release.entitlements) | 仅保留 `com.apple.security.cs.disable-library-validation=true`；移除 App Sandbox 与文件、网络临时例外。 |
| [DebugProfile.entitlements](file:///Users/taicheng/dev/source/taicheng/keelune/app/macos/Runner/DebugProfile.entitlements) | 仅保留 `cs.allow-jit=true` 与 `cs.disable-library-validation=true`。 |
| [Helper.entitlements](file:///Users/taicheng/dev/source/taicheng/keelune/app/macos/Helper/Helper.entitlements) | 改为空权限字典；保留文件。 |
| [Host.entitlements](file:///Users/taicheng/dev/source/taicheng/keelune/app/macos/RunnerTests/Host/Host.entitlements) | 测试宿主改为空权限字典。 |
| [project.pbxproj](file:///Users/taicheng/dev/source/taicheng/keelune/app/macos/Runner.xcodeproj/project.pbxproj) | Runner 与 Helper 三配置均启用 `ENABLE_HARDENED_RUNTIME`；两者 Release 禁止注入基础权限。测试宿主不启用 runtime，用于拒绝负样本。 |
| [ScopedFiles.swift](file:///Users/taicheng/dev/source/taicheng/keelune/app/macos/Runner/ScopedFiles.swift) | 创建与解析普通文件书签；移除 security scope 操作。授权表改为 `[String: URL]`，删 `NewFileGrant` 与 `withExtendedLifetime`。原子发布、权限、文件身份与符号链接保护保持不变。 |
| [FileChannelHandler.swift](file:///Users/taicheng/dev/source/taicheng/keelune/app/macos/Runner/FileChannelHandler.swift) | Finder 显示操作使用普通书签；保留可达性检查、主线程回调与错误映射。 |
| [LocalIPCTransport.swift](file:///Users/taicheng/dev/source/taicheng/keelune/app/macos/Shared/LocalIPCTransport.swift) | 移除对端沙箱权限检查；对同一 audit-token `SecCode` 请求动态签名信息，核对 `valid` 与 `runtime`。 |
| [LocalIPCTests.swift](file:///Users/taicheng/dev/source/taicheng/keelune/app/macos/RunnerTests/LocalIPCTests.swift) | 更新无 Hardened Runtime 测试宿主的拒绝测试名称与说明。此负样本不证明生产正样本联通。 |
| [PlatformChannelHandlersTests.swift](file:///Users/taicheng/dev/source/taicheng/keelune/app/macos/RunnerTests/PlatformChannelHandlersTests.swift) | Finder 回调目标断言对双方 URL 调用 `resolvingSymlinksInPath()`，处理 `/var` 与 `/private/var` 别名。未更改产品代码以适配测试。 |
| [test_package.py](file:///Users/taicheng/dev/source/taicheng/keelune/tools/macos/test_package.py) | 检查双方 runtime 标志；精确比较 Release 权限字典；删除重复深验。主应用仅允许 LV 例外，Helper 必须为空权限。 |
| [architecture.md](file:///Users/taicheng/dev/source/taicheng/keelune/docs/architecture.md) | 本轮只更新本地 IPC 的非沙箱与 runtime 契约。 |

> [!IMPORTANT]
> 工作区还存在同期外部重构。
> 涉及 [architecture.md](file:///Users/taicheng/dev/source/taicheng/keelune/docs/architecture.md)、[Makefile](file:///Users/taicheng/dev/source/taicheng/keelune/Makefile)、[.agents](file:///Users/taicheng/dev/source/taicheng/keelune/.agents)、[check_arch.py](file:///Users/taicheng/dev/source/taicheng/keelune/tools/check_arch.py) 与 [test_check_arch_and_hooks.py](file:///Users/taicheng/dev/source/taicheng/keelune/tools/test_check_arch_and_hooks.py)。
> 不得还原这些外部改动，也不得将其全部算入本次提交。
> 架构文档从 324 行改为精简版；本轮仅调整 IPC 行，保留外部重写。

## 3. Thermos 独立审查与修正状态

两路审查员与原编写代理不同，均执行只读审查。
已完整读取后来新建的 [thermos/SKILL.md](file:///Users/taicheng/dev/source/taicheng/keelune/.agents/skills/thermos/SKILL.md)。
两路均未报告明确的 P0/P1。

审查会话：
- [原生签名与 IPC 安全审查](conversation://a3dfb742-8316-47e8-86ad-cb9f8b352f77)。
- [文件访问与代码质量审查](conversation://65d25eef-810b-427f-af33-5e4ea4b0cbaa)。

| 发现 | 修正 | 状态 |
| --- | --- | --- |
| P2：静态 `kSecCodeInfoFlags` 不证明运行进程状态 | 对同一 `guest` 请求 `kSecCSDynamicInformation`；读取 `kSecCodeInfoStatus`，同时保留静态 runtime 检查 | 已改；Swift 测试通过；待独立增量复审 |
| P2：权限黑名单漏掉其他 runtime 例外 | 精确比较主应用与 Helper 权限字典 | 已改；待新包验包与独立增量复审 |
| P3：重复 `codesign --verify` | 保留逐个二进制的深验，删循环前重复调用 | 已改；待独立增量复审 |
| P3：无资源职责的 `NewFileGrant` | 直接保存 URL，删空壳类和生命周期闭包 | 已改；Swift 测试通过；待独立增量复审 |

SDK 依据：
[SecCode.h](file:///Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk/System/Library/Frameworks/Security.framework/Headers/SecCode.h#L330-L445) 区分静态 flags 与动态 status。
C 原型使用 `SecStaticCodeRef`，文档却要求动态调用传 `SecCodeRef`。
本轮用 `unsafeBitCast(guest, to: SecStaticCode.self)` 适配该公开 API 原型，并保留平台契约说明。
该桥接已编译通过；生产双方动态查询尚无正样本验收。

**尚未请求审查员复审最后 3 文件的增量修复。**
交接后应补独立复审，不能把先前审查结论当作最终版本无问题。

## 4. 实际验证与当前磁盘状态

| 检查 | 已观测结果 |
| --- | --- |
| 旧包回归检查 | 修改验包测试后运行，因 `Missing Hardened Runtime: Keelune.app` 失败；符合预期红测。 |
| 最新 `make test-swift` | 最后 3 处修正后重新运行，退出码 0；`99 passed, 0 skipped`。 |
| `plutil -lint` | 四份权限文件与 Xcode 工程配置通过。 |
| `git diff --check` | 各次本轮代码修改通过。 |
| Python AST | 第一版验包脚本语法通过；最终白名单版待新包执行。 |
| `make check` | 初次运行 tokens 与 UI 通过；架构脚本对本仓库返回 0。随后 Hook/架构自测执行 32 项，有 7 项失败。外部工具修改后尚未重跑完整门禁。 |
| `make check-rust` | 携带中国 Cargo 配置，退出码 0。 |
| `make check-desktop` | 退出码 0。 |
| `make test` | 本輪未运行。 |
| `make test-extension` | 本轮未运行。 |
| 最新 Rust / Flutter Release | 本轮尚未重编。 |
| 新包打包与验包 | 本轮尚未执行；不存在可交付的新包证据。 |

最新收尾钩子报告（不是主代理手动重跑）：
- 自测执行 32 项，仅 `test_real_repo_code_targets_pass_under_budget` 失败。
- 架构代码扫描耗时 `0.310s`，测试要求 `<0.250s`。
- 失败位于 [test_check_arch_and_hooks.py](file:///Users/taicheng/dev/source/taicheng/keelune/tools/test_check_arch_and_hooks.py#L319)。
- 本轮没有修改该工具自测，也没有放宽时限。
- 该报告不证明此前其他失败在最终工作区均已稳定修复；下一会话需重跑完整门禁。

最新原生结果：[CD91698E-6E8B-4C19-8B26-4B2243328DDB.xcresult](file:///Users/taicheng/dev/source/taicheng/keelune/target/native-tests/CD91698E-6E8B-4C19-8B26-4B2243328DDB.xcresult)。

本轮日志：
- [test-swift.stdout.log](file:///Users/taicheng/dev/source/taicheng/keelune/target/package/logs/test-swift.stdout.log)；[test-swift.stderr.log](file:///Users/taicheng/dev/source/taicheng/keelune/target/package/logs/test-swift.stderr.log)。
- [check.stdout.log](file:///Users/taicheng/dev/source/taicheng/keelune/target/package/logs/check.stdout.log)；[check.stderr.log](file:///Users/taicheng/dev/source/taicheng/keelune/target/package/logs/check.stderr.log)。
- [check-rust.stdout.log](file:///Users/taicheng/dev/source/taicheng/keelune/target/package/logs/check-rust.stdout.log)；[check-rust.stderr.log](file:///Users/taicheng/dev/source/taicheng/keelune/target/package/logs/check-rust.stderr.log)。
- [check-desktop.stdout.log](file:///Users/taicheng/dev/source/taicheng/keelune/target/package/logs/check-desktop.stdout.log)；[check-desktop.stderr.log](file:///Users/taicheng/dev/source/taicheng/keelune/target/package/logs/check-desktop.stderr.log)。

旧 [Keelune.pkg](file:///Users/taicheng/dev/source/taicheng/keelune/target/package/Keelune.pkg) 约 21 MiB。
之前读取的 SHA-256 为 `b57de335749916105fd4422c42d6af320689ce353b3f85e71b482c02ef9874dc`。
该值只标识旧包，不代表本轮修复。
旧 Release 应用与旧构建、验包日志也未刷新。

## 5. 下一会话直接接续

先读取本交接，再读取当前 [AGENTS.md](file:///Users/taicheng/dev/source/taicheng/keelune/AGENTS.md)、[keelune-mode](file:///Users/taicheng/dev/source/taicheng/keelune/.agents/skills/keelune-mode/SKILL.md) 与 [testing.md](file:///Users/taicheng/dev/source/taicheng/keelune/docs/testing.md)。
核对当前未提交差异，保护其他会话改动。
只用合成数据库与合成凭据。

按顺序执行，不并发运行 Cargo、FRB、Flutter 或打包：

1. 运行完整门禁。

   ```sh
   KEELUNE_CARGO_ARGS='--config config/cargo-china.toml' make check &&
   KEELUNE_CARGO_ARGS='--config config/cargo-china.toml' make test &&
   KEELUNE_CARGO_ARGS='--config config/cargo-china.toml' make test-extension
   ```

   分别保留 stdout/stderr。
   若外部工具自测仍失败，报告准确失败与归属。
   不篡改外部文件来凑通过；也不声称 `make check` 全通。

2. 重编 Rust 与 macOS Release。

   ```sh
   KEELUNE_CARGO_ARGS='--config config/cargo-china.toml' make build-rust \
     > target/package/logs/build-rust.stdout.log \
     2> target/package/logs/build-rust.stderr.log
   (cd app && fenv exec flutter build macos --release \
     > ../target/package/logs/build-macos-release.stdout.log \
     2> ../target/package/logs/build-macos-release.stderr.log)
   ```

   保留增量缓存；不要运行 `cargo clean`。
   遇到工具或系统权限拒绝时停止，不传不存在的 `BypassSandbox` 参数。

3. 重新打包并验包。

   ```sh
   make test-package-macos \
     > target/package/logs/test-package-macos.stdout.log \
     2> target/package/logs/test-package-macos.stderr.log
   shasum -a 256 target/package/Keelune.pkg
   ```

   核对验包成功输出。
   核对双方 `flags=0x10000(runtime)`。
   主应用权限必须精确为 `{'com.apple.security.cs.disable-library-validation': True}`。
   Helper 权限必须精确为空字典。
   不得包含 `get-task-allow`、JIT 或其他例外。

4. 补独立增量复审并交付。

   复审范围为 [LocalIPCTransport.swift](file:///Users/taicheng/dev/source/taicheng/keelune/app/macos/Shared/LocalIPCTransport.swift)、[ScopedFiles.swift](file:///Users/taicheng/dev/source/taicheng/keelune/app/macos/Runner/ScopedFiles.swift) 与 [test_package.py](file:///Users/taicheng/dev/source/taicheng/keelune/tools/macos/test_package.py)。
   本会话审查子代理将结束；下一会话启动新的独立只读审查员。
   不自动安装、启动或提交。

## 6. 用户实机安装与迁移验收

> [!WARNING]
> 关闭产品 App Sandbox 后，应用数据目录改为 [Application Support/keelune](file:///Users/taicheng/Library/Application%20Support/keelune)。
> 本轮未实现旧容器设置的自动迁移。
> 密码库文件不应被清理；需要用户重新打开。

仅在新包完成构建、验包后执行：
1. 保存旧应用的未提交内容。
2. 正常退出旧 Keelune。
3. 由用户安装新包。
4. 由用户启动应用。
5. 重新打开密码库。
6. 重新启用 Chrome 自动填充。
7. 检查 [ipc.sock](file:///Users/taicheng/Library/Caches/tech.taicheng.keelune.ipc/ipc.sock) 是否生成。
8. 验收 Chrome 配对与填充。
9. 验收登录钥匙串与 Touch ID。

本轮未安装、启动或终止用户应用。
未修改系统设置或全局钥匙串。
未提交任何改动。
单测与验包不能代替上述真实平台验收。
