# 远端来源人工验收交接

状态：已接通（待人工验收）。
七个实现切片已完成。
切片 7 的提交为 `04190cb9`。
本交接记录切片 8 的验收条件。
macOS Release 与 Android Debug 构建通过。
真实运行验收尚未执行。

实施契约见[远端来源设计](../docs/features/remote-sources.md)。
分层边界见[架构边界](../docs/architecture.md)。
门禁入口见[测试规则](../docs/testing.md#4-门禁)。
原设计与代码入口见[接入交接](remote-sources-dropbox-webdav.md)。

## 1. 安全边界

> [!CAUTION]
> 只使用合成密码库与合成凭据。
> 只向隔离的合成目录写入。
> 禁止读取或覆盖真实密码库。

1. 建立专用服务端测试目录。
2. 上传合成密码库副本。
3. 将合成密钥文件留在本机。
4. 保留未修改的合成原件。
5. 记录服务端与客户端版本。

> [!WARNING]
> 安装、覆盖正式应用须先获许可。
> 启动应用抢焦点须先获许可。
> 本交接不授权修改系统信任设置。

- D1：共享 Rust 执行 HTTP 传输。
- HTTP 头与正文不跨越 Dart。
- Dart 只转发不透明任务 token。
- D2：缓存只存 KDBX 密文。
- 缓存会话禁止全部密码库写入。
- D3：只允许 HTTPS 网络请求。
- 局域网与重定向也禁止 HTTP。
- D4：密钥文件只用本机文件。
- Rust 判定 epoch/generation 撤销。
- 平台与 UI 不比较 token。

连接超时为 10 秒。
非写入请求总预算为 30 秒。
浏览、下载与 OAuth 使用该预算。
写入请求总预算为 120 秒。
`PUT` 与上传使用该预算。
整次预算包含重定向与正文读取。
传输层总预算上限为 120 秒。

项目自有秘密缓冲区用 `Zeroizing`。
`Zeroizing` 在释放时清零内存。
第三方库副本不保证清零。
TLS 与系统副本不保证清零。
实现说明见[http.rs](../crates/keelune_facade/src/http.rs)。

## 2. 本地样本与产物

所有样本均为合成数据。
样本与构建产物不提交。
密钥文件只复制到本机测试目录。
密钥文件复制合成 KDBX 4.1 的密文字节。
KDBX 4.0 样本将它用作任意字节密钥文件。
该构造只用于合成测试。
它不是产品密钥生成方案。

| 样本 | 格式 | 解锁输入 | 用途 |
| --- | --- | --- | --- |
| [remote-password-v41.kdbx](../target/manual-acceptance/remote-password-v41.kdbx) | KDBX 4.1 | 合成密码 `synthetic-fixture-only` | 密码解锁、保存与互操作 |
| [remote-compound-v40.kdbx](../target/manual-acceptance/remote-compound-v40.kdbx) | KDBX 4.0 | 同一合成密码。加本机合成密钥文件。 | 复合凭据、保存与互操作 |
| [synthetic-keyfile.key](../target/manual-acceptance/synthetic-keyfile.key) | 合成 KDBX 4.1 密文字节副本 | 与 KDBX 4.0 样本组合 | 本机文件授权与离线缓存 |

| 本地产物 | 位置 | 最新状态 |
| --- | --- | --- |
| macOS Release | [Keelune Next.app](../app/build/macos/Build/Products/Release/Keelune%20Next.app) | 最新构建通过。Flutter 报告大小为 46.9 MB。 |
| Android Debug APK | [app-debug.apk](../app/build/app/outputs/flutter-apk/app-debug.apk) | 最新构建通过。两 ABI 的 LOAD 对齐为 `0x4000`。 |
| 构建日志目录 | [release-logs](../target/release-logs/) | 本轮四个构建日志已保留。日志不提交。 |
| 远端评审 PNG | [remote_shots](../target/remote_shots/) | 528 张。无窗口渲染。 |

本轮 `make build-rust` 退出码为 0。
本轮 `flutter build macos --release` 退出码为 0。
构建未报告签名失败。
`xcodebuild` 报告 Any Mac 占位目标警告。
该构建不证明正式签名或公证可用。
Slice 6 的 Debug 构建另作历史记录。
APK 构建不表示真机验收通过。
本交接不记录已安装或已启动。

| 本轮构建日志 | 内容 |
| --- | --- |
| [macos-rust-release.stdout.log](../target/release-logs/macos-rust-release.stdout.log) | Rust 构建标准输出 |
| [macos-rust-release.stderr.log](../target/release-logs/macos-rust-release.stderr.log) | Rust 构建标准错误 |
| [macos-flutter-release.stdout.log](../target/release-logs/macos-flutter-release.stdout.log) | macOS Release 构建标准输出 |
| [macos-flutter-release.stderr.log](../target/release-logs/macos-flutter-release.stderr.log) | macOS Release 构建标准错误 |

## 3. Dropbox 应用级配置（设置 → 远端存储）

App Key 是公开 `client_id`。
它不是客户端秘密。
应用不再读取编译时变量 `KEELUNE_DROPBOX_CLIENT_ID`。
用户在「设置 → 远端存储」中手动开启并保存自己的 App Key。
未开启或未保存 App Key 时，产品内全部 Dropbox 入口保持隐藏。

1. 在 Dropbox 应用后台建立专用测试应用（`App folder` 或 `Full Dropbox` 均可）。
2. 打开 Keelune「设置 → 远端存储」，打开「开启 Dropbox 支持」。
3. 复制只读回调地址 `keelune://auth/dropbox`，添加到 Dropbox 应用后台的 Redirect URIs。
4. 授予所需文件读写权限。
5. 将 Dropbox App Key 填入表单并点击「保存并开启」。
6. 不要向应用放入 `client_secret`。
7. 缺少可用测试应用时停止 Dropbox 验收。

## 4. 已有自动检查记录

以下保留已执行的自动检查记录。
最新切片 8 门禁已记录。
自动检查与人工验收分别记录。

| 检查 | 已有结果 | 边界与缺口 |
| --- | --- | --- |
| 最新 `make check` | 退出码 0。检查 52 个 UI 文件。`flutter analyze` 通过。 | 不证明真实 UI 交互可用。 |
| 最新 `make test` | Rust 553 通过。Flutter 728 通过。 | 不证明原生授权与证书正确。 |
| 远端 Flutter 测试 | 20 通过。`test` 1 个。`testWidgets` 19 个。 | 使用 `RustLib.initMock`。不是真实远端链路。 |
| 远端评审截图 | 144/144 通过。生成 528 张 PNG。 | 规划模型检查 12 张。另复查 4 张。 |
| 全量 `make shots` | 264 通过。13 个既有截图 fixture 失败。 | 未证明修复前基线。全量未通过。 |
| Slice 6 `make test-swift` | 64 个。60 通过。4 失败。新授权测试 5/5 通过。 | `SecureStore` 返回 `OSStatus -25308`。 |
| 最新 `make test-android` | 54 通过。失败 0。跳过 0。 | JVM 合约单测。不是真机授权。 |
| 最新 `make test-extension` | WASM 单测 1 个通过。Node 120 个通过。Rust 互操作 2 个通过。 | 扩展互操作不等于 KeePassXC 验收。编译有 1 条未用导入警告。 |
| Slice 6 Debug 构建 | macOS Debug 与 APK 通过。 | 不替代最新构建结果。 |

扩展互操作编译警告为未用 `FakeHttp` 导入。
该检查不能称为全无警告。

全量截图失败来自三个 fixture：

- 设置导航使用失效键。
- `credential_strength` 缺少安全输入 mock。
- 工作区提示使用失效键。

> [!IMPORTANT]
> 按正常方式解锁 macOS 后重跑 Swift。
> 不绕过系统钥匙串访问限制。

运行 `make test-swift`。
记录发现、通过、失败与跳过数。
保留原生测试结果路径。

远端 GUI 集成测试尚未添加。
计划路径为 `app/integration_test/remote_sources_test.dart`。
本轮未运行远端真实 GUI 流程。
现有 `make test-ui` 用例不证明远端通过。

## 5. 自动检查与人工验收的边界

边界依据见[开发约定](../AGENTS.md#检查通过不代表什么)。

| 已通过的检查 | 不能据此声称 | 还需执行 |
| --- | --- | --- |
| `make test` | 真实平台、系统面板与安全存储正确 | 原生测试与隔离运行验收 |
| 平台清单一致性测试 | 平台无业务判断。所有动态分发已登记。 | 沿完整调用链审查 |
| `make build-macos` | Release、签名与真实窗口正确 | 本地 Release 与人工验收 |
| `flutter analyze` | UI 符合统一 H5。交互可用。 | 截图对照与真实窗口验收 |
| 远端评审 PNG | 正式入口与真实服务器可用 | 真实网络与授权验收 |
| Android Debug APK | Android 14+ 真机流程通过 | 真机安装授权与运行验收 |

## 6. WebDAV 人工验收

在 macOS 与 Android 分别执行。
只使用受控服务器和合成目录。
强 `ETag` 是明确的内容版本标签。
`If-Match` 要求版本仍一致。

| 场景 | 操作 | 通过条件 | 当前结果 |
| --- | --- | --- | --- |
| 有效 TLS | 添加有效 HTTPS 连接。 | 系统证书校验通过。连接后自动列出根目录 `/`。 | 待执行 |
| 条件新建 | 在远端空目录或新建页选择 WebDAV 位置新建库。 | `PUT` 携带 `If-None-Match: *`，不覆盖同名文件，读回验证通过。 | 待执行 |
| 失效 TLS | 连接过期或错主机名证书。 | 请求停止。不提供忽略证书入口。 | 待执行 |
| HTTP | 输入明文 HTTP 地址。 | Rust 拒绝连接。 | 待执行 |
| 局域网 HTTP | 输入局域网 HTTP 地址。 | Rust 同样拒绝连接。 | 待执行 |
| 重定向降级 | 让受控 GET 跳转至 HTTP。 | 请求停止。不跟随降级。 | 待执行 |
| 跨源重定向 | 让受控 GET 跳转至另一 HTTPS 源。 | 目标未收到原 `Authorization`。 | 待执行 |
| 浏览与下载 | 浏览合成目录并选库。 | 只列出允许范围。下载保持有界。 | 待执行 |
| 密码解锁 | 解锁 KDBX 4.1 样本。 | Rust 认证解锁。 | 待执行 |
| 复合凭据 | 选本机密钥并解锁 4.0。 | 密钥不经 HTTP 发送。 | 待执行 |
| 条件保存 | 修改合成条目并保存。 | `PUT` 携带强 `If-Match`。读回通过。 | 待执行 |
| 并发冲突 | 用独立客户端先修改远端。 | `412` 拒绝覆盖。草稿保留。 | 待执行 |
| 弱或缺失 ETag | 打开弱标签或无标签样本。 | 来源只读。所有写入口不可用。 | 待执行 |
| 离线缓存 | 在线解锁后断开测试网络。 | 可只读打开有效密文缓存。 | 待执行 |
| 缓存复合凭据 | 离线选同一本机密钥。 | 解锁成功。全部写入被阻断。 | 待执行 |
| 重新授权 | 更新原连接的合成凭据。 | 保留连接标识。自动重查所选来源。 | 待执行 |
| 重启保留 | 重启隔离应用。 | 连接凭据未被清理。 | 待执行 |

> [!WARNING]
> 跨源检查只用受控测试服务器。
> 服务器只记录头是否存在。
> 不记录头值、凭据或密文正文。

恢复网络后重新读取远端来源。
缓存不能自动转成可写来源。
条件保存失效的服务器保持只读。
不得用无条件 `PUT` 代替条件保存。

## 7. Dropbox 人工验收

先完成第 3 节外部配置。
PKCE 是代码交换证明密钥。
两宿主共用 Rust 授权规则。
平台只交回回调、取消或失败。

| 场景 | 操作 | 通过条件 | 当前结果 |
| --- | --- | --- | --- |
| 设置门控与关闭保护 | 在「设置 → 远端存储」关闭、保存 App Key、解锁 Dropbox 库后尝试关闭。 | 关闭时隐藏全部 Dropbox 入口；已解锁 Dropbox 库时禁止关闭开关。 | 待执行 |
| macOS 授权 | 在 macOS 发起测试授权。 | 系统网页授权完成。凭据持久化后自动列出根目录 `/` 并去重显示 `Dropbox`。 | 待执行 |
| 条件新建 | 在空目录「在此新建密码库」或新建页选 Dropbox 位置创建库。 | `POST /2/files/upload` 携带 `mode: add`、`autorename: false`、`strict_conflict: true`；读回验证通过；密钥文件仅存于本机。 | 待执行 |
| Android 授权 | 在 Android 发起测试授权。 | Custom Tabs 回调返回原宿主。Rust 校验通过。 | 待执行 |
| 取消 | 取消系统授权界面。 | 不创建连接。不伪造授权成功。 | 待执行 |
| 回调错配 | 在受控测试中返回错误回调。 | 协议、目标或 `state` 错配均被拒绝。 | 待执行 |
| 分页 | 浏览多页合成目录。 | 游标分页完整。UI 不拼装协议。 | 待执行 |
| 下载与解锁 | 下载两种合成样本。 | 密码与本机密钥链路都可用。 | 待执行 |
| 条件上传 | 修改合成条目并保存。 | 使用 `update(rev)`。禁止自动改名。 | 待执行 |
| 严格冲突 | 用独立客户端先修改远端。 | `strict_conflict: true`。类型化 `409` 阻止覆盖。 | 待执行 |
| 首次 401 | 使测试授权到期。 | 只刷新一次。先持久化，再单次重试。 | 待执行 |
| 刷新保存失败 | 在受控合约环境拒绝存储。 | 不用临时令牌重试。 | 待执行 |
| 再次 401 | 让重试再次返回 401。 | 不继续刷新循环。进入重新授权状态。 | 待执行 |
| 同账户重新授权 | 重新授权原测试账户。 | 保留连接标识。自动重查所选来源。 | 待执行 |
| 错账户重新授权 | 选择另一专用测试账户。 | 拒绝替换原连接。保留原账户范围。 | 待执行 |
| 离线缓存 | 在线解锁后断开测试网络。 | 可只读打开缓存。不建立写队列。 | 待执行 |

回调错配须有受控测试条件。
不要伪造正式账户的回调。
存储失败使用已有合约测试接缝。
不要修改系统钥匙串设置来造故障。
真实授权仍需两平台分别验收。

## 8. 互操作与故障恢复

> [!CAUTION]
> 并发与断连测试可能损坏远端样本。
> 只测试专用合成目录中的副本。
> 保留本机合成原件用于恢复。

KeePassXC 是独立 KDBX 客户端。
`OutcomeUncertain` 表示写入结果未知。
`PostUncertainCheck` 表示写后事实核对。
核对前不能直接重传候选。

| 场景 | 操作 | 通过条件 | 当前结果 |
| --- | --- | --- | --- |
| 远端新建库互操作 | 用 KeePassXC 打开 Keelune 在 WebDAV 与 Dropbox 新建的密码库。 | 可用主密码（及本机密钥文件）解锁，格式为 KDBX 4.1。 | 待执行 |
| KDBX 4.1 互操作 | 用 KeePassXC 打开保存结果。 | 可解锁。合成修改与附件保留。 | 待执行 |
| KDBX 4.0 互操作 | 用 KeePassXC 加本机密钥打开。 | 可解锁。复合凭据未被改变。 | 待执行 |
| 反向互操作 | 在 KeePassXC 修改合成副本。 | Keelune 重新读取并解锁成功。 | 待执行 |
| 两客户端并发 | 在核对与上传之间外改。 | 条件写入拒绝覆盖。草稿保留。 | 待执行 |
| 上传中断 | 由受控服务器中断写入。 | 进入 `OutcomeUncertain`。不直接重传。 | 待执行 |
| 超时或 5xx | 让受控写入超时或返回 5xx。 | 先执行 `PostUncertainCheck`。 | 待执行 |
| 读回等于候选 | 保留完整候选并恢复读取。 | 认证读回后确认保存。 | 待执行 |
| 读回等于原件 | 保留原件并恢复读取。 | 确认未写入。允许明确恢复动作。 | 待执行 |
| 截断或异内容 | 让受控样本留下非候选内容。 | 不宣告保存成功。保留冲突或损坏事实。 | 待执行 |
| 读回仍失败 | 继续拒绝测试读取。 | 保留不确定状态。不重传。 | 待执行 |
| 锁定、切库与退出 | 在请求期间执行对应动作。 | Rust 撤销迟到结果。不发布旧会话成功。 | 待执行 |
| 日志边界 | 检查测试日志的字段分类。 | 无地址、头值、令牌、正文或解密投影。 | 待执行 |

强 ETag 不证明服务端原子写入。
读回验证不能恢复已覆盖的外部修改。
服务端忽略条件头时不得开放写入。
人工验收不得替代服务器能力核对。

## 9. 结果记录与交付条件

在对应场景填入实际结果。
每项记录平台与受测构建。
每项记录服务端或 KeePassXC 版本。
失败项记录首个被违反的契约。
只记录白名单错误分类和数字码。
不要粘贴凭据或原始 HTTP 数据。

| 最新执行项 | 实际结果 |
| --- | --- |
| 远端存储扩展 `make check` | 退出码 0。检查 53 个 UI 文件。Rust clippy/fmt 与 Flutter analyze 通过。 |
| 远端存储扩展 `make test` | Rust 585 通过（0 失败）。Flutter 740 通过（0 失败）。 |
| 远端存储扩展评审截图 | `remote_sources_shots_test.dart` 148/148 通过，已目视复查桌面与手机关键 PNG。 |
| 远端存储扩展 `make build-macos` | 退出码 0（Debug `Keelune Next.app`）。未启动应用、未覆盖正式安装。 |
| 真实窗口与系统授权（含设置 App Key） | 未执行 |
| 真实服务器条件新建与条件保存 | 未执行 |
| KeePassXC 4.0 / 4.1 互操作（含远端新建库） | 未执行 |
| 并发与故障恢复 | 未执行 |

只有实际执行通过的项才能标为通过。
未执行项继续标为待人工验收。
所有必需人工项通过后才标为已验收。
