# Dropbox 与 WebDAV 来源设计

> [!IMPORTANT]
> 2026-12-10 的 HTTP 目标契约已确认。
> 第 2 节与第 8 节按新契约更新。
> 第 7 节保留原实施契约的历史记录。
> 本轮迁移仍须通过门禁，不据文档声称完成。

> 当前基线：已接通（待人工验收）。
> 用户已批准 D1–D4 与原详细计划。
> 七个实现切片已完成。
> 切片 8 的真实运行验收待执行。
> 第 7 节保留原实施契约。
> 第 10 节：已接通（待人工验收）。
> 真实服务器授权、远端新建与互操作待人工验收。

本文定义远端密码库来源。
远端来源是直接读写的文件位置。
它不是后台同步系统。
架构约束见[架构边界](../architecture.md)。
产品范围见[产品清单](../product.md)。
测试入口见[测试规则](../testing.md)。

## 1. 已确认决定与范围

| 决定 | 已确认内容 |
| --- | --- |
| D1 | 共享 Rust 执行网络传输。证书由操作系统校验。 |
| D2 | 在线直连加本机只读密文缓存。不做离线写入。 |
| D3 | 远端网络只允许 `https`。禁止所有 `http`。 |
| D4 | 密钥文件只允许本机文件。禁止远端密钥文件。 |

D3 同样适用于局域网地址。
D3 同样适用于每次重定向。
用户不能放行明文连接。
系统网页授权的回调不是网络请求。
回调可使用已登记的自定义协议。

第一期接入 WebDAV 与 Dropbox。
同一连接可包含多个密码库。
两种来源共用浏览界面。
本机文件入口继续保留。
连接管理与来源选择整合进「打开密码库」与远端连接界面，不设独立的「设置 → 远端存储」分类，见 [§10.5](#105-远端入口与连接管理)。
不做后台同步、离线写队列或自动合并。
不做远端密钥文件浏览。
不把远端来源接入系统文件引用。

> [!IMPORTANT]
> D1–D4 与详细计划已批准。
> 本文保留实施契约与验收条件。
> 代码接通不等于人工验收通过。
> 实际结果见[人工验收交接](../../handoff/remote-sources-manual-acceptance.md)。

## 2. 分层与模块接口

模块是有接口与实现的代码集合。
接口包含参数、顺序和错误语义。
接缝是可替换实现的位置。
适配器是在接缝处执行接口的实现。

远端来源模块隐藏协议流程。
调用方只提交业务意图。
Rust 输出状态、动作和效果指令。
新 UI 不拼装协议请求。
新平台不重写连接或保存流程。

| 层 | 负责 | 不负责 |
| --- | --- | --- |
| `keelune_core` | 连接、来源、浏览、授权状态。HTTP 类型、安全策略、任务所有权。目录解析、重试、版本核对。缓存、条件保存、读回、撤销。 | 网络套接字、系统认证界面。FRB 类型。 |
| `keelune_facade` | UI 唯一入口。FRB 转换。单跳 Rust HTTP 网络适配器。返回原始响应头和有界流。 | HTTP 重定向与业务失败语义。Dropbox/WebDAV 流程选择。令牌刷新、冲突或成功判定。 |
| `keelune_platform` | OS 效果、回执及原子能力合约。 | HTTP 类型与任务。连接或密码库状态。 |
| macOS / Android | 网页授权、系统证书校验装配。现有文件和安全存储能力。 | PKCE、`state` 校验、换令牌。目录解析、重试、条件保存。 |
| Flutter | 页面导航、焦点、忙碌状态。选择、未提交输入、状态呈现。 | URL 拼装、令牌管理、缓存判断。版本比较、业务撤销。 |

HTTP 类型与任务属于 Core。
HTTP 不是操作系统能力。
`Reply.effects` 只携带平台效果。
`Reply.http_tasks` 只携带不透明任务元数据。
不要把 `httpRequest` 加入 `CAPABILITIES`。
不要给 Swift 或 Kotlin 增加 HTTP 方法。

系统网页授权使用 `openWebAuth`。
macOS 使用常规系统网页授权会话。
不强制使用临时匿名会话。
登录态复用由系统和服务决定。
不能承诺每次复用已有登录态。
真实系统授权仍待人工验收。
不要使用 `webAuthSession` 命名。
平台接口禁止出现 `session`。
`openWebAuth(authUrl, callbackScheme)` 执行一次授权界面操作。
平台只返回回调地址、取消或失败。
平台不解析 Dropbox 的授权结果。
平台不保存连接状态。
平台只持有系统操作所需句柄。

### 2.1 共享 HTTP 执行链

Core 定义 `HttpRequest` 和 `HttpResponse`。
Core 保留敏感请求和执行许可。
请求含方法、URL、头、正文和预算。
回执含状态码、允许的头和正文。
失败用类型化网络错误表示。
请求不包含协议流程步骤。

Facade 使用 `ureq`、`rustls` 和 `rustls-platform-verifier`。
不引入 `tokio`。
单跳传输在 FRB 工作线程执行。
网络等待期间不持有 Core 状态锁。
传输适配器不自动刷新、重试或重定向。

`Authorization` 和密文正文留在 Core。
Dart 不取得 HTTP 请求或原始响应。
`EffectView::RunHttpTask { token, mutating }` 仅给 Dart 执行信息。
`token` 是不透明任务标识。
`mutating` 表示需先领取写入许可。
Dart 不按协议或 URL 分支。

执行顺序如下：

1. Core 注册请求及执行许可。
2. Core 输出不透明任务元数据。
3. Facade 转换为 `RunHttpTask`。
4. 写请求先调用 `claimEffect`。
5. Dart 调用异步 `run_http_task`。
6. Core 核对许可并领取请求。
7. Core 通过 `HttpTransport` 执行传输。
8. Facade 返回单跳响应头与有界流。
9. Core 处理重定向、正文和业务回执。
10. Dart 将返回的 `ReplyView` 入队。

`run_http_task` 返回处理后的回复。
它不返回 HTTP 字节或头。
Dart 不再次调用 `report_effect`。
普通平台回执仍走 `report_effect`。
执行器共用同一回复入队逻辑。
新增回复类型不能复制业务流程。

Core 为写效果记录领取状态。
同一写效果只能领取一次。
重复或过期任务不发送请求。
Core 取请求时再核对执行许可。
Core 随撤销释放待执行请求。
清理须清零项目自有敏感缓冲区。
锁定后，排队请求不能开始写入。
已发送请求无法撤销远端写入。
迟到回执不能发布旧会话结果。
后续恢复须核对远端事实。

`HttpTransport` 返回响应头与独占正文流。
Core 先判断重定向，再决定是否读取正文。
有效重定向的正文不读取，不解码。
Core 先筛选允许的头，再校验其 UTF-8。
无关头的非 UTF-8 值不影响请求。
Core 逐块核对字节上限与剩余时间。
正文流不使用 `ureq` 默认 10 MiB 上限。
网络适配器报告发送前或发送后失败。
Core 据此判定写入结果是否不确定。

### 2.2 网络安全与资源预算

传输只接受解析后的 HTTPS URL。
禁止 URL 内嵌账号密码。
TLS 最低版本为 1.2。
系统校验器检查证书链与主机名。
不提供忽略证书错误选项。
不添加产品专用测试证书开关。
Android 须初始化校验器所需 JVM。
初始化在正式宿主装配点执行。
Core 不包含 Android 专属代码。

每次重定向都重新检查 HTTPS。
整次请求最多重定向 5 次。
跨源时剥离 `Authorization`。
跨源时不得自动恢复原凭据。
禁止把凭据复制到未知目标。
写请求不自动重传或跟随重定向。
Core 按协议回执决定后续动作。

Dropbox 只访问官方 HTTPS 端点。
WebDAV 只访问配置允许的来源。
浏览条目不能改变凭据发送范围。
所有失败保留原有安全约束。
失败不能触发明文连接或备用实现。

| 资源 | 实现约束 |
| --- | --- |
| 密码库正文 | 最多 32 MiB。复用 `MAX_DATABASE_BYTES`。 |
| 目录、授权等元数据正文 | 最多 4 MiB。解析前限制字节。 |
| 连接目录文件 | 最多 4 MiB。加载前限制字节。 |
| 下载 | 检查 `Content-Length`。同时累计流式字节。 |
| 超时 | 连接 10 秒。非写入请求 30 秒。含浏览、下载与 OAuth。写请求 120 秒。整次预算包含重定向。 |
| 敏感内存 | 项目自有秘密缓冲区用 `Zeroizing`。第三方副本不保证清零。 |
| 响应头 | 只保留协议需要的有界字段。不得无限累计。 |

上述秒数以协议请求构造器为准。
传输实现见[http.rs](../../crates/keelune_facade/src/http.rs)。
`Zeroizing` 在释放时清零内存。
第三方库、TLS 与系统副本不保证清零。
传输层总预算上限为 120 秒。
不能只设置每次读取超时。
未知长度的正文同样执行上限。
超限即中止。
释放时清零项目自有缓冲区。
请求使用 `Accept-Encoding: identity`。
传输关闭自动正文解压。
该请求头不证明 ETag 为强标签。
Core 仍检查每个 ETag。

### 2.3 日志与调试输出

扩展 `SystemErrorDomain::Http` 与 `SystemErrorDomain::Tls`。
只记录白名单分类与数字码。
未知网络错误映射为通用失败。
不得记录原始异常文本。

禁止日志与 `Debug` 输出这些数据：

- URL、服务器地址和远端路径。
- 请求头、响应头和访问令牌。
- 授权码、PKCE 材料和回调地址。
- 请求正文、响应正文和密文。
- 本机文件引用与密钥文件内容。
- 解密模型和完整状态投影。

所有新增敏感类型手写脱敏 `Debug`。
不能派生会输出字段的 `Debug`。
传输库错误须先映射再记录。
日志边界见[诊断日志设计](diagnostic-logging.md)。

## 3. 连接、来源与文件身份

### 3.1 连接目录与安全存储

连接目录使用 `connections-v1.json`。
Core 在 `app_data_dir` 管理该文件。
文件权限为 `0600`。
目录只保存设备绑定元数据。
下表记录当前 `ConnectionRecord`。
App Key 不属于连接字段。
构建期默认通过 `KEELUNE_DROPBOX_CLIENT_ID` 注入，可选的自定义覆写保存为应用级设置。
该配置见[第 10.1 节](#101-内置默认-dropbox-app-key-与自定义覆写)。

| 字段 | 内容 |
| --- | --- |
| `connection_id` | Rust 签发的稳定标识。 |
| `kind` | `WebDav` 或 `Dropbox`。 |
| `display_name` | 用户给出的展示名称。 |
| WebDAV 地址 | 经 Rust 校验的 HTTPS 基础地址。 |
| Dropbox 账户标识 | 经授权响应确认的账户标识。 |
| `keychain_account` | 系统安全存储条目的键。 |
| 完整性状态 | 连接目录能否授权清理。 |

密码和令牌不能写入目录文件。
WebDAV 凭据只存安全存储。
Dropbox 令牌与到期时间只存安全存储。
复用 `KeychainPolicy::WhenUnlockedThisDeviceOnly`。
该策略仅在设备解锁时可读。
该策略不随设备备份迁移。
读取失败不得转存普通文件。

目录采用校验失败即关闭的策略。
该策略称为 fail-closed。
损坏、未知版本或重复标识不能授权清理。
状态不完整时保留未知安全存储条目。
不能把加载失败解释为没有连接。
新增连接先写凭据，再提交目录。
目录提交成功后才发布连接。
目录提交失败时清理本次新凭据。
清理失败保留可恢复事实。
删除连接不能删除远端密码库。
删除连接不得影响其他连接的凭据。
删除的本机元数据和缓存由 Rust 收尾。

`finish_sweep` 会删除未保留条目。
切片 3 已扩展保留集合。
保留集合包含有效连接凭据。
保留集合包含在途凭据登记。
现有快速解锁与自动填充身份继续保留。
连接目录不完整时禁止猜测孤儿凭据。

### 3.2 `VaultSource` 与迁移

`RecentVault` 已改用 `source`。
旧格式使用 `#[serde(default)]` 与迁移解码。
默认值必须保留原有本机 `reference`。
不能把缺失字段默认成空文件引用。
来源类型如下：

| 来源 | 数据 |
| --- | --- |
| `Local { reference }` | 本机不透明文件引用。 |
| `WebDav { connection_id, remote_path }` | 连接与规范化远端路径。 |
| `Dropbox { connection_id, file_id, path_display }` | 连接、稳定文件标识与展示路径。 |

旧 `access-v2.json` 的 `reference` 迁为 `Local`。
缺少 `source` 不代表远端来源。
旧稳定标识、身份和快速解锁登记保留。
旧 `key_file` 引用原样保留。
损坏的旧格式不能授权清理。
迁移须先持久化，再发布状态。
迁移失败不能归还仍在使用的引用。

`VaultSummary` 只输出展示数据。
它新增 `source_kind` 和来源展示名。
它不输出连接凭据或远端请求。
远端来源不提供 `RevealRecent`。
远端来源不转成 Finder 或 SAF 引用。
远端记录释放时只归还本机 `key_file` 引用。
本机来源仍归还本机密码库引用。
共享引用仍按现有保留规则处理。

### 3.3 稳定身份与远端版本

`FileIdentity` 表示文件对象身份。
`remote_version` 表示远端内容版本。
两者必须分开存储。

| 来源 | `FileIdentity.scope` | `FileIdentity.value` | `remote_version` |
| --- | --- | --- | --- |
| WebDAV | 配置来源的规范化 origin。 | 规范化远端路径。 | 强 `ETag`。 |
| Dropbox | 已确认的 Dropbox 账户范围。 | 稳定 `file_id`。 | `rev`。 |

ETag 和 `rev` 不能进入 `FileIdentity`。
大小、修改时间也不能进入身份。
正常远端修订不能触发 `DifferentFile`。
Dropbox 重命名后保留 `file_id`。
WebDAV 改路径按新位置处理。
不能推断 WebDAV 路径背后的对象不变。
写前内容核对仍使用 SHA-256。
身份一致不代表内容未改变。

## 4. 只读缓存与本机密钥文件

### 4.1 缓存内容与原子发布

缓存目录为 `app_data_dir/remote-cache/`。
文件名为 `<SHA256(vault_id)>.kdbx`。
索引 `remote-cache-v1.json` 位于缓存目录。
`vault_id` 由 Rust 签发。
不要用远端路径生成本机文件名。
缓存只保存 KDBX 原始密文。
索引保存来源、身份、版本和内容哈希。
索引不保存凭据或解密模型。
缓存文件与索引权限为 `0600`。
缓存目录权限为 `0700`。
Android 使用 `noBackupFilesDir`。

每个缓存密码库最多 32 MiB。
索引最多 4 MiB。
先验证下载预算和 KDBX 数据。
认证打开或保存读回通过后更新缓存。
无效下载不能替换有效缓存。
先写并同步临时缓存。
再原子替换并提交对应索引。
发布前核对缓存与索引一致。
中断留下的不一致缓存不能打开。
清理不得影响来源文件。

### 4.2 `OfflineCache` 会话

会话来源模式使用 `OfflineCache`。
写入限制使用 `WriteRestriction::OfflineCache`。
此模式只读解锁本机密文。
此模式禁止全部密码库写入。
Rust 必须在每个写入口阻断。
不能只禁用 Flutter 保存按钮。

禁止的动作包括编辑与保存。
也包括库设置、凭据变更和结构修改。
附件修改与恢复写入同样禁止。
不积累待联网提交的草稿。
不把缓存当作新的可写远端版本。
联网后须重新读取远端来源。
缓存不能自动升级为可写会话。

| 不可用原因 | Rust 提供的恢复动作 |
| --- | --- |
| `AuthExpired` | 重新授权。存在有效缓存时可只读打开。 |
| `NetworkUnavailable` | 重试。存在有效缓存时可只读打开。 |
| 缓存缺失或校验失败 | 不提供只读打开缓存。 |

失败原因与动作由 Rust 统一决定。
Flutter 不根据异常文本选择恢复动作。
恢复成功后更新远端事实。
锁定、切库和退出撤销在途缓存结果。

### 4.3 本机密钥文件链路

远端浏览器只选密码库。
密钥文件走现有本机选择器。
Core 保留不透明 `key_file` 引用。
下载的数据库仍由 Rust 解锁。

解锁继续使用 `Task::KeyForUnlock`。
保存继续使用 `Phase::ReadingKeyFile`。
这两条链路用 `readFile` 读取本机密钥。
HTTP 不发送密钥文件字节。
平台不判断密钥文件业务归属。
D4 不表示能检查外部同步软件。
Keelune 不提供远端密钥文件来源。

## 5. WebDAV 协议与保存合同

Core 使用 `PROPFIND` 浏览目录。
`Depth` 固定为 `1`。
Core 用 `quick-xml` 解析有界 XML。
拒绝 DTD 与外部实体。
目录项须处于配置允许的范围。
Rust 规范化并校验返回的 `href`。
目录项不能带入其他来源凭据。
无 ETag 的条目仍可读打开。

扩展连接后只自动扫描可访问根目录 `/`。
自动扫描不递归。
用户可主动浏览子目录。
扫描契约见[第 10.2 节](#102-根目录扫描单选与空态)。

下载使用 `GET`。
请求使用 `Accept-Encoding: identity`。
拒绝超限或不支持的内容编码。
Core 检查响应 ETag 的强标签语法。
弱标签和缺失标签只能只读打开。
不能去掉 `W/` 伪造强标签。
不能用大小或时间代替 ETag。

保存复用三段合同：

1. 读远端原件。
2. 核对身份、版本和内容哈希。
3. 生成完整候选密文。
4. 领取写入许可。
5. 条件写入候选。
6. 读回远端文件。
7. 认证解密并核对候选。
8. 核对通过后报告成功。

更新用 `PUT` 加 `If-Match: <etag>`。
请求构造器支持新建条件。
新建条件为 `PUT` 加 `If-None-Match: *`。
远端新建尚无产品链。
新建扩展见[第 10.3 节](#103-新建选择存储位置)。
`412` 映射为 `ExternalModification`。
冲突保留草稿，不覆盖远端文件。
超时、断连或 `5xx` 进入结果不确定。
不能自动重传同一候选。
Core 先走 `PostUncertainCheck` 读回。
读回等于候选才可确认写入。
读回等于原件才可确认未写入。
其他内容按冲突或损坏处理。
读回失败继续保留不确定状态。

> [!WARNING]
> 强 ETag 不证明服务器遵守 `If-Match`。
> 条件请求不保证远端原子写入。
> 流式服务器可能留下截断文件。
> 实际服务端须做并发与故障验收。

不支持条件保存的服务端只读接入。
不得用无条件 `PUT` 降级保存。
不得把客户端核对称为服务端原子保证。

## 6. Dropbox 授权与保存合同

### 6.1 App Key 配置（内置默认与自定义覆写）

Dropbox App Key 是公开 `client_id`（OAuth 2.0 PKCE）。
它不是客户端秘密，不把 `client_secret` 放进桌面或手机应用。
Rust 构建读取编译期环境变量 `KEELUNE_DROPBOX_CLIENT_ID` 作为内置默认 App Key，使 Dropbox 开箱可用。
同时支持通过应用级设置保存可选的自定义 App Key 覆写；自定义非空时优先使用自定义值，清除（「恢复默认」）后回退到内置默认 `KEELUNE_DROPBOX_CLIENT_ID`。
仅当内置与自定义 App Key 均未配置时返回 `DropboxNotConfigured`。
授权、令牌交换、刷新与重新授权共用当前有效的 App Key。

产品回调固定为 `keelune://auth/dropbox`。
macOS 与 Android 宿主已登记协议。
若用户填写自定义 Dropbox App Key，对应外部应用须登记同一回调并授予所需文件读写权限。
自定义覆写流程见[第 10.1 节](#101-内置默认-dropbox-app-key-与自定义覆写)。
当前构建与验收步骤见[人工验收交接](../../handoff/remote-sources-manual-acceptance.md#3-dropbox-构建配置)。

### 6.2 授权与令牌刷新

授权采用 OAuth 2.0 PKCE。
PKCE 是代码交换证明密钥。
Rust 生成 `state` 和 `code_verifier`。
Rust 计算 `code_challenge`。
材料绑定当前 epoch 与操作标识。
私有 `code_verifier` 不发给平台。
公开 `state` 与 `code_challenge` 进入授权 URL。

macOS 使用 `ASWebAuthenticationSession`。
Android 使用 Custom Tabs 与自定义协议回调。
原生适配器只返回完整回调事实。
Rust 核对协议、目标、`state` 和授权码。
取消或失败不能创建有效连接。
锁定或切库后拒绝迟到授权。
Rust 换令牌后先写系统安全存储。
持久化成功后才发布授权成功。

收到 `401` 后，Core 触发刷新。
刷新用安全存储中的 `refresh_token`。
刷新成功后先持久化新令牌。
持久化成功后单次重试原请求。
持久化失败不得使用临时令牌重试。
第二次 `401` 不继续刷新循环。
刷新失败进入 `AuthExpired`。
并发请求共用同一刷新状态。
UI 和平台不管理刷新队列。
重新授权保留原连接标识。
Dropbox 必须确认原账户一致。
不同账户不能替换原连接。
凭据保存后自动重查所选来源。
WebDAV 更新凭据也保留连接标识。

### 6.3 浏览、下载与条件上传

浏览使用 `/2/files/list_folder`。
请求设置 `recursive: false`。
分页使用返回的有界游标。
扩展连接后只自动扫描可访问根目录 `/`。
用户可主动浏览子目录。
扫描契约见[第 10.2 节](#102-根目录扫描单选与空态)。
下载使用 `/2/files/download`。
Core 解析元数据并取得 `file_id` 与 `rev`。
正文预算与 WebDAV 相同。

更新使用 `/2/files/upload`。
模式为 `update(rev)`。
设置 `autorename: false`。
更新同时设置 `strict_conflict: true`。
当前上传函数只接通已有库更新。
新建模式拟使用 `add`。
新建设置 `autorename: false`。
新建禁止覆盖或自动改名。
远端新建仍待实施。
新建契约见[第 10.3 节](#103-新建选择存储位置)。
Rust 按类型化 `409` 判断冲突。
不能把所有 `409` 当作同一种失败。
版本冲突映射为 `ExternalModification`。

上传超时、断连或 `5xx` 为结果不确定。
结果不确定先走 `PostUncertainCheck`。
上传成功后仍读回并认证验证。
不能只凭上传响应宣布保存成功。

## 7. 已批准的实施切片

切片 1–7 已完成实现。
切片 7 的提交为 `04190cb9`。
切片 8 的真实运行验收待执行。
下文保留获批的实施顺序与契约。
切片顺序包含安全依赖。
「拟新增文件」保留原计划路径。
原计划路径不作为当前代码清单。
实际路径见[接入交接](../../handoff/remote-sources-dropbox-webdav.md#已核查的代码基线)。
实际结果见[人工验收交接](../../handoff/remote-sources-manual-acceptance.md)。
每个可验证改动独立提交。

### 切片 1：效果契约与网络权限

**目标：** 先固定跨层接口。

现有文件：

- [architecture.md](../architecture.md)：能力清单与 HTTP 非平台说明。
- [effect.rs](../../crates/keelune_platform/src/effect.rs)：`Effect`、`Outcome`、脱敏 `Debug`。
- [types.rs](../../crates/keelune_platform/src/types.rs)：有界 HTTP 类型与 `Http` / `Tls` 错误域。
- [platform.rs](../../crates/keelune_platform/src/platform.rs)：`open_web_auth` 原子接口与执行分发。
- [lib.rs](../../crates/keelune_platform/src/lib.rs)：`CAPABILITIES` 与类型导出。
- [contract.rs](../../crates/keelune_platform/tests/contract.rs)：六处通道核对与非平台效果断言。
- [fake.rs](../../crates/keelune_platform/tests/support/fake.rs)：原子授权事实。
- [DebugProfile.entitlements](../../app/macos/Runner/DebugProfile.entitlements) 与 [Release.entitlements](../../app/macos/Runner/Release.entitlements)：新增 `com.apple.security.network.client`。
- [AndroidManifest.xml](../../app/android/app/src/main/AndroidManifest.xml)：新增 `INTERNET`，禁止明文流量。
- [MainFlutterWindow.swift](../../app/macos/Runner/MainFlutterWindow.swift)：登记 `openWebAuth` 原子入口与取消收尾。
- [PlatformChannelHandler.kt](../../app/android/app/src/main/kotlin/tech/taicheng/keelune/PlatformChannelHandler.kt)：登记同名入口。
- [platform_channel.dart](../../app/lib/platform/platform_channel.dart)：登记同名薄代理。
- [api/session.rs](../../crates/keelune_facade/src/api/session.rs) 与 [effect_host.dart](../../app/lib/host/effect_host.dart)：授权效果与回执转发。

拟新增文件：无。
尚未接通的授权实现须标 TODO。
该入口明确返回 `Unsupported`。
不得伪造系统授权成功。
切片 6 再完成真实授权适配器。
目标符号为 `OpenWebAuth`、`WebAuthOpened`、`HttpRequest` 和 `HttpResponse`。
授权回执区分取消、失败与回调。
HTTP 效果不从 `Platform` 发出请求。
假 HTTP 在专用传输接缝执行。

红绿顺序：

1. 写能力清单失败测试。
2. 写敏感 `Debug` 失败测试。
3. 写 HTTP 非平台失败测试。
4. 更新类型与契约使其通过。

**门禁：** `make frb`、`make check`、`make test`。
原生改动另跑 `make test-swift`、`make test-android`。
权限改动另跑 `make build-macos`、`make build-android`。
本切片不宣称系统授权已可用。

### 切片 2：Facade 共享 Rust 传输

**目标：** HTTP 字节不经过 Flutter。

现有文件：

- [Cargo.toml](../../Cargo.toml) 与 [keelune_facade/Cargo.toml](../../crates/keelune_facade/Cargo.toml)：传输依赖与测试依赖。
- [api/session.rs](../../crates/keelune_facade/src/api/session.rs)：`pending_http`、`RunHttpTask`、`run_http_task` 与回复转换。
- [session.rs](../../crates/keelune_core/src/session.rs)：HTTP 回执入口、执行许可与撤销。
- [effect_host.dart](../../app/lib/host/effect_host.dart)：`claimEffect` 与统一回复入队。
- [effect_host_test.dart](../../app/test/effect_host_test.dart)：任务转发与防止重复回执。
- [MainActivity.kt](../../app/android/app/src/main/kotlin/tech/taicheng/keelune/MainActivity.kt)：系统校验器 JVM 装配。

拟新增文件：

- `crates/keelune_facade/src/http.rs`：传输适配器与内部测试接缝。
- `crates/keelune_facade/tests/http_transport.rs`：环回 HTTPS 测试。

依赖为 `ureq`、`rustls`、`rustls-platform-verifier`。
不引入 `tokio`。
FRB 生成文件统一用 `make frb` 更新。
不得手写生成绑定。

红绿顺序：

1. 写重复与撤销任务失败测试。
2. 写 HTTPS 与资源上限失败测试。
3. 写 Dart 回复入队失败测试。
4. 实现传输与执行器使其通过。
5. 用环回 HTTPS 验证真实传输。

环回测试只使用合成证书和数据。
测试适配器可注入测试信任根。
正式适配器必须用系统校验器。
测试不更改系统证书设置。
不增加产品 ABI 或证书开关。
覆盖 HTTP 降级、跨源凭据和循环跳转。
覆盖超限、整次超时与未知写入结果。

**门禁：** `make frb`、`make check`、`make test`。
宿主装配另跑 `make build-macos`、`make build-android`。
Android 校验器实机验证留到切片 8。

### 切片 3：连接、来源与安全存储保留

**目标：** 来源迁移不丢授权。

现有文件：

- [recent.rs](../../crates/keelune_core/src/recent.rs)：`RecentVault`、旧格式迁移与引用保留。
- [storage.rs](../../crates/keelune_core/src/storage.rs)：原子设备元数据写入。
- [session.rs](../../crates/keelune_core/src/session.rs)：`finish_sweep`、连接凭据保留与收尾。
- [access.rs](../../crates/keelune_core/src/session/access.rs) 与 [access/types.rs](../../crates/keelune_core/src/session/access/types.rs)：来源投影与远端动作。
- [access/files.rs](../../crates/keelune_core/src/session/access/files.rs)：本机文件链路与引用归还。
- [tests/access.rs](../../crates/keelune_core/tests/access.rs)：迁移与假平台流程。
- [tests/flow/quick_unlock.rs](../../crates/keelune_core/tests/flow/quick_unlock.rs)：登记保留回归。

拟新增文件：

- `crates/keelune_core/src/connections.rs`：连接目录与 fail-closed 校验。
- `crates/keelune_core/src/remote.rs`：来源模块接口与共享状态。
- `crates/keelune_core/tests/flow/remote_sources.rs`：远端完整流程入口。

目标符号为 `VaultSource`、`Connections` 与 `remote_version`。
凭据用 `WhenUnlockedThisDeviceOnly`。
新增来源不得绕过现有 `draft::Authenticated` 合同。

红绿顺序：

1. 写旧格式迁移失败测试。
2. 写目录损坏保留失败测试。
3. 写连接删除隔离失败测试。
4. 写远端引用归还失败测试。
5. 实现目录与来源使其通过。

覆盖快速解锁登记与在途登记。
覆盖目录提交失败与清理失败。
覆盖修订变化不触发 `DifferentFile`。
覆盖远端没有 `RevealRecent`。

**门禁：** `make check`、`make test`。
本切片不新增平台凭据流程。

### 切片 4：只读密文缓存与恢复

**目标：** 离线打开不产生写队列。

现有文件：

- [storage.rs](../../crates/keelune_core/src/storage.rs)：有界缓存与原子发布支持。
- [recent.rs](../../crates/keelune_core/src/recent.rs)：`AuthExpired`、`NetworkUnavailable` 和恢复动作。
- [access.rs](../../crates/keelune_core/src/session/access.rs) 与 [access/files.rs](../../crates/keelune_core/src/session/access/files.rs)：缓存打开与本机密钥读取。
- [save.rs](../../crates/keelune_core/src/session/save.rs)：缓存会话写入阻断。
- [workspace.rs](../../crates/keelune_core/src/session/workspace.rs) 与 [draft.rs](../../crates/keelune_core/src/session/draft.rs)：全部密码库变更入口核对。
- [tests/flow/save.rs](../../crates/keelune_core/tests/flow/save.rs)：只读保存回归。

拟新增文件：`crates/keelune_core/src/remote/cache.rs`。
切片 3 的远端流程测试继续扩展。
目标符号为 `OfflineCache` 与缓存索引。
缓存路径与权限遵守第 4 节。

红绿顺序：

1. 写断网恢复失败测试。
2. 写全部写入口失败测试。
3. 写索引中断与超限失败测试。
4. 写迟到缓存回执失败测试。
5. 实现缓存使其通过。

覆盖密文缓存与本机密钥组合。
覆盖损坏缓存不能只读打开。
覆盖联网后须重新读取来源。
覆盖缓存失败不破坏远端成功事实。

**门禁：** `make check`、`make test`。
不把单测当作设备备份隔离验收。

### 切片 5：WebDAV 浏览与条件保存

**目标：** 外改或未知结果不被覆盖。

现有文件：

- [keelune_core/Cargo.toml](../../crates/keelune_core/Cargo.toml)：`quick-xml` 与协议解析依赖。
- [access.rs](../../crates/keelune_core/src/session/access.rs)：远端打开与 `Task::KeyForUnlock` 衔接。
- [save.rs](../../crates/keelune_core/src/session/save.rs)：条件写入与 `ReadingKeyFile`。
- [readback.rs](../../crates/keelune_core/src/session/save/readback.rs)：候选认证与 `PostUncertainCheck`。
- [tests/support/fake.rs](../../crates/keelune_core/tests/support/fake.rs)：保留原子假平台。

拟新增文件：

- `crates/keelune_core/src/remote/webdav.rs`：协议实现。
- `crates/keelune_core/tests/support/fake_http.rs`：可替换的假传输适配器。

切片 3 的远端流程测试接入假传输。
假平台不内置 WebDAV 业务状态。
目标操作为 `PROPFIND Depth: 1`、`GET` 和条件 `PUT`。
目标状态含 `ExternalModification` 与 `PostUncertainCheck`。

红绿顺序：

1. 写有界目录解析失败测试。
2. 写弱 ETag 只读失败测试。
3. 写 `412` 冲突失败测试。
4. 写未知写入读回失败测试。
5. 实现协议使其通过。
6. 扩展假传输完整流程。

覆盖 `If-Match` 与 `If-None-Match`。
覆盖响应不确定时不重传。
覆盖本机密钥与远端库保存。
覆盖锁定、切库和退出撤销。
覆盖保存读回不等于候选。

**门禁：** `make check`、`make test`。
服务端条件写入与原子性留到切片 8。

### 切片 6：Dropbox 授权与条件上传

**目标：** 授权与刷新只有一个规则点。

现有文件：

- [MainFlutterWindow.swift](../../app/macos/Runner/MainFlutterWindow.swift)：登记 `openWebAuth`。
- [Info.plist](../../app/macos/Runner/Info.plist)：已确认回调协议配置。
- [project.pbxproj](../../app/macos/Runner.xcodeproj/project.pbxproj)：原生授权文件与测试 target。
- [PlatformChannelHandler.kt](../../app/android/app/src/main/kotlin/tech/taicheng/keelune/PlatformChannelHandler.kt)：登记 `openWebAuth`。
- [MainActivity.kt](../../app/android/app/src/main/kotlin/tech/taicheng/keelune/MainActivity.kt)：回调事实转发。
- [AndroidManifest.xml](../../app/android/app/src/main/AndroidManifest.xml)：已确认自定义回调 intent filter。
- [build.gradle.kts](../../app/android/app/build.gradle.kts)：Custom Tabs 依赖。
- [platform_channel.dart](../../app/lib/platform/platform_channel.dart)：带类型薄代理。
- [api/session.rs](../../crates/keelune_facade/src/api/session.rs) 与 [effect_host.dart](../../app/lib/host/effect_host.dart)：授权效果与回执映射。
- [contract.rs](../../crates/keelune_platform/tests/contract.rs)：跨宿主合约回归。

拟新增文件：

- `crates/keelune_core/src/remote/dropbox.rs`：PKCE、刷新、浏览与保存。
- `app/macos/Runner/WebAuth.swift`：系统授权适配器。
- `app/macos/RunnerTests/WebAuthTests.swift`：原子错误与取消测试。
- `app/android/app/src/main/kotlin/tech/taicheng/keelune/WebAuth.kt`：Custom Tabs 原子适配器。
- `app/android/app/src/test/kotlin/tech/taicheng/keelune/WebAuthTest.kt`：取消与回调事实测试。

私有 `code_verifier` 留在 Rust。
系统授权 URL 必须携带公开 `state` 与挑战值。
平台只原样传递授权 URL。
平台不比较 `state` 或 epoch。
平台取消与业务撤销是不同事实。
缺失回调配置时明确失败。
不以普通 `openURL` 伪造授权成功。

红绿顺序：

1. 写回调错配失败测试。
2. 写取消与迟到回执失败测试。
3. 写刷新持久化失败测试。
4. 写单次重试失败测试。
5. 写 `409` 与未知上传失败测试。
6. 实现授权与协议使其通过。

覆盖 `list_folder` 分页和 `download`。
覆盖 `upload update(rev)` 与 `add`。
覆盖刷新成功后存储失败。
覆盖并发刷新不重复提交。
覆盖上传读回与本机密钥。

**门禁：** `make frb`、`make check`、`make test`。
原生改动另跑 `make test-swift`、`make test-android`。
工程改动另跑 `make build-macos`、`make build-android`。
真实网页授权留到切片 8。

### 切片 7：统一 H5 与共享 Flutter 界面

**目标：** 两种来源共用页面流程。

现有文件：

- [ui.md](../ui.md) 与 [keelune-review.html](../../design/keelune-review.html)：先评审远端连接与浏览状态。
- [unlock_page.dart](../../app/lib/pages/unlock_page.dart) 与 [access_feedback.dart](../../app/lib/pages/access_feedback.dart)：最近来源与恢复动作。
- [vault_info_panel.dart](../../app/lib/pages/vault_info_panel.dart)：来源展示与隐藏远端 Finder 动作。
- [api/access.rs](../../crates/keelune_facade/src/api/access.rs)：远端投影与业务意图转换。
- [effect_host_test.dart](../../app/test/effect_host_test.dart)：正式执行器转发测试。
- [access_interaction_test.dart](../../app/test/access_interaction_test.dart) 与 [unlock_page_test.dart](../../app/test/unlock_page_test.dart)：意图、焦点与导航回归。
- [access_shots_test.dart](../../app/test_shots/access_shots_test.dart)：最近来源与恢复截图。

拟新增文件：

- `app/lib/pages/remote_sources.dart`：连接表单与通用目录浏览。
- `app/lib/ui/src/k_remote_browser.dart`：共享语义组件。
- `app/test/remote_sources_test.dart`：正式页面交互测试。
- `app/test_shots/remote_sources_shots_test.dart`：远端状态评审截图。
- `crates/keelune_facade/src/api/remote.rs`：远端应用接口的 FRB 转换。

目标投影为 `RemoteBrowseView`。
Core 输出目录、条目、状态和可用动作。
Flutter 不解析远端地址或 XML。
页面只使用共享 UI 组件与 token。
读取项目 Flutter UI 技能后实施。

红绿顺序：

1. 在统一 H5 评审新界面。
2. 写意图与导航失败测试。
3. 写忙碌与恢复动作失败测试。
4. 实现共享页面使其通过。
5. 生成截图对照 H5。

交互测试用 `RustLib.initMock`。
断言提交的意图和可用动作。
不以文案或控件树作为断言。
截图覆盖桌面与手机布局。
截图覆盖六套正式主题。
主题为蔚蓝星海、暮光鸢尾、翡翠森境。
也包括落日陶红、琥珀流金、浆果玫瑰。
每套检查浅色、深色和增强对比。
覆盖连接、授权、浏览、冲突与缓存只读。
覆盖最小尺寸与 1.3 倍字号。
PNG 不提交。

**门禁：** `make frb`、`make check`、`make test`、`make shots`。
截图人工评审与交互测试分别报告。

### 切片 8：本地构建与真实服务端验收

**目标：** 验证真实系统和数据安全。

现有文件：

- [Makefile](../../Makefile) 与 [testing.md](../testing.md)：复用现有门禁。
- [core_bridge_test.dart](../../app/integration_test/core_bridge_test.dart) 与 [android_host_test.dart](../../app/integration_test/android_host_test.dart)：正式桥接与宿主链路。
- [synthetic_platform.dart](../../app/integration_test/support/synthetic_platform.dart)：明确记录注入能力。

原计划新增 `app/integration_test/remote_sources_test.dart`。
该集成测试尚未添加。
本轮未运行远端真实 GUI 流程。
用户要求的交付说明见[人工验收交接](../../handoff/remote-sources-manual-acceptance.md)。
不新增一次性验收脚本。
不新增任务表或进度日志。

后续自动验收须覆盖正式入口。
真实窗口使用现有 `integration_test`。
现有用例不证明远端端到端通过。
它不替代原生授权与服务端验收。

执行顺序：

1. 运行 `make check`。
2. 运行 `make test`。
3. 运行原生单测。
4. 构建项目本地 macOS Release。
5. 运行 `make build-android`。
6. 经用户许可启动隔离应用。
7. 验收真实授权与网络连接。
8. 验收独立客户端互操作。
9. 验收服务端并发与故障。
10. 记录实际结果与剩余缺口。

本地 Release 按测试规则构建。
不要把 Debug 构建称为 Release。
APK 构建不表示真机流程通过。
不得安装或覆盖正式应用。
启动应用抢焦点前须征得许可。
所有数据库和凭据使用合成数据。

人工验收至少包含：

- macOS 沙箱出站网络与系统证书校验。
- Android 14+ 网络权限与 JVM 校验器初始化。
- 两平台授权成功、取消和回调错配。
- WebDAV 有效证书与失效证书拒绝。
- HTTP、LAN HTTP 与重定向降级拒绝。
- 跨源跳转不携带原 `Authorization`。
- Dropbox 刷新后安全存储持久化。
- 离线只读缓存与本机密钥组合。
- 锁定、切库和退出后的迟到回执。
- KDBX 4.0 / 4.1 独立客户端互操作。
- 两客户端并发修改导致条件写入拒绝。
- WebDAV 强 ETag 与 `If-Match` 实际遵守情况。
- 服务端流式中断、断连、超时与 `5xx`。
- 不确定写入读回与损坏恢复。
- 日志和调试输出无敏感数据。

> [!CAUTION]
> 客户端条件请求不证明服务端原子性。
> 故障验收只能使用隔离的合成密码库。
> 新写入路径须先通过独立客户端验证。

**门禁：** `make check`、`make test`、`make test-swift`、`make test-android`。
构建另跑 `make build-macos`、`make build-android`。
用户要求时跑 `make test-ui`。
本地 Release 与人工验收单独记录。

## 8. 分层测试与合约同步

每层测试只验证本层风险。
测试跨越与调用方相同的接口。
假平台只实现原子能力。
假传输只执行请求并返回事实。
不能把协议状态机移入测试宿主。

| 测试层 | 放置位置 | 要验证的风险 | 门禁 |
| --- | --- | --- | --- |
| Core 规则与假平台流程 | Rust 单测与 `tests/flow/` | HTTP 降级、泄漏头、重定向、正文预算。任务重复执行及撤销。迁移丢授权、错误清理、写入冲突。 | `make test` |
| Facade 传输 | Facade Rust 单测与集成测试 | 系统证书校验、单跳传输、有界流。发送阶段错误事实。 | `make test` |
| 平台原子契约 | `keelune_platform` 合约测试 | 能力名越界、取消和失败混淆。HTTP 错登记为平台能力。 | `make test` |
| Swift 正式适配器 | 原生无窗口测试 target | 系统授权事实、取消、错误映射。 | `make test-swift` |
| Kotlin 正式适配器 | 原生 JVM 合约单测 | 授权事实、回调转发、错误映射。 | `make test-android` |
| Dart 正式执行器 | Flutter 单测 | 原 token 转发、先领取写许可。处理后的回复只入队一次。 | `make test` |
| Flutter 页面 | `RustLib.initMock` 交互测试 | 意图、可用动作、焦点、导航。忙碌状态与未提交输入。 | `make test` |
| 视觉评审 | 无窗口评审截图 | 桌面、手机与六种主题的 H5 一致性。 | `make shots` 加人工评审 |
| 真实系统与服务端 | 本地 Release、APK 与人工验收 | 证书、沙箱、回调、条件保存。独立客户端与中断恢复。 | 切片 8 单独记录 |

新增或改变效果时同步六处合约：

1. 架构能力清单。
2. Rust 类型、分发与合约测试。
3. Facade FRB 类型与生成绑定。
4. Dart 平台通道与效果执行器。
5. Swift 原子能力分发。
6. Kotlin 原子能力分发。

HTTP 只在 Rust 与 Facade 执行。
Swift/Kotlin 合约只登记 `openWebAuth`。
权限文件不代替能力实现。
能力清单一致不证明实现没有业务判断。

## 9. 当前验收缺口

实现状态为已接通（待人工验收）。
以下条件尚未验证：

- 可用 Dropbox App Key 与外部回调登记。
- 两平台真实系统网页授权。
- Android 系统证书校验实际行为。
- 目标 WebDAV 服务端的条件保存能力。
- 目标服务端的并发与故障恢复行为。
- KDBX 4.0 / 4.1 独立客户端互操作。
- 远端正式入口的真实 GUI 流程。

最新构建与门禁结果见[人工验收交接](../../handoff/remote-sources-manual-acceptance.md)。
该交接分别记录自动检查与人工验收。
自动检查不能替代真实系统验收。

## 10. 存储空间扩展设计

**状态：已接通（待人工验收）。**
本节定义的新增与替换行为已接通 Rust、Facade 与 Flutter 端。
真实服务端授权、条件新建与独立客户端互操作待人工验收。

存储空间是密码库文件的位置。
可选本机或已连接的远端来源。
Dropbox 来源受应用级启用设置控制。
连接成功后，应用帮助用户选择密码库。
单击一个密码库后进入解锁。
同时仍只允许一个活动密码库。

### 10.1 内置默认 Dropbox App Key 与自定义覆写

构建期通过 `KEELUNE_DROPBOX_CLIENT_ID` 注入内置默认 Dropbox App Key（OAuth 2.0 PKCE 公开 `client_id`），Dropbox 开箱可用。
产品不要求用户预先手动配置，也不在应用设置中单独保留「远端存储」分类或「开启 Dropbox 支持」开关。
App Key 是公开的客户端标识，产品不要求或保存 App Secret。
`ConnectionRecord` 不增加 App Key 字段，令牌仍只存系统安全存储。

在远端连接界面与「设置 → 高级」提供可选的「自定义 App Key」入口（`DropboxAppKeyDialog`），供需要使用自有 Dropbox 应用的用户覆写：
- 状态摘要按当前配置显示「当前使用内置默认 App Key」「当前使用自定义 App Key」或「未配置内置 App Key，请输入自定义 App Key 以使用 Dropbox。」
- 提供「自定义 App Key」输入框，由 Rust（`sanitize_dropbox_app_key`）去首尾空白并校验格式，无效时返回 `InvalidAppKey` 并在输入框旁显示错误，保留未提交输入。
- Redirect URI 固定为 `keelune://auth/dropbox`，以只读文本显示并提供复制按钮。
- 底部动作提供「保存」（主按钮），以及仅在已设置自定义 App Key 时显示的「恢复默认」（清除自定义值并回退到内置默认）。
- 已解锁 Dropbox 密码库时禁止修改或恢复默认，Rust 返回 `ActiveDropboxVault`，界面提示「请先锁定当前 Dropbox 密码库后再修改 App Key。」

仅当内置与自定义 App Key 均为空时，隐藏或拦截 Dropbox 来源入口并引导设置自定义 App Key。
Rust 按有效 App Key 决定 Dropbox 可用性与授权参数；Flutter 只保存未提交输入并呈现状态。

点击「Dropbox」直接发起系统网页授权，添加连接不再要求输入 App Key。
授权、令牌交换、刷新和重新授权共用当前有效的 App Key（自定义优先，否则回退内置 `KEELUNE_DROPBOX_CLIENT_ID`）。
取消授权不显示错误提示。
授权失败显示实际原因。
授权成功后自动进入根目录扫描。

若用户提供自定义 App Key，须在对应 Dropbox 应用登记同一固定回调 `keelune://auth/dropbox`。
Keelune 不强制使用应用文件夹。
应用权限类型决定可授权范围。
用户授权决定实际访问范围。
App folder 指应用文件夹权限类型。
Full Dropbox 指完整 Dropbox 权限类型。
应用可使用这两种权限类型。
App Key 不授予额外访问权限。
选择文件不把 OAuth 令牌限制到该文件。
扫描和新建不得越过实际授权范围。

### 10.2 根目录扫描、单选与空态

连接成功后，Rust 自动扫描可访问根目录 `/`。
Dropbox 根目录指该应用可访问的根。
扫描只查找根目录中的 `.kdbx`。
自动扫描不递归。
扫描不得越过连接和授权范围。
扫描不得请求主密码或读取解密内容。
用户可主动进入子目录浏览。
目录导航只列文件夹和 `.kdbx`。
Flutter 呈现结果、滚动和焦点。

一次只选择一个密码库。
单击密码库行提交一次打开意图。
读取成功后进入该库的解锁表单。
不使用多选控件或批量添加按钮。
Rust 负责格式检查、来源去重与持久化。
失败不添加无效记录。
失败保留当前浏览位置并显示原因。
同时只允许一个活动密码库。
最近列表上限仍为 5 条。
本设计不放宽现有限制。

当前目录无密码库时显示空态。
空态文案为「此目录没有密码库」。
主按钮为「在此新建密码库」。
按钮使用 `primary / on-primary`。
此动作预选当前连接和目录。
用户不必再次选择同一存储空间。

### 10.3 新建选择存储位置

新建表单增加「存储位置」。
选项包括「本机」和已连接 WebDAV。
内置或自定义 Dropbox 可用且已连接时也可选择 Dropbox。
内置与自定义 App Key 均未配置时，不显示 Dropbox。
「添加远端连接」保留在位置选择器中。
无可用 Dropbox App Key 时直接显示「添加 WebDAV」表单。
本机继续使用现有系统保存面板。
远端选择目标连接、目录和文件名。
从空态进入时保留预选位置。
选择位置不创建空文件。

远端新建只允许非覆盖条件写入。
WebDAV 使用 `PUT` 与 `If-None-Match: *`。
Dropbox 使用 `add` 与 `autorename: false`。
同名冲突不能覆盖或自动改名。
失败或结果不确定不能报告创建成功。
Rust 读回并验证候选后才发布成功。
本阶段不接通远端新建代码。

生成密钥文件始终只保存到本机。
远端存储选择不能改变密钥文件位置。
HTTP 不传输密钥文件内容。
先选本机密钥文件位置，再选密码库位置。
分开保管提示沿用当前新建规则。
已有密钥文件的失败状态须如实显示。
应用不能自动删除该密钥文件。

实施前须复核新产品写入路径。
后续只使用隔离的合成密码库。
验证独立客户端互操作。
覆盖 KDBX 4.0 / 4.1。
验证同名冲突与条件新建实际行为。
验证断连、超时、中断与结果不确定。
验证读回失败和故障恢复。
这些验证尚未执行。

### 10.4 已接通的保存到来源

此小节记录现有代码，不是新增同步功能。
在线保存写回当前密码库的来源。
条目密码编辑使用草稿保存链。
主密码更新使用凭据保存链。
两者共用 `start_save` 与候选读回。
Rust 按 `save.source` 选择写入路径。

代码入口见以下位置：

- [save.rs](../../crates/keelune_core/src/session/save.rs)：草稿调用 `start_save`。
- [credentials.rs](../../crates/keelune_core/src/session/save/credentials.rs)：凭据调用 `start_save`。
- [readback.rs](../../crates/keelune_core/src/session/save/readback.rs)：远端调用 `queue_remote_save_write`。
- [remote.rs](../../crates/keelune_core/src/session/remote.rs)：选择来源协议请求。
- [webdav.rs](../../crates/keelune_core/src/remote/webdav.rs)：更新使用 `PUT` 与 `If-Match`。
- [dropbox.rs](../../crates/keelune_core/src/remote/dropbox.rs)：更新使用 `mode.update(rev)`。

统一文案称为「保存到来源」。
不称为后台同步、离线队列或自动合并。
只有认证读回成功才显示保存成功。
锁库后的迟到结果仍由 Rust 撤销。
真实服务端保存验收仍待执行。
代码核对不证明服务端条件写入正确。

### 10.5 远端入口与连接管理

此小节记录统一 H5 与产品端一致的入口与连接管理流程。
Rust 规则、授权与保存合同不变。
本机密码库不显示来源标记。
解锁页标题下方不显示来源胶囊。
最近列表只给远端行加标记。
标记为图标加文字 WebDAV 或 Dropbox，无底色胶囊。
标记只出现在库选择器内。

**统一「打开密码库」与连接管理。** 欢迎页只保留「打开密码库」与「新建密码库」，移除独立的「打开远端密码库…」安静按钮。
库选择器菜单只保留「打开密码库…」与「新建密码库」，不再分「打开本机密码库…」与「打开远端密码库…」。
设置页不设独立的「远端存储」分类。
所有来源选择与连接管理均从统一的「打开密码库」与远端连接界面进入（新建页「存储位置」亦可直接进入「添加远端连接」与目录选择）。

| 状态 | 统一「打开密码库」面板行为 |
| --- | --- |
| 已有连接 | 面板标题「打开密码库」，依次列出「本机文件…」、已连接列表（行尾「⋯」提供「浏览密码库」「重新授权」「删除连接」）、可添加的远端服务与「自定义 Dropbox App Key…」入口。 |
| 无连接，Dropbox 可用（内置或自定义） | 面板标题「打开密码库」，列出「本机文件…」以及 Dropbox、WebDAV 与「自定义 Dropbox App Key…」入口。 |
| 无连接，内置与自定义 Dropbox 均为空 | 统一面板保留「本机文件…」、Dropbox、WebDAV 与「自定义 Dropbox App Key…」；直接添加远端连接时显示「添加 WebDAV」表单。 |

删除连接沿用共享确认弹窗，只删除本机连接和缓存，不影响远端密码库。
面板不显示灰色空态提示条和大号提供商卡片。
目录选择模式标题保持「选择存储位置」。
根目录自动浏览、「在此新建密码库」和存储位置选择器不变。
内置与自定义 Dropbox App Key 均为空时，所有来源列表不展示已失效 Dropbox 入口，并引导配置自定义 App Key。

