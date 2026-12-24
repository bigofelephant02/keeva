# Keeva Windows 与 Chrome 自定义发布维护指南

本文记录基于官方 Keeva 的自定义修复、验证证据、版本映射、回滚方式和后续同步官方更新的流程。本文中的自定义发布号为 `1.2.0-custom.1`；文中出现的 `1.1.0` 仅指上游历史发布、首次验收安装或回滚证据，不再作为新版本号。

## 基线与分支

| 项目 | 值 |
| --- | --- |
| 官方基线提交 | `45229eaf0c4722e5db418c3bfa31989fd40c1b2b` |
| 工作分支 | `fix/windows-extension-compat` |
| 自定义发布号 | `1.2.0-custom.1` |
| 当前构建工作树 | `E:\Worktrees\keeva\_root\temp-worker-01a2` |
| 上游仓库 | `https://github.com/iamdennisme/keeva` |

本轮尚未取得 `cass-code-archive` 所需需求单号，因此只保留工作树内源码、文档和构建产物，不创建提交或推送远端，也不创建个人 fork。

## 自定义修复明细

| 文件 | 改动与目的 |
| --- | --- |
| `.flutter-version` | Flutter 从 `3.50.1` 升至 `3.52.0-0.2.pre`。该版本包含已确认的 ANGLE `41c0f6c4` 修复，用于消除多引擎窗口切换时 `flutter_windows.dll` 的 `0xC0000005` 崩溃。 |
| `app/pubspec.yaml`、`app/pubspec.lock` | 版本升至 `1.2.0+4`，同步 Flutter 3.52 锁定的 `test_api 0.7.16`。 |
| `app/windows/runner/win32_window.cpp` | `SetChildContent` 把 Flutter message-only 视图重新挂到宿主后，按宿主真实 DPI 发送 `WM_DPICHANGED_BEFOREPARENT`，再发送 `WM_SIZE`。旧实现沿用主显示器的 DPR，导致 Flutter 逻辑坐标与宿主原生坐标错位，标题栏三枚窗口按钮绘制在画面外。 |
| `app/windows/tests/windows_host_test.cpp` | 新增 `ChildMessageProbe` 与 `TestChildContentResyncsDpiMetrics`，校验 DPI 与尺寸消息顺序及数值。 |
| `extensions/chrome/worker.mjs` | `storage.local.setAccessLevel` 改为能力检测：Chrome 111–139 缺失该 API 时继续初始化；Chrome 140+ 仍调用 `TRUSTED_CONTEXTS`。 |
| `extensions/chrome/crypto/channel.mjs` | Native channel 打开前采用相同能力检测，避免 Chrome 138 因未处理 `TypeError` 卡在连接或身份初始化。 |
| `extensions/chrome/test/worker.test.mjs`、`extensions/chrome/test/crypto-channel.test.mjs` | 增加缺失 `setAccessLevel` 时 worker、身份与配对初始化回归测试。 |
| `extensions/chrome/manifest.json` | Chrome 数值版本改为 `1.2.0.1`；`minimum_chrome_version` 保持为实际兼容下限 `111`。 |
| `installer/spec.json`、`tools/installer/spec.py` | 新增可读发布号 `release_version` 与派生 `chrome_version` 契约，强制 Flutter 基础版本、自定义序号、Chrome manifest 和安装器展示一致。 |
| `tools/chrome/package.py`、`tools/windows/package.py`、`tools/windows/keeva.iss.in`、`tools/windows/test_package.py`、`tools/linux/package.py`、`tools/linux/test_package.py` | 产物名和可见版本使用 `1.2.0-custom.1`；Windows 资源版本单独使用四段纯数字 `1.2.0.4`。 |
| `tools/tests/test_check_installer.py`、`tools/tests/test_check_chrome_package.py`、`tools/tests/test_check_windows_installer.py`、`tools/macos/test_package.py` | 固定自定义发布号、Chrome 数值版本和四段 Windows 版本契约，并拒绝基线或映射漂移。 |
| `.github/workflows/release.yml` | 发布校验改为比较 `spec.release_version` 与 `spec.chrome_version`，所有平台上传产物名使用自定义发布号。 |
| `website/index.html` | 当前发布徽标改为 `v1.2.0-custom.1`；历史更新内容保留原上游语义。 |
| `docs/CUSTOM_RELEASE_MAINTENANCE.zh-CN.md`、`CHANGELOG.md`、`README.md`、`README.zh-CN.md`、`docs/ARCHITECTURE.zh-CN.md` | 记录本次修复、版本策略、验证与合并流程，并从 README 和架构文档入口公开。 |

Chrome 140+ 的限制行为保持不变。Chrome 111–139 缺少新 API 时只是不执行受信任上下文限制，不改变消息协议、权限列表或填充流程。

## 版本策略与映射

自定义版本以官方语义化版本为基线，ASCII 发布号使用 `<upstream>-custom.<revision>`。`revision` 是只增不减的正整数；每次发布同时更新下表全部来源，并由 `tools/installer/spec.py` 在打包时交叉校验。

| 使用位置 | `1.2.0-custom.1` 的实际值 | 约束与来源 |
| --- | --- | --- |
| 可读发布号、产物名、Release 标签 | `1.2.0-custom.1` / `v1.2.0-custom.1` | `installer/spec.json` 的 `release_version`；用于压缩包、安装包、网站展示和发布标签。 |
| Flutter 与 Windows 应用/辅助程序资源 | `1.2.0+4` | `app/pubspec.yaml`；Windows 的 `FLUTTER_VERSION` 显示为 `1.2.0+4`。 |
| Chrome 扩展 manifest | `1.2.0.1` | `extensions/chrome/manifest.json`；Chrome 只接受 1–4 段纯数字。第三位 `1` 对应自定义序号。 |
| Windows 安装器版本资源 | `1.2.0.4` | Inno `VersionInfoVersion`；四段纯数字，第四段对应 Flutter build number。 |
| Windows 安装器展示版本 | `1.2.0-custom.1` | Inno `AppVersion` 与 `AppVerName`。 |
| Linux 包版本与文件名 | `1.2.0-custom.1` | 由共享安装器规范生成。 |
| macOS Bundle 字段 | `CFBundleShortVersionString=1.2.0`、`CFBundleVersion=4` | Apple 数值字段限制；产物文件名与 Release 标签使用可读发布号。 |

版本递增规则：

1. 日常自定义修订只递增 `-custom.N`，同时分配新的 Flutter build number，并更新 Chrome 第四段和 Windows 版本资源第四段。
2. 同步上游新发布后，以新的上游 `X.Y.Z` 为基线重新开始 `-custom.1`，不要再沿用旧上游版本号。
3. 不得复用已发布的自定义号；发现产物错误时递增 `custom.N`，不覆盖原产物或原标签。
4. 产物名不得只写 `1.2.0`，避免与官方发布混淆。
5. `CHANGELOG.md` 中的上游历史条目和回滚目录中的旧 `1.1.0` 标识保持原样。

## 已执行验证

以下命令在隔离工作树及隔离工具目录中执行。Python 依赖只用于现有打包脚本，不写入系统 Python。

| 检查 | 命令 | 结果 |
| --- | --- | --- |
| 安装器与打包契约 | `python -B -m unittest tools.tests.test_check_installer tools.tests.test_check_chrome_package tools.tests.test_check_windows_installer tools.tests.test_check_linux_installer` | 32/32 通过。 |
| 全量工具测试 | `python -B -m unittest discover -s tools/tests -p 'test_*.py'`，清理 `.tooling` 后执行 | 102 项通过，9 项仅限 macOS 的测试在 Windows 上跳过。 |
| Chrome 扩展完整 Node 测试 | 在 `extensions/chrome` 执行 `node --test test/*.test.mjs`，PATH 指向隔离 Rust 1.92.0 | 279/279 通过。 |
| Chrome 扩展打包 | `python -B tools/chrome/package.py --output-dir target/package/chrome` | 成功，生成 `Keeva-1.2.0-custom.1-chrome-extension.zip`，manifest 为 `1.2.0.1`。 |
| Chrome 138 真实浏览器 | 使用 `C:\Program Files\Google\Chrome\138.0.7204.184\chrome.exe` 新建临时 profile，加载新扩展包解压副本，经 DevTools Protocol 检查 Service Worker | Service Worker `worker.mjs` 正常，运行期 manifest 版本 `1.2.0.1`、最低版本 `111`、`setAccessLevel=undefined`、IndexedDB 可用。 |
| Flutter 窗口定向测试 | `flutter test test/window_chrome_safe_area_test.dart test/window_chrome_geometry_test.dart` | 23/23 通过。 |
| Windows 原生宿主测试 | 隔离 VS2022/CMake 配置 `app/windows/tests`，释放构建后执行 `ctest --test-dir .tooling/native-tests-build -C Release --output-on-failure` | 1/1 测试可执行目标通过，包含新增 DPI 回归测试。 |
| Windows Release 构建 | 使用 Flutter `3.52.0-0.2.pre` 与隔离 Rust `1.92.0` 执行 `flutter build windows --release` | 成功；`Keeva.exe` 与 Native Messaging Host 的资源版本均为 `1.2.0+4`。 |
| Windows 安装包生成 | `python -B tools/windows/package.py --arch x64 --bundle-dir app/build/windows/x64/runner/Release --output-dir target/package/windows/x64 --iscc .tooling/inno/ISCC.exe` | Inno Setup 6.7.4 构建成功，生成自定义版安装包。 |
| Windows 安装包契约 | `python -B tools/windows/test_package.py --staging-dir target/package/windows/x64/staging --output-dir target/package/windows/x64 --arch x64` | 通过，展示版本 `1.2.0-custom.1`，版本资源 `1.2.0.4`，校验清单覆盖唯一安装包。 |
| Windows 安装器单测 | `python -B tools/tests/test_check_windows_installer.py` | 10/10 通过。 |
| Chrome 打包单测 | `python -B tools/tests/test_check_chrome_package.py` | 6/6 通过。 |

真实界面链路在版本升级前已经使用同一功能源码完成验证：Chrome 138 临时 profile 验证 Service Worker、IndexedDB identity、缺失 `setAccessLevel` 容错和 Native Messaging `launch=ready`；默认 Chrome 与隔离 D 配置均完成真实配对。主窗和设置窗最大化、还原、最小化、重新打开、关闭及多轮切换均成功，应用保持同一 Keeva PID；应用事件日志自 `2026-12-24 17:56` 起没有新增 `Keeva.exe` 或 `flutter_windows.dll` 的 Application Error / Windows Error Reporting 事件。

本次 `1.2.0-custom.1` 只重建、验证程序版本与产物，没有安装或覆盖现有 Keeva。因此安装后的多引擎窗口、默认 Chrome 连接和事件日志仍需在取得安装授权且需求单号归档后对新产物再验一次。

## 产物与校验值

| 产物 | 绝对路径 | SHA-256 |
| --- | --- | --- |
| Windows 安装包 | `E:\Worktrees\keeva\_root\temp-worker-01a2\target\package\windows\x64\Keeva-1.2.0-custom.1-x64-setup.exe` | `f4f7eb6efd665a1f7e5868c96cbb6bb36ee983cee1ac70d5d5ac369094cc992c` |
| Chrome 扩展包 | `E:\Worktrees\keeva\_root\temp-worker-01a2\target\package\chrome\Keeva-1.2.0-custom.1-chrome-extension.zip` | `03b8a4beb3d7e1cf4d17fc16bf7d9f5b18c4d754e56c8b346c9d6a6dca11f6fc` |
| Release `Keeva.exe` | `E:\Worktrees\keeva\_root\temp-worker-01a2\app\build\windows\x64\runner\Release\Keeva.exe` | `4b698d56a2c93b8d4dc97c9c39473cd9cb4ef9838547ab4e9c919fec00b77aa2` |
| Release Native Messaging Host | `E:\Worktrees\keeva\_root\temp-worker-01a2\app\build\windows\x64\runner\Release\KeevaNativeMessagingHost.exe` | `5f1f6a2fd6fc4388d435b559d7977bc5e7ccca704ff7719580e9916cc7e6f4b7` |
| Release Flutter 引擎 | `E:\Worktrees\keeva\_root\temp-worker-01a2\app\build\windows\x64\runner\Release\flutter_windows.dll` | `c19faed6be77e28937359df8548b8d4fe45487bccfe3159d97e3e2bb1b9a41ef` |
| Release Rust facade | `E:\Worktrees\keeva\_root\temp-worker-01a2\app\build\windows\x64\runner\Release\keeva_facade.dll` | `ad777ca8df6f8ace977b26d3357a43662d6eb30c3d850889b4d9cdf9940a13c9` |

两个交付包均附带同目录 `SHA256SUMS.txt`。Windows 安装包文件资源版本为 `1.2.0.4`，ProductVersion 为 `1.2.0-custom.1`，Authenticode 状态为 `NotSigned`；未擅自使用测试自签名证书。

## 当前运行状态、边界与回滚

截至本轮收尾，本机仍运行首次验收安装的历史测试版本，未替换为 `1.2.0-custom.1`：

- Keeva 进程：PID `60364`，路径 `C:\Users\xiangqi\AppData\Local\Programs\Keeva\Keeva.exe`，二进制版本 `1.1.0+3`，SHA-256 `6f0fb27260836c958f94ee9d27bb97af577811f934bf97365bbd6708e99c8c7`。
- Native Messaging Host：历史已连接进程 PID `62924` 与 PID `63344`，均从该安装目录运行。
- 默认 Chrome 与隔离 D 配置加载的是旧 `extension-install\Keeva-1.1.0-chrome-extension`；本轮真实 Chrome 138 检查使用独立临时 profile，没有替换默认 Chrome 扩展或修改账号会话。
- 首次验收完成默认 Chrome 真实配对，但为保留现有会话未整体退出并重启默认 Chrome；D 隔离配置已做完整退出重开验证，默认配置的持久化由 `Secure Preferences` 落盘确认。
- Keeva 启用 `WDA_EXCLUDEFROMCAPTURE`，不能直接抓取窗口像素；窗口验收依据 UI Automation、坐标日志、原生回归测试、事件日志及标题栏栅格图。
- 默认 Chrome 中曾将 Keeva 固定到工具栏以便打开弹窗验收；未更改账号会话、密码或浏览器资料。
- `.tooling\vs2022` 约 3.35 GiB，ACL 为 `Administrators`/`System` 完全控制，当前中等完整性令牌仅只读；未弹 UAC，需管理员权限单独回收。
- `wtm.ps1` 因该临时克隆与原仓库目录相互独立而无法登记为受管工作树；本轮沿用既有已批准目录，构建工具全部放在 `.tooling`，未写原工程。

回滚与证据目录：

| 路径 | 内容 |
| --- | --- |
| `rollback\pre-install-20261224-171044` | 首次安装前旧程序、用户数据快照、旧扩展副本、Native Messaging/卸载/URI 注册表导出和 `baseline.json`。 |
| `rollback\package-before-titlebar-fix-20261224-1755` | 标题栏修复前的历史安装包。 |
| `rollback\package-before-version-bump-20261224\x64` | 版本升级前最后一份自定义测试安装包及校验清单。 |
| `rollback\extension-before-version-bump-20261224` | 版本升级前的旧扩展压缩包与校验清单。 |
| `rollback\verification-evidence\final-state.json` | 首次验收时的安装哈希、Chrome 配置、Native Messaging 进程、用户数据对比及清理记录。 |
| `rollback\verification-evidence\windows-titlebar-controls.png`、`chrome-profile-d-extension.png` | 标题栏控制按钮渲染与 Chrome 扩展验收截图证据。 |

回滚时先退出待回滚的 Keeva 与新扩展，再按 `baseline.json` 和注册表导出恢复旧程序、旧扩展及注册信息。用户密码库、缓存、身份信封和窗口边界记录属于现有数据，不能仅因回滚程序而删除；恢复前先另行快照当前数据。

## 后续维护与合并官方更新

### 在个人 fork 保留自定义提交

本轮禁止创建 fork 和推送。后续经用户授权创建个人 fork 后，建议使用两条远端和长期分支：

```sh
# upstream：官方仓库；origin：个人 fork 地址，由用户提供
git remote add upstream https://github.com/iamdennisme/keeva.git
git switch -c custom/windows-chrome
git push -u origin custom/windows-chrome
```

每个自定义发布使用独立提交，提交说明写明上游基线、自定义序号和验证范围；发布标签使用 `v1.2.0-custom.1`、`v1.2.0-custom.2`。禁止向 `upstream` 推送，也不要把自定义版本混入上游默认分支。

### 同步官方 `main`

1. 先同步远端引用与标签，并给当前状态留恢复点：

   ```sh
   git fetch upstream --tags --prune
   git switch custom/windows-chrome
   git branch backup/pre-official-sync-<日期>
   ```

2. 先检查官方更新范围及与热点文件的交集：

   ```sh
   git log --oneline --decorate <旧基线>..upstream/main
   git diff --stat <旧基线>..upstream/main
   git diff <旧基线>..upstream/main -- .flutter-version app/pubspec.yaml extensions/chrome app/windows tools installer .github/workflows/release.yml
   ```

3. 长期维护分支采用保留提交历史的合并，不压缩自定义提交：

   ```sh
   git merge --no-ff upstream/main
   ```

   若只需同步官方发布点，可合并对应官方标签。冲突只在该自定义分支解决；不要强推或改写已发布的 `v*-custom.*` 标签。

4. 冲突解决后先按“版本策略与映射”更新下一版 `custom.N` 和四个数值字段，再执行完整重验。只有所有检查通过并取得新需求单号后，才按 `cass-code-archive` 流程归档和向个人 fork 推送。

### 冲突热点

- `.flutter-version`：确认新 Flutter 仍包含 ANGLE `41c0f6c4` 或官方已修复对应问题，避免误降级。
- `.github/workflows/release.yml`、`installer/spec.json`、`tools/installer/spec.py`：保留自定义版本映射与官方新平台/签名步骤。
- `app/pubspec.yaml`、`extensions/chrome/manifest.json`、各平台打包脚本与测试：同步可读发布号和数值映射，避免产物回退为上游裸版本名。
- `extensions/chrome/worker.mjs`、`crypto/channel.mjs`：若官方新增 `setAccessLevel` 调用或提高最低 Chrome 版本，先确认真实兼容范围再决定是否移除能力检测。
- `app/windows/runner/win32_window.cpp`、`app/windows/tests/windows_host_test.cpp`：保留 DPI 重发逻辑，确认官方未引入重复坐标换算。
- `README*`、`docs/`、`website/`：区分当前自定义发布号与上游历史说明。

### 发布前重验清单

- [ ] `python -B -m unittest` 覆盖安装器、Chrome、Windows、Linux 打包契约，全部通过。
- [ ] Chrome 扩展完整 Node 测试通过，并分别验证 Chrome 138 真实临时 profile 和 Chrome 140+ 的 `TRUSTED_CONTEXTS` 行为。
- [ ] 扩展包 manifest 版本、ZIP 文件名、`SHA256SUMS.txt` 与发布号映射一致。
- [ ] Windows Release 使用锁定 Flutter 构建成功，程序资源版本与映射一致。
- [ ] Windows 原生宿主测试与 Flutter 窗口定向测试通过。
- [ ] Windows 安装包生成成功，`test_package.py` 通过，安装器展示版本和四段文件版本正确。
- [ ] 在获批的备份与停启流程后真实安装，验证主窗/设置窗打开、切换、多轮开关、最小化、最大化、关闭及托盘恢复。
- [ ] 检查 Application 事件日志，无新增 `Keeva.exe` / `flutter_windows.dll` `0xC0000005` 或 Windows Error Reporting 记录。
- [ ] Chrome 138 临时 profile 验证 Service Worker、IndexedDB identity、缺失 API 容错和 Native Messaging `launch=ready`；真实默认配置验证配对与弹窗不卡在“正在连接”。
- [ ] 核对安装目录、Release bundle、安装包、扩展包 SHA-256，记录实际安装路径与运行 PID。
- [ ] 清理 `.tooling` 中可再生的下载、SDK、pub/cargo 缓存与临时脚本；保留源码、交付产物、`rollback` 证据和用户数据。

## 提交与清理边界

`extension-install/` 是当前默认 Chrome 实际加载的未打包目录，`rollback/` 是回退与验收证据，二者均为未跟踪目录，禁止加入提交；`.tooling/` 是可再生工具目录，禁止加入提交。本轮结束后已移除 `.tooling` 中的 Flutter、Rust、Inno、pub/cargo 缓存、临时 Chrome profile 和脚本，仅保留 ACL 受限的 `.tooling/vs2022`；`target/` 仅保留 `package/` 新交付产物，`app/build/` 仅保留 `windows/x64/runner/Release/` 可运行 bundle。开始提交前必须检查 `git status` 与 `git diff --cached --name-status`，只暂存真实源码、文档、版本与测试变更，保留现有 `rollback/` 证据到提交、推送和用户最终收尾约定完成之后。
