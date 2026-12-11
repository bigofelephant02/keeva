# Dropbox 与 WebDAV 远端来源设计

本文定义远端密码库来源的现行跨层契约。远端来源是在线直连读写的文件位置，配合本机只读密文缓存，不是后台同步、离线写队列或自动合并系统。分层原则见[架构边界](../architecture.md)，产品范围见[产品清单](../product.md)，界面规范见[UI 标准](../ui.md)，门禁见[测试规则](../testing.md)，真机与服务端验证清单见[远端来源人工验收交接](../../handoff/remote-sources-manual-acceptance.md)。

## 1. 核心决定与范围

| 编号 | 现行契约 |
| --- | --- |
| D1 | 共享 Rust 执行 HTTP 传输，使用操作系统信任根校验证书链。 |
| D2 | 在线直连读写加本机只读密文缓存（`OfflineCache`），禁止任何离线写入或待提交草稿队列。 |
| D3 | 所有远端请求（含局域网地址与每一跳重定向）强制 `https`，无明文放行开关；仅系统网页授权回调允许已注册的自定义协议 `keelune://auth/dropbox`。 |
| D4 | 密钥文件只允许本机文件引用，禁止远端浏览、下载或通过 HTTP 传输密钥文件字节。 |

当前接入 WebDAV 与 Dropbox 两类远端来源，同一连接可访问多个 `.kdbx` 密码库，同时仍只允许一个活动密码库，最近列表上限保持 5 条。

## 2. 分层、共享 HTTP 执行链与安全预算

| 层 | 负责 | 禁止项 |
| --- | --- | --- |
| `keelune_core` | 连接与来源模型、PKCE 与令牌刷新、目录解析、HTTPS/重定向/预算校验、HTTP 任务所有权、条件新建与条件保存、`OutcomeUncertain` 读回核对、只读缓存与 `epoch/generation` 撤销。 | 套接字 I/O、系统授权界面、FRB 类型、平台 `cfg`。 |
| `keelune_facade` | FRB 视图转换，以及基于 `ureq` + `rustls` + `rustls-platform-verifier`（无 `tokio`）的单跳传输适配器 [http.rs](../../crates/keelune_facade/src/http.rs)。 | 自动重定向、重试、令牌刷新、协议分支或保存成败判定。 |
| `keelune_platform` | 32 项操作系统原子能力与回执契约（仅含 `openWebAuth`，不含 HTTP）。 | 定义 `HttpRequest` / `HttpResponse` 或持有连接状态。 |
| macOS / Android | 执行 `openWebAuth(authUrl, callbackScheme)`（macOS `ASWebAuthenticationSession`、Android Custom Tabs），装配系统证书校验器，提供本机安全存储与文件访问。 | 解析 OAuth 回调参数、比较 `state`/epoch、使用 `session` 命名或新增原生 HTTP 通道。 |
| Flutter | 导航、焦点、忙碌态、未提交表单输入、转发不透明 `RunHttpTask` 并入队 `ReplyView`。 | 接触请求 URL/头/密文正文、拼装协议请求、按异常文本推导恢复动作。 |

### 2.1 不透明 HTTP 任务执行链

`Authorization` 头、OAuth 载荷与 KDBX 密文全程留在 Core，不跨越 Dart FFI：

1. Core 注册 `HttpRequest` 与执行许可，向 Facade 输出不透明任务元数据 `EffectView::RunHttpTask { token, mutating }`。
2. 写请求（`mutating == true`）由 Dart 先同步调用 `claim_effect(token)` 单次领取写入许可；已锁定、切库、撤销或重复领取的任务直接放弃，绝不发出网络写入。
3. Dart 在后台工作线程调用 `run_http_task(token, now_ms)`（参见 [session.rs](../../crates/keelune_facade/src/api/session.rs)）；传输等待期间不持有 Core 状态锁。
4. Facade 执行单跳请求并返回状态码、白名单响应头与有界正文流（有效重定向不读取正文，非白名单头的非 UTF-8 字节不影响请求），同时区分发送前失败与发送后失败。
5. Core 完成重定向校验、有界读取与协议状态转换，直接向 Dart 返回业务 `ReplyView` 入队（不再二次调用 `report_effect`）。

### 2.2 传输安全、资源预算与脱敏日志

- **TLS 与重定向**：最低 TLS 1.2，由系统校验器校验主机名与证书链，不提供忽略证书错误开关，禁止 URL 内嵌账号密码。非写请求最多跟随 5 次 HTTPS 重定向，跨源重定向自动剥离 `Authorization` 且不恢复；写请求不自动重传、不跟随重定向。
- **编码与预算**：请求固定携带 `Accept-Encoding: identity` 并关闭传输层自动解压。

| 资源项 | 硬上限 |
| --- | --- |
| 密码库密文正文 / 单缓存文件 | 32 MiB（复用 `MAX_DATABASE_BYTES`，同时校验 `Content-Length` 与流式累计字节） |
| 目录、OAuth 响应、连接目录与缓存索引 | 4 MiB（解析前截断拒绝） |
| 超时预算（整次含重定向与流读取） | 连接 10 秒；浏览、下载与 OAuth 非写请求 30 秒；条件新建与条件保存写请求 120 秒 |
| 敏感内存清零 | 项目自有请求、响应与凭据缓冲区使用 `Zeroizing`（释放时清零；`ureq`、TLS 与系统内部副本不作清零承诺） |

- **日志与 `Debug` 边界**：所有敏感请求、响应、凭据与回执类型手写脱敏 `Debug`。诊断日志仅记录 `SystemErrorDomain::Http` / `SystemErrorDomain::Tls` 与整数码，严禁写入 URL、路径、请求/响应头、授权码、PKCE 材料、令牌或正文，详见[诊断日志设计](diagnostic-logging.md)。

## 3. 连接目录、来源模型与文件身份

### 3.1 连接目录与安全存储（Fail-Closed）

Core 在 `app_data_dir/connections-v1.json`（权限 `0600`，Android 位于 `noBackupFilesDir`）原子维护设备级连接元数据（`connection_id`、`kind`、`display_name`、规范化 WebDAV HTTPS 基址或已确认 Dropbox `account_id`、`keychain_account`）。

- 密码、刷新令牌与访问令牌严禁写入 JSON，统一以 `KeychainPolicy::WhenUnlockedThisDeviceOnly` 存入系统安全存储。
- 新增连接遵循「先写安全存储凭据，再原子提交目录」；目录提交失败时回滚新凭据。删除连接仅清理本机目录项、该连接凭据与关联缓存，绝不删除远端密码库。
- 连接目录采取 fail-closed 策略：文件损坏、版本未知或 ID 冲突时禁止把它视为空目录，且禁止授权孤儿清理。`finish_sweep` 的安全存储保留集覆盖有效连接凭据、在途授权/新建凭据、快速解锁材料与自动填充身份。

### 3.2 `VaultSource` 与稳定身份分离

`RecentVault` 使用 `VaultSource` 表达来源（旧 `access-v2.json` 缺失 `source` 时无损迁移为 `Local`）：

| 来源变体 | `FileIdentity`（稳定对象身份） | `remote_version`（可变内容版本） |
| --- | --- | --- |
| `Local { reference }` | 平台返回的系统文件身份 | 无 |
| `WebDav { connection_id, remote_path }` | `scope = "webdav:<connection_id>:<origin>"`，`value = <规范化路径>` | 强 `ETag` |
| `Dropbox { connection_id, file_id, path_display }` | `scope = "dropbox:<connection_id>"`，`value = <稳定 file_id>` | `rev` |

`FileIdentity` 与 `remote_version` 严格分离：`ETag`、`rev`、文件大小与修改时间不得进入 `FileIdentity`，避免正常远端修订触发 `DifferentFile`。Dropbox 文件重命名后仍沿用同一 `file_id`；WebDAV 改路径按新位置处理。远端条目不提供 `RevealRecent`，移除记录时仅归还本机 `key_file` 引用。

## 4. 统一入口、Dropbox App Key 配置与目录浏览

### 4.1 统一入口与连接管理

欢迎页与库选择器菜单统一使用「打开密码库」与「新建密码库」，不拆分独立的「打开远端密码库…」按钮，应用设置中亦不设独立的「远端存储」分类或启用开关。最近列表仅在库选择器内为远端行展示无底色胶囊的图标与 `WebDAV` / `Dropbox` 文字标记，本机行与解锁页标题下方不加来源标签。

统一的「打开密码库」面板整合「本机文件…」、已连接列表（行尾「⋯」提供「浏览密码库」「重新授权」「删除连接」）、添加 Dropbox / WebDAV 连接入口及「自定义 Dropbox App Key…」（实现见 [remote.rs](../../crates/keelune_facade/src/api/remote.rs)）。

### 4.2 Dropbox App Key（编译期内置默认与运行时自定义覆盖）

Dropbox OAuth 2.0 PKCE 使用公开 `client_id`（App Key），产品不要求也不存储 `client_secret`，`ConnectionRecord` 不保存 App Key。

- **优先级与回退**：编译期通过环境变量 `KEELUNE_DROPBOX_CLIENT_ID`（支持从根目录 `.env` 注入）提供内置默认 App Key，使 Dropbox 开箱可用。用户可在远端连接面板或「设置 → 高级 → 自定义 Dropbox App Key…」（`DropboxAppKeyDialog`）保存应用级自定义 App Key；自定义值非空时优先，点击「恢复默认」清除自定义值并回退内置默认。仅当内置与自定义均为空时返回 `DropboxNotConfigured`，界面隐藏已失效入口并引导配置自定义 App Key。
- **校验与活动库保护**：输入经 Rust `sanitize_dropbox_app_key` 去首尾空白并校验格式（非法返回 `InvalidAppKey` 并保留未提交输入）。当已有 Dropbox 密码库处于已解锁状态时，禁止修改或恢复默认（Rust 返回 `ActiveDropboxVault`，提示先锁定当前库）。
- **固定回调与权限范围**：Redirect URI 固定为 `keelune://auth/dropbox`（对话框只读展示并提供复制；使用自定义 App Key 的外部 Dropbox 应用须登记同一回调并授予文件读写权限，兼容 `App folder` 与 `Full Dropbox` 两种权限范围）。

### 4.3 根目录扫描、单选与空态新建

连接或授权成功后，Rust 自动对可访问根目录 `/` 执行一次非递归扫描，仅列出文件夹与 `.kdbx` 文件（不请求主密码，不越出连接与授权边界）；用户可主动进入子目录浏览。列表采用单选交互：单击 `.kdbx` 行即下载并做头部预检，通过后进入解锁表单，失败保留当前目录位置并提示原因。当前目录无 `.kdbx` 时显示「此目录没有密码库」及主按钮「在此新建密码库」，点击后自动预选当前连接与目录进入新建表单。

## 5. 协议细节、条件新建与条件保存合同

### 5.1 WebDAV 协议（[webdav.rs](../../crates/keelune_core/src/remote/webdav.rs)）

- **目录与下载**：`PROPFIND` 固定 `Depth: 1`，由 `quick-xml` 有界解析并拒绝 DTD 与外部实体；所有返回 `href` 均规范化并校验位于配置基址同源子路径下（拒绝 `..`、控制字符、反斜杠与跨源地址）。`GET` 下载校验强 `ETag` 语法；弱 `ETag`（`W/`）或缺失 `ETag` 的文件仅允许只读打开，严禁剥离 `W/` 伪造强标签或以大小/修改时间替代。

### 5.2 Dropbox 协议（[dropbox.rs](../../crates/keelune_core/src/remote/dropbox.rs)）

- **PKCE 授权与单次刷新**：Core 生成绑定当前 `epoch` 的 `state` 与私有 `code_verifier`（`code_verifier` 不传给平台），平台通过 `openWebAuth` 带回完整回调 URL 后由 Core 校验并换取令牌，先写入安全存储再发布连接。请求遇到 `401` 时，Core 使用 `refresh_token` 刷新（并发请求共享刷新状态），新令牌落盘安全存储成功后单次重试原请求；落盘失败不用临时令牌重试，二次 `401` 直接转入 `AuthExpired`。重新授权保留原 `connection_id`，且强制核对远端 `account_id` 与原账户一致。
- **目录与下载**：目录浏览调用 `/2/files/list_folder`（`recursive: false`）与有界游标 `/2/files/list_folder/continue`；下载调用 `/2/files/download`（按稳定 `file_id` 定址）并解析 `Dropbox-API-Result` 取得 `file_id` 与 `rev`。

### 5.3 远端条件新建与已有库条件保存

远端条件新建（`create_vault_validated` → [create/remote.rs](../../crates/keelune_core/src/session/create/remote.rs)）与已有库在线条件更新（「保存到来源」，`start_save` → [save.rs](../../crates/keelune_core/src/session/save.rs) / [readback.rs](../../crates/keelune_core/src/session/save/readback.rs)）均已全链落地，严禁退化为无条件覆盖写入：

| 流程 | WebDAV 条件请求 | Dropbox 条件请求 | 冲突与写后读回验证 |
| --- | --- | --- | --- |
| **远端条件新建** | `PUT` + `If-None-Match: *` | `POST /2/files/upload` + `mode: "add"`、`autorename: false`、`strict_conflict: true` | 若勾选生成密钥文件，先保存到本机（远端失败时不自动删除已保存的本机密钥文件并如实提示）。同名冲突返回 `AlreadyExists`，不覆盖、不改名。上传回执返回后，Core 重新下载远端新文件，核对 `FileIdentity`、`remote_version`、密文 SHA-256 并用主密码（及本机密钥文件）认证解密通过，才写入只读缓存与最近列表并发布 `Event::Created`。 |
| **已有库条件更新** | `PUT` + `If-Match: <强 ETag>` | `POST /2/files/upload` + `mode: {".tag": "update", "update": <rev>}`、`autorename: false`、`strict_conflict: true` | 写前先下载远端原件核对 `FileIdentity`、`remote_version` 与 SHA-256；领取单次写许可后提交候选密文。WebDAV `412` 与 Dropbox 类型化路径冲突 `409` 均映射为 `ExternalModification`（阻断覆盖并保留草稿）；不支持条件保存的服务端只读接入。上传成功后仍须重新下载并认证解密核对候选，通过后才刷新缓存与会话版本并报告保存成功。 |

**`OutcomeUncertain` 与 `PostUncertainCheck`**：条件写入遇到超时、发送后断连或 `5xx` 时记为结果不确定，严禁自动重传候选密文。Core 先执行 `PostUncertainCheck` 读回远端事实：读回等于候选密文则认证解密后确认写入成功；读回等于写前原件则确认未写入；读回为其他内容按外部冲突或损坏处理；读回仍失败则保持不确定状态。

> [!WARNING]
> 客户端强 `ETag` 与 `If-Match` 请求不证明目标 WebDAV 服务端具备 POSIX 原子替换能力；流式写入中断可能在服务端留下截断文件。目标服务端投入使用前须以合成密码库完成并发与中断恢复人工验收。

## 6. 只读密文缓存与本机密钥文件

- **缓存布局与原子发布**：缓存位于 `app_data_dir/remote-cache/`（目录权限 `0700`，Android 位于 `noBackupFilesDir`），密文文件名为 `<SHA256(vault_id)>.kdbx`，索引为 `remote-cache-v1.json`（文件权限均为 `0600`）。仅在在线认证打开或写后认证读回通过后，先写临时文件并刷盘，再原子替换密文并更新索引；校验不一致或损坏的缓存禁止打开。
- **`OfflineCache` 全入口只读阻断**：当在线打开遇到 `AuthExpired`（提供重新授权 + 有效缓存只读打开）或 `NetworkUnavailable`（提供重试 + 有效缓存只读打开）时，用户可显式进入 `OfflineCache` 会话。Rust 设置 `WriteRestriction::OfflineCache`，在草稿保存、结构变更、历史删除、库设置、主密码变更与附件修改等全部写入口强制拒绝写入；联网后必须重新读取远端来源，缓存会话不自动升级为可写会话。
- **本机密钥文件组合**：在线或离线解锁与保存均通过平台 `readFile` 读取本机不透明 `key_file` 引用，密钥字节绝不进入 HTTP 请求。

## 7. 分层测试与验收边界

| 验证层 | 覆盖风险 | 门禁命令 |
| --- | --- | --- |
| Core 假平台与 `FakeHttp` 流程 | HTTPS 防降级、跨源剥离凭据、正文预算、写许可单次领取与 `epoch` 撤销、`connections-v1.json` fail-closed、条件新建/条件更新冲突、`PostUncertainCheck` 与 `OfflineCache` 写阻断。 | `make test` |
| Facade 环回 HTTPS 传输 | `ureq` + `rustls` 单跳传输、重定向跳数、总超时预算、发送阶段错误划分。 | `make test` |
| 平台原子契约与原生单测 | `CAPABILITIES` 六处双向一致性、禁用词筛查、HTTP 非平台断言、Swift `WebAuthTests` 与 Kotlin `WebAuthTest` 回调/取消映射。 | `make test`、`make test-swift`、`make test-android` |
| Flutter 页面与评审截图 | `RustLib.initMock` 意图、恢复动作、App Key 弹窗与忙碌态测试；桌面/手机六套主题浅深色及高对比截图评审。 | `make test`、`make shots` |
| 真机、真实服务端与互操作 | macOS 系统信任链与 `ASWebAuthenticationSession`、Android 14+ Custom Tabs 与系统 `TrustManager`、真实 WebDAV/Dropbox 条件新建与条件保存、KeePassXC KDBX 4.0/4.1 互操作及断连恢复。 | 见[人工验收交接](../../handoff/remote-sources-manual-acceptance.md) |
