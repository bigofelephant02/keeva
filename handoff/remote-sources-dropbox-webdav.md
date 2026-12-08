# Dropbox 与 WebDAV 来源接入交接

远端来源已接通（待人工验收）。
四项设计决定已锁定。
详细计划已获用户批准。
七个实现切片已完成。
本交接保留实施契约。
真实运行验收见[人工验收交接](remote-sources-manual-acceptance.md)。

## 当前状态与基线

- 原设计基线为 `main` 的 `725166ab`。
- 切片 7 已提交为 `04190cb9`。
- 切片 1–7 已完成实现。
- 切片 8 同步状态与人工验收条件。
- [产品清单](../docs/product.md)标为已接通。
- [架构边界](../docs/architecture.md)记录实际接口。
- [远端来源设计](../docs/features/remote-sources.md)保留获批契约。
- 最新门禁与构建见[人工验收交接](remote-sources-manual-acceptance.md)。
- 真实授权、互操作与故障恢复待验收。

## 已锁定的设计决定

| 决定 | 用户确认的方案 |
| --- | --- |
| D1：传输执行位置 | 共享 Rust 传输层；使用系统证书校验 |
| D2：离线访问 | 在线直连；本机只读密文缓存 |
| D3：传输协议 | 仅 `https`；禁止一切明文 `http` |
| D4：密钥文件 | 仅限本机文件；禁止远端同源存放 |

D3 也适用于局域网地址。
重定向不得降级到 `http`。
D2 不包含离线写队列。
产品不自动合并外部冲突。

## 架构方案摘要

### 1. 分层归属与平台能力

Rust 负责业务与协议状态机。
新增平台只实现原子能力。
替换 Flutter 不重写远端流程。

| 层 | 负责 | 不负责 |
| --- | --- | --- |
| `keelune_core` | 协议、授权、连接、版本、保存与撤销 | 系统界面与网络执行 |
| `keelune_facade` | 共享 Rust 传输、待执行任务与回执转交 | 业务状态机 |
| `keelune_platform` 与原生宿主 | 安全存储与 `openWebAuth` | 协议、账户流程与 HTTP 请求 |
| Flutter | 表单、目录列表与恢复动作展示 | 请求参数、令牌与冲突判断 |

> [!IMPORTANT]
> 原平台 HTTP 方案已否决。
> `HttpRequest` 是 Rust 内部效果指令。
> 其 `capability_name()` 返回 `None`。

`HttpRequest` 不进入平台能力清单。
原生宿主不新增 HTTP 通道。
Facade 的 `pending_http` 保留请求数据。
URL、`Authorization` 与 KDBX 字节留在 Rust。
Dart 只收到 `RunHttpTask` 与不透明 token。
Dart 异步调用 `run_http_task(token, now_ms)`。
Rust 执行请求并交回 Core。
Dart 不接收原始请求或响应正文。

写请求先执行 Rust 的 claim 领取检查。
只有已领取的写请求可以发送。
领取与发送前检查属于 Rust。
Rust 保留已发送请求的回执跟踪。
锁库后可能到达的回执仍由 Rust 判定。
宿主与 Flutter 不比较 token。

平台能力只新增 `openWebAuth`。
接口为 `openWebAuth(authUrl, callbackScheme)`。
macOS 与 iOS 使用系统网页授权。
系统实现为 `ASWebAuthenticationSession`。
Android 使用系统浏览器授权与回调。
平台只返回回调地址、取消或失败。
Rust 负责 OAuth 2.0 授权校验。
OAuth 2.0 是开放授权协议。
Rust 生成并校验 PKCE 与 `state`。
PKCE 是代码交换证明密钥。
Rust 负责令牌交换与刷新。
平台禁用词仍包含 `session`。
平台接口名称不得使用该词。

复用现有 `keychainPut`、`keychainGet`。
复用 `keychainDelete` 与 `keychainList`。
凭据策略为 `WhenUnlockedThisDeviceOnly`。
新增原子能力先更新能力清单。
再核对 Swift、Dart 与合约测试。
未实现的平台能力在接入点标 TODO。
调用时明确报告 `Unsupported`。

### 2. 连接、来源与安全存储

连接与密码库来源分开记录。
同一连接可访问多个密码库。

**连接元数据。**
Rust 将 `connections-v1.json` 存于支持目录。
它记录连接标识、类型与展示名称。
它还记录基础地址和 `keychain_account`。
该文件不存密码或令牌。

**连接凭据。**
WebDAV 凭据存于系统安全存储。
Dropbox 令牌也存于系统安全存储。
Rust 管理更新、过期与删除流程。
删除连接后清除其凭据。

> [!WARNING]
> `finish_sweep` 已扩展连接保留集。
> 损坏目录不能授权清理凭据。

连接凭据必须进入清理保留集。
启动时先读取连接元数据。
再执行安全存储清理。
连接读取失败时停止清理。
保留集也覆盖在途连接凭据。
测试须证明重启不会误删凭据。

**密码库来源。**
`RecentVault` 扩展为类型化 `VaultSource`。
本机来源继续保存文件引用。
WebDAV 来源保存连接与规范化路径。
Dropbox 来源保存连接与稳定 `file_id`。
展示路径不作为 Dropbox 文件身份。
密钥文件始终使用本机来源。

### 3. 文件身份与可变版本

文件身份用于识别来源对象。
版本用于识别该对象的内容修订。
两者不能混用。

| 协议 | 文件身份 | 可变版本 | 条件写入 |
| --- | --- | --- | --- |
| Dropbox | 账户范围与稳定 `file_id` | `rev` | `mode: update(rev)`；`autorename: false`；`strict_conflict: true` |
| WebDAV | 连接范围与规范化远端路径 | 强 `ETag` | `PUT` 携带 `If-Match` |

`rev` 是 Dropbox 修订号。
`ETag` 是 HTTP 实体标签。
版本变化不改变稳定来源身份。
Dropbox 重命名后保留 `file_id`。
WebDAV 路径变化需重新识别来源。
弱 `ETag` 不提供写入依据。
缺少强 `ETag` 的 WebDAV 库只读。
仅有强 `ETag` 不证明服务器安全。
服务器还须正确执行条件写入。

### 4. 安全保存与结果不确定

复用写前核对、条件写入与认证读回。
写前核对不是比较并交换（CAS）。
本机核对与替换仍有竞争窗口。
远端条件写入负责关闭该窗口。
服务器忽略条件头时不得启用写入。
读回验证不能找回已覆盖的外部修改。

- Dropbox 新建使用 `mode: add`。
- 新建时设置 `autorename: false`。
- WebDAV 新建使用 `If-None-Match: *`。
- Rust 按协议解析冲突结果。
- 版本冲突映射为 `ExternalModification`。
- 其他 `409` 不直接视为版本冲突。
- 上传超时或断连视为结果不确定。
- 可能已写入的 `5xx` 也须核对。
- Rust 返回 `FileError::OutcomeUncertain`。
- Rust 执行 `PostUncertainCheck`。
- 核对前不得直接重传。
- 成功须读回并验证候选内容。

> [!WARNING]
> 部分 WebDAV 写入不是原子替换。
> 传输中断可能截断远端文件。
> 写入验收须包含互操作与故障恢复。

`Accept-Encoding: identity` 只请求原始编码。
它不保证强 `ETag` 或条件写入。
Rust 仍须检查响应编码与版本。
无法建立可靠写入条件时保持只读。

### 5. 只读密文缓存

缓存只存原始 KDBX 密文字节。
缓存同时记录来源身份与远端版本。
缓存不存解密模型或主密码。
缓存打开后，Rust 禁用密码库的全部写操作。
该禁令也覆盖结构与密码库凭据修改。
该禁令也覆盖撤销、重做和保存。
Flutter 只呈现 Rust 的动作投影。
恢复网络后须重新读取远端版本。
缓存不能自动转为可写来源。
产品不建立离线写队列。

### 6. 安全、撤销与界面

Dropbox 仅连接官方 `https` 域名。
WebDAV 仅连接经校验的 `https` 地址。
Rust 校验每一跳重定向。
跨源重定向剥离 `Authorization`。
系统证书校验失败时停止请求。
不得静默改用其他证书策略。

Rust 管理 Dropbox 令牌刷新。
刷新成功后先持久保存令牌。
安全存储失败时不继续重试。
授权过期时呈现重新授权动作。

Rust 校验下载字节预算。
超出 `MAX_DATABASE_BYTES` 时中止。
项目自有秘密缓冲区使用 `Zeroizing`。
`Zeroizing` 在释放时清零内存。
第三方、TLS 与系统副本不保证清零。
连接超时为 10 秒。
非写入请求总预算为 30 秒。
密码库下载也使用该预算。
写请求总预算为 120 秒。
诊断只记录白名单类别和状态码。
日志不记录地址、请求头或正文。

锁库、切库与退出撤销在途任务。
Rust 按 epoch 或 generation 判定。
平台与 Flutter 原样带回 token。

Rust 输出通用 `RemoteBrowseView`。
Flutter 共用远端目录组件。
最近列表显示来源类型与名称。
远端来源禁用 `RevealRecent`。
断网时可呈现只读缓存恢复动作。
恢复动作与写入权限由 Rust 决定。

## 已核查的代码基线

| 文件 | 衔接点 |
| --- | --- |
| [product.md](../docs/product.md) | 产品范围与读写不变量 |
| [architecture.md](../docs/architecture.md) | 能力清单、禁用词与边界 |
| [android-host.md](../docs/features/android-host.md) | Android 原子能力与非原子写入 |
| [Cargo.toml](../Cargo.toml) | Rust workspace |
| [Core Cargo.toml](../crates/keelune_core/Cargo.toml) | 协议解析依赖；无网络传输栈 |
| [http.rs](../crates/keelune_facade/src/http.rs) | 共享 Rust HTTPS 传输与内部测试 |
| [remote/mod.rs](../crates/keelune_core/src/remote/mod.rs) | 来源类型与构建配置 |
| [webdav.rs](../crates/keelune_core/src/remote/webdav.rs) | WebDAV 协议与条件保存 |
| [dropbox.rs](../crates/keelune_core/src/remote/dropbox.rs) | Dropbox 协议与条件上传 |
| [remote/cache.rs](../crates/keelune_core/src/remote/cache.rs) | 只读密文缓存 |
| [connections.rs](../crates/keelune_core/src/connections.rs) | 连接目录与完整性检查 |
| [session/remote.rs](../crates/keelune_core/src/session/remote.rs) | 远端业务状态机与刷新 |
| [dropbox_auth.rs](../crates/keelune_core/src/session/dropbox_auth.rs) | PKCE 授权与同账户重新授权 |
| [effect.rs](../crates/keelune_platform/src/effect.rs) | 效果指令与 `capability_name` |
| [types.rs](../crates/keelune_platform/src/types.rs) | `FileIdentity` 与错误分类 |
| [contract.rs](../crates/keelune_platform/tests/contract.rs) | 平台清单双向核对 |
| [recent.rs](../crates/keelune_core/src/recent.rs) | 来源与恢复动作 |
| [session.rs](../crates/keelune_core/src/session.rs) | `finish_sweep` 清理保留集 |
| [access.rs](../crates/keelune_core/src/session/access.rs) | 解锁与最近列表投影 |
| [access/types.rs](../crates/keelune_core/src/session/access/types.rs) | 用户意图与动作投影 |
| [access/files.rs](../crates/keelune_core/src/session/access/files.rs) | 文件读取与迟到回执 |
| [save.rs](../crates/keelune_core/src/session/save.rs) | 保存状态机与 claim |
| [readback.rs](../crates/keelune_core/src/session/save/readback.rs) | 认证读回与不确定结果 |
| [effect_host.dart](../app/lib/host/effect_host.dart) | Dart 效果执行器 |
| [remote.rs](../crates/keelune_facade/src/api/remote.rs) | 远端 FRB 应用接口 |
| [remote_sources.dart](../app/lib/pages/remote_sources.dart) | 共享连接与浏览界面 |
| [remote_sources_test.dart](../app/test/remote_sources_test.dart) | Mock 页面交互测试 |
| [remote_sources_shots_test.dart](../app/test_shots/remote_sources_shots_test.dart) | 无窗口远端评审截图 |

## 接手后的人工验收

实施顺序见[远端来源设计](../docs/features/remote-sources.md)。
七个实现切片已完成。
本轮未新增远端 GUI 集成测试。
本轮未运行远端真实窗口流程。

按[人工验收交接](remote-sources-manual-acceptance.md)执行。
该交接列出合成样本与构建配置。
该交接分别记录自动检查与人工验收。
实际门禁以[测试规则](../docs/testing.md)为准。
真实服务端写入需独立客户端互操作。
真实服务端写入还需故障恢复验收。
写入验收仅用隔离的合成目录。
