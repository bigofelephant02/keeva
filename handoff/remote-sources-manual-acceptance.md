# 远端来源人工验收交接

本文记录 Dropbox 与 WebDAV 远端来源上线或交付前须由人工在真实系统、真实服务端与独立客户端上逐项执行的验收清单。现行协议与分层契约见[远端来源设计](../docs/features/remote-sources.md)，平台原子边界见[架构边界](../docs/architecture.md)，自动化门禁定义见[测试规则](../docs/testing.md#4-门禁)。

## 1. 安全红线与前置约束

> [!CAUTION]
> 全程只使用合成密码库、合成密钥文件与专用测试账户。
> 只向隔离的服务端合成测试目录写入，严禁连接、读取或覆盖真实密码库。

> [!WARNING]
> 安装或覆盖正式应用、启动应用抢焦点前必须先征得用户许可；严禁为测试修改系统根证书信任设置或系统钥匙串配置。

1. 在受控 WebDAV 服务器与测试 Dropbox 账户下建立独立空目录，保留本机未修改的合成样本原件用于字节比对与故障恢复。
2. 核对核心安全不变量：
   - **D1**：HTTP 传输由共享 Rust（[http.rs](../crates/keelune_facade/src/http.rs)）执行，请求头与密文正文不跨越 Dart，自有敏感缓冲使用 `Zeroizing`（连接超时 10 秒、非写请求 30 秒、写请求 120 秒）。
   - **D2**：离线缓存仅存 KDBX 密文，`OfflineCache` 会话阻断全部写入。
   - **D3**：初始请求、局域网地址与每一跳重定向均强制 `https`。
   - **D4**：密钥文件只保存在本机，绝不上传或通过 HTTP 传输。

## 2. 合成样本与本地构建准备

合成密码库可通过 [synthetic_vault.rs](../crates/keelune_platform/examples/synthetic_vault.rs) 或隔离测试夹具生成；所有样本、日志、截图与构建产物均不入库：

| 类别 | 本地路径（未入库产物） | 说明 |
| --- | --- | --- |
| KDBX 4.1 单密码样本 | `target/manual-acceptance/remote-password-v41.kdbx` | 合成主密码解锁、条件保存与 KeePassXC 互操作 |
| KDBX 4.0 复合凭据样本 | `target/manual-acceptance/remote-compound-v40.kdbx` | 合成主密码 + 本机密钥文件解锁、保存与离线缓存 |
| 本机合成密钥文件 | `target/manual-acceptance/synthetic-keyfile.key` | 仅保存在本机测试目录，验证本机授权与离线组合解锁 |
| macOS 本地 Release | `app/build/macos/Build/Products/Release/Keelune.app` | 由 `make build-macos-release` 生成，先重编 `libkeelune_facade.a` |
| Android 构建产物 | `app/build/app/outputs/flutter-apk/app-debug.apk`（或 Release APK） | 单 ABI `arm64-v8a`，`libkeelune_facade.so` 满足 16 KB 页对齐（`0x4000`） |
| 构建日志与评审截图 | `target/release-logs/`、`target/remote_shots/` | 保留当次构建日志与 `make shots` 无窗口评审截图，不提交入库 |

### 验收前必跑自动门禁

在执行人工验收的同一提交上依次运行并记录退出码与用例数（自动检查不能替代的边界见 [AGENTS.md](../AGENTS.md#检查通过不代表什么)）：

- `make check` 与 `make test`：架构门禁、UI 规范、Rust 全量单测/假平台流程与 Flutter 单测/交互测试全部通过。
- `make test-swift` 与 `make test-android`：正常解锁 macOS 登录钥匙串后运行 Swift 原生合约测试，并运行 Android Kotlin JVM 合约单测。
- `make build-macos-release` 与 `make build-android`（配置签名时跑 `make build-android-release`）：确认双端原生产物构建通过且单 ABI `arm64-v8a` 页对齐校验通过。

## 3. Dropbox App Key 配置（编译期默认与运行时自定义）

Dropbox OAuth 2.0 PKCE 使用公开 `client_id`（App Key），绝不向客户端配置或粘贴 `client_secret`。应用内无单独「设置 → 远端存储」分类或启用开关，支持以下两种配置方式：

1. **编译期内置默认**：在仓库根目录 `.env` 配置 `KEELUNE_DROPBOX_CLIENT_ID=<公开 App Key>` 后编译，应用内置该默认 App Key，点击 Dropbox 即可直接发起系统网页授权。
2. **运行时自定义覆盖**：在「打开密码库」/远端连接面板点击「自定义 Dropbox App Key…」，或打开「设置 → 高级 → 自定义 Dropbox App Key…」弹窗：
   - 复制只读回调地址 `keelune://auth/dropbox`，在 Dropbox 开发者后台（`App folder` 或 `Full Dropbox` 测试应用）登记到 Redirect URIs 并开启文件读写权限；
   - 输入自定义 App Key 并点击「保存」（自定义非空时优先于内置默认值；已配置自定义值时可点击「恢复默认」回退内置值）。
3. 缺少可用测试 Dropbox 应用时，停止 Dropbox 在线项验收并如实标记未执行。

## 4. WebDAV 人工验收清单

在 macOS（`Keelune.app`）与 Android 14+ 真机分别执行：

| 验收项 | 操作步骤 | 通过标准 | 状态 |
| --- | --- | --- | --- |
| 有效 TLS 与根目录扫描 | 在「打开密码库」添加有效 HTTPS WebDAV 连接。 | 系统证书校验通过；凭据存入安全存储后自动非递归列出根目录 `/` 下的文件夹与 `.kdbx`。 | `[ ]` 待执行 |
| 条件新建密码库 | 从远端空目录「在此新建密码库」或新建页「存储位置」选 WebDAV 新建库（含勾选生成本机密钥文件）。 | 发送 `PUT` + `If-None-Match: *`，同名目标拒绝覆盖；写后下载读回并认证解密通过才显示创建成功；密钥文件仅保存在本机。 | `[ ]` 待执行 |
| 失效 TLS 拦截 | 连接过期证书、自签名未信任证书或主机名不匹配的 HTTPS 地址。 | 握手失败并阻断连接，界面无忽略证书错误入口。 | `[ ]` 待执行 |
| 明文 HTTP 与降级拦截 | 分别输入公网 HTTP、局域网 HTTP 地址，并让受控 HTTPS `GET` 重定向到 `http://`。 | 全部被拒绝，不发出明文凭据，不跟随降级跳转。 | `[ ]` 待执行 |
| 跨源重定向剥离凭据 | 让受控 HTTPS `GET` 302 跳转至另一受控 HTTPS 源（测试服务端仅记录头是否存在，不记录头值）。 | 跨源目标未收到原 `Authorization` 头。 | `[ ]` 待执行 |
| 下载、密码与复合解锁 | 单击浏览列表中的 KDBX 4.1 与 KDBX 4.0 样本，分别用主密码及主密码 + 本机密钥文件解锁。 | 下载遵守 32 MiB 预算；两种样本均正常解锁；密钥文件字节不经 HTTP 发送。 | `[ ]` 待执行 |
| 条件保存（`If-Match`） | 编辑合成条目并保存（或修改合成库主密码并保存）。 | `PUT` 携带强 `If-Match`；写后读回并认证解密通过才提示「已保存到来源」。 | `[ ]` 待执行 |
| 并发外部修改冲突 | 在 Keelune 打开后，先用另一客户端改写远端文件，再在 Keelune 点击保存。 | 服务端返回 `412`，映射为外部修改冲突；远端新内容未被覆盖，本地未保存草稿完整保留。 | `[ ]` 待执行 |
| 弱 ETag 或无 ETag 只读 | 打开服务端返回 `W/` 弱标签或无 `ETag` 的 `.kdbx` 样本。 | 自动标记为只读，所有写入口均被 Rust 阻断。 | `[ ]` 待执行 |
| 离线密文缓存只读打开 | 在线成功解锁一次后断开网络，从恢复卡片选择只读打开离线缓存（含复合凭据库）。 | 配合本机密钥文件正常只读解锁；全部编辑、结构与库设置写操作被阻断；恢复联网后不自动升级为可写，须重新读取远端来源。 | `[ ]` 待执行 |
| 重新授权与重启保留 | 在连接菜单更新 WebDAV 凭据；退出并重启应用。 | 更新凭据保留原 `connection_id` 并自动重查；重启后 `finish_sweep` 不误删有效连接凭据。 | `[ ]` 待执行 |

## 5. Dropbox 人工验收清单

在 macOS 与 Android 14+ 真机分别执行：

| 验收项 | 操作步骤 | 通过标准 | 状态 |
| --- | --- | --- | --- |
| App Key 覆盖与活动库保护 | 验证内置默认 `KEELUNE_DROPBOX_CLIENT_ID` 直接授权；在「自定义 Dropbox App Key…」测试空白/非法格式、保存自定义值、解锁 Dropbox 库后尝试修改或恢复默认。 | 非法格式报字段错误并保留输入；自定义值覆盖内置值，「恢复默认」回退内置值；已解锁 Dropbox 库时拒绝修改并提示先锁定当前密码库；均为空时隐藏失效入口并引导配置。 | `[ ]` 待执行 |
| macOS 系统网页授权 | 在 macOS 点击添加 Dropbox 并完成网页授权。 | `ASWebAuthenticationSession` 回调 `keelune://auth/dropbox`，令牌写入安全存储后自动列出根目录 `/`。 | `[ ]` 待执行 |
| Android 系统网页授权 | 在 Android 14+ 真机点击添加 Dropbox 并完成授权。 | Custom Tabs 完成授权并回到原宿主 Activity，Rust 校验 `state` 与 PKCE 换取令牌成功。 | `[ ]` 待执行 |
| 授权取消与回调错配 | 在授权页主动点击取消；在受控环境中触发 `state` 或协议错配回调。 | 取消安静返回且不创建连接；错配回调被 Rust 拒绝。 | `[ ]` 待执行 |
| 条件新建密码库 | 从空目录「在此新建密码库」或新建页选 Dropbox 创建密码库。 | `POST /2/files/upload` 携带 `mode: "add"`、`autorename: false`、`strict_conflict: true`；同名冲突拒绝覆盖与自动改名；写后下载读回验证通过。 | `[ ]` 待执行 |
| 多页目录浏览与解锁 | 浏览超过单页游标的合成目录，下载并解锁 KDBX 4.1 与 4.0（配本机密钥文件）样本。 | 游标分页完整，单选进入解锁表单，复合凭据正常解锁。 | `[ ]` 待执行 |
| 条件上传与 `409` 冲突 | 正常编辑保存；再由另一客户端先改写远端同一文件后触发保存。 | 正常保存使用 `update(rev)` + `autorename: false` + `strict_conflict: true` 并完成读回认证；并发冲突按类型化路径冲突 `409` 阻断覆盖并保留草稿。 | `[ ]` 待执行 |
| `401` 刷新与二次失败收敛 | 令访问令牌过期后发起请求；再令刷新后重试仍返回 `401`。 | 首次 `401` 刷新并先持久化新令牌再单次重试；二次 `401` 停止循环并进入 `AuthExpired` 恢复卡片（若存在有效缓存则同时提供只读打开缓存）。 | `[ ]` 待执行 |
| 同账户与异账户重新授权 | 对已有连接分别使用原测试账户和另一测试账户重新授权。 | 同账户保留 `connection_id` 并重查；异账户被拒绝且不替换原连接。 | `[ ]` 待执行 |

## 6. 独立客户端互操作与故障恢复清单

| 验收项 | 操作步骤 | 通过标准 | 状态 |
| --- | --- | --- | --- |
| 远端新建库互操作 | 用 KeePassXC 打开 Keelune 在 WebDAV 与 Dropbox 条件新建的密码库（含复合凭据库）。 | KeePassXC 正常解锁 KDBX 4.1 新库，库名、初始结构与复合凭据完全一致。 | `[ ]` 待执行 |
| 双向编辑保存互操作 | 用 KeePassXC 打开 Keelune 条件保存后的 KDBX 4.0 / 4.1 样本核对字段、历史与附件；再在 KeePassXC 修改保存后用 Keelune 重新读取解锁。 | 双向往返无字段、保护位、TOTP、历史或附件丢失。 | `[ ]` 待执行 |
| 写入中断与 `PostUncertainCheck` | 由受控服务器在条件写入时分别模拟发送后断连、超时、`5xx`（分别构造服务端实际已落盘候选、仍为原件、留下截断异内容、读回继续失败四种场景）。 | 不自动重传候选；先执行 `PostUncertainCheck`：等于候选则确认成功，等于原件则确认未写入，截断/异内容报冲突或损坏，读回失败保持不确定状态。 | `[ ]` 待执行 |
| 锁库、切库与退出撤销 | 在远端下载、网页授权或条件保存进行中分别触发手动锁定、切库或退出应用。 | 已排队未领取的写请求不发出；迟到回执被 Rust 按 `epoch` 撤销，不污染新会话或误报成功。 | `[ ]` 待执行 |
| 诊断日志脱敏审计 | 开启诊断日志跑完上述成功与失败流程，导出 JSONL 逐行检查。 | 仅含白名单事件、`vault_id`、`Http`/`Tls` 整数码；零 URL、路径、请求/响应头、授权码、令牌、密码或条目明文。 | `[ ]` 待执行 |

## 7. 签收记录要求

每项完成后在状态列更新实际结果，并注明受测提交哈希、操作系统版本、受测构建（macOS `Keelune.app` Release / Android `arm64-v8a` APK）、WebDAV 服务端名称与版本及 KeePassXC 版本。发现失败时记录首个被违反的契约与白名单错误码，绝不在记录中粘贴凭据或原始 HTTP 报文；未执行项保持「待执行」，不得标为通过。
