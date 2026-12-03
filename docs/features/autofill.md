# Chrome 自动填充设计（macOS 第一期）

正式接入状态与用户行为见[产品清单 §12](../product.md#12-chrome-自动填充)及[功能清单](../product.md#1-功能清单)。交互走查见统一 H5 的[自动填充](../../design/keelune-review.html#autofill)和[设置](../../design/keelune-review.html#settings)。分层约束见[架构边界](../architecture.md)，控件规则见[自动填充界面](../ui.md#chrome-自动填充)。

| 术语 | 定义 |
| --- | --- |
| 自动填充 | Chrome 扩展按用户指令填写网页表单。 |
| 限时验证码（TOTP） | Rust 按当前时间计算的一次性验证码。 |
| 桥接进程 | Chrome 启动的本机字节转发进程。 |
| 注册域名 | 公共后缀加上左侧紧邻的一段域名。标识为 `eTLD+1`。 |
| 网页来源（`origin`） | 浏览器用协议、主机名和端口标识的来源。 |
| 两阶段释放 | Rust 先给出候选摘要。Rust 再按用户选择释放单条凭证。 |
| 配对 | 用户确认某个 Chrome 扩展客户端可信。 |
| 待释放令牌 | Rust 为一次候选选择签发的不透明标识。 |
| 挂起请求 | Rust 保留的一次等待解锁的请求。 |

## 1. 通信路径

macOS 上的 Chrome 扩展采用清单版本 3（MV3）。Chrome 通过原生消息通道启动桥接进程。桥接进程连接 App Group 本地套接字。`Release.entitlements` 保留 macOS 应用沙箱。

## 2. 层级边界

| 层 | 职责 | 禁止项 |
| --- | --- | --- |
| `keelune_core` | Rust 编解码自有协议。Rust 协商版本和能力。Rust 处理端到端加密和配对状态。Rust 执行网址匹配和搜索。Rust 管理两阶段和最小字段释放。Rust 计算 TOTP。Rust 管理解锁续接和请求撤销。Rust 生成 Chrome 的原生消息主机清单。Rust 同步当前主题配置。 | 平台条件编译、`unsafe`、套接字、异步运行时、读取未保存草稿。 |
| `keelune_platform` | 该层定义系统原子能力、`Effect` 和 `Outcome`。 | [平台层禁用词](../architecture.md#禁止出现在平台层的内容)。 |
| `keelune_facade` | 门面提供开关、目录授权和配对确认接口。门面提供配对列表和撤销接口。门面提供解锁状态。 | 业务判断、匹配、加密。 |
| Flutter | Flutter 显示设置开关和目录授权指引。Flutter 显示配对确认和配对列表。Flutter 显示解锁界面。 | 存储配对密钥、解析协议载荷、决定凭证释放。 |
| macOS 平台层 | 平台启动 App Group 的 Unix 套接字服务端。平台校验桥接进程身份。平台激活主窗口。平台处理目录书签和目录内的原子文件操作。 | 解析业务消息、保存会话或配对状态、读取明文凭证。 |
| 桥接进程 | 桥接进程是 macOS 构建中的 Swift 辅助目标。Keelune 打包该目标至 `Keelune.app/Contents/Helpers/`。该目标与主应用使用同一 App Group 签名配置。桥接进程转发 `stdin/stdout` 与套接字间的字节。Chrome 的消息帧以四字节长度开头。 | 业务判断、加密或解密、缓存业务消息、访问 KDBX。 |
| Chrome 扩展（`extensions/chrome/`） | 扩展识别实际表单和目标来源，提交所需字段及用户意图。扩展处理客户端加密与标签页内的同源接力。 | 持久化凭证或跨页缓存明文密码、自行决定网址匹配、静默填充。 |

```mermaid
flowchart LR
    chrome["Chrome 扩展"] <--> helper["桥接进程"]
    helper <--> mac["macOS 平台层（App Group 套接字）"]
    mac <--> host["宿主 Effect/Outcome 循环"]
    host <--> core["keelune_core"]
```

Chrome 扩展和 Rust 在两端处理加密。
认证完成后，中间层只转发业务密文。
宿主原样转交不透明令牌和系统回执。

## 3. 平台原子能力

平台通过以下操作和事件连接 Rust 与 macOS。接口和合约见[平台能力清单](../architecture.md#能力清单)和[平台合约测试](../../crates/keelune_platform/tests/contract.rs)。

| 能力组 | 操作 | 事件 |
| --- | --- | --- |
| 本地进程间通信 | `localIpcListen(endpoint)`、`localIpcStop(endpoint)`、`localIpcSend(connectionId, bytes)`、`localIpcClose(connectionId)` | `localIpcConnected(connectionId, peer)`、`localIpcMessage(connectionId, bytes)`、`localIpcDisconnected(connectionId)` |
| 窗口激活 | `activateWindow` | 无 |
| 包内辅助程序 | `bundleExecutablePath(name)` | 无 |
| 目录授权和文件 | `pickDirectory(suggestedPath)`、`writeDirectoryFile(dirRef, fileName, bytes)`、`deleteDirectoryFile(dirRef, fileName)` | 无 |

平台复用 `releaseReference` 释放目录引用。
平台只在已授权目录内操作指定文件。
能力名称和参数只表达系统语义。
每项能力只执行一次系统操作。
平台只持有系统句柄。
平台返回系统结果或类型化错误。
各平台按清单和合约独立实现能力。

## 4. 信任、加密与撤销

### 进程身份和配对

- macOS 平台层核对桥接进程的用户标识。
- macOS 平台层核对桥接进程的开发团队签名。
- Rust 要求用户确认六位配对码。
- Rust 与扩展使用 `X25519` 协商密钥。
- Rust 与扩展使用带关联数据的认证加密（AEAD）。
- Rust 将配对密钥存入本机安全存储。
- Rust 不在 KDBX 中保存配对数据。
- 配对绑定本机客户端。每次释放另外检查当前库及其会话。
- 用户可在设置中撤销单个客户端。
- Rust 拒绝已撤销客户端的新请求。

### 协议版本

- 握手消息包含版本号和能力位。
- 第一版（`v1`）支持查询、单条凭证释放和 TOTP。
- 第一版不提供写入能力。
- 后续协议扩展须协商版本和能力。

### 外观同步

配对连接建立后，Rust 通过已协商的协议发送客户端外观。客户端改变配色、深浅色、图标或材质时，更新扩展使用的外观。扩展仅保存上次成功同步的外观值。断开连接时沿用这些值。首次尚未收到外观时使用应用默认外观，并跟随系统深浅色。重新连接后以客户端当前值为准。

外观消息独立于库解锁和凭证释放，只含渲染所需的设置。扩展不提供独立外观、跟随开关或修改客户端外观的命令。外观只作用于扩展控件，网页自身样式保持原样。

### 两阶段释放

- 第一阶段，Rust 只返回候选摘要。
- 摘要含待释放令牌 `entryToken`。
- 摘要含未受保护的标题和用户名。
- 摘要标明匹配级别及是否有 TOTP。
- 摘要不含密码、验证码或验证码密钥。
- 第二阶段，用户选择一个候选和一个最小字段请求。
- Rust 再检查配对、解锁状态和目标网页来源。
- Rust 检查令牌对应的 `epoch/generation`。
- Rust 按本次表单和动作执行最小字段释放：仅用户名、仅密码、用户名和密码，或单次验证码。
- Rust 不把密码释放给仅用户名表单，也不释放整批凭证或验证码密钥。

> [!WARNING]
> Rust 无法收回已释放的凭证。

- 锁定、切库或退出时，Rust 作废待释放令牌。
- Rust 在同一事件中作废挂起请求。
- Rust 在批准关闭主窗口时锁定密码库。
- Rust 推进 `epoch` 来撤销旧会话结果。
- Rust 不接受其他网页来源重用待释放令牌。

## 5. 匹配、接力与平台操作

### 网址匹配

- Rust 只读取当前密码库中已提交的内容。
- Rust 排除回收站中的条目。
- Rust 使用标准 `URL` 字段匹配目标网页。
- Rust 优先匹配完全相同的主机名。
- Rust 使用公共后缀表判断注册域名。
- 同注册域名的结果排在精确主机名之后。
- Rust 不把 HTTPS 条目的凭证填入 HTTP 网页。
- Rust 按端口区分 `localhost` 和 IP 地址的目标。

### 嵌入式网页

- 扩展从 Chrome 读取实际的网页来源。
- 扩展上报顶层 `topOrigin` 和目标 `frameOrigin`。
- 两个来源相同或同属一个注册域名时，Rust 按 `frameOrigin` 匹配。

> [!WARNING]
> Rust 不直接授权跨站的嵌入式网页（`iframe`）。
> Rust 拒绝请求，或要求用户确认目标来源。
> 扩展须在确认前显示目标来源。

### 手动搜索与跨域名确认

Rust 在当前库中搜索未受保护的标题和用户名。手动搜索沿用两阶段释放。跨域名选择须显示目标来源，并将用户的二次确认交给 Rust。确认不能解除从 HTTPS 到 HTTP 的限制。

### 同源接力

扩展只在当前标签页的内存中短时保留所选条目的不透明标识。接力记录绑定实际 `origin`。扩展不保存密码、验证码或任何可跨页直接释放凭证的授权。

同源下一页识别到密码或验证码字段时，扩展用此标识关联候选。Rust 仍为当前请求验证目标来源、字段和 `entryToken`。用户可切换账号。切换来源、关闭标签页、锁库、切库或超时均自动清除接力记录。切库后旧会话的令牌失效。此记录仅用于候选排序。扩展不提供手动清除入口。

### 验证码与剪贴板

Rust 在请求时计算当前验证码。填写只释放本次验证码。复制时，Rust 请求 `clipboardWrite` 并传入 `concealed: true`。到设置的期限后，Rust 请求 `clipboardClearIfToken`。平台仅清除仍匹配该令牌的内容。

### 解锁续接

已锁定时，Rust 保留一次挂起请求，并请求 `activateWindow`。解锁成功后，Rust 重新核对当前客户端、目标来源和库会话，再生成候选。后续释放仍须用户选择。取消、切库或超时会作废挂起请求。桥接进程遇到应用未运行的错误时，只向扩展返回断开状态。

### 清单写入与清理

用户通过系统面板授权 `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/`。Rust 保留目录授权书签，生成包含允许的扩展来源及桥接进程路径的原生消息主机清单。平台在授权目录内原子写入指定文件。关闭功能时，Rust 请求停止本地通信，并通过目录引用清理 Keelune 自己的清单。已签名应用的目录授权、原子写入和清理均待实机验证。

## 6. 验收门禁

> [!IMPORTANT]
> 测试和实机验收只使用合成密码库和凭证。
> `make test` 不能替代 macOS 与 Chrome 实机验收。

| 验收方式 | 验证内容 |
| --- | --- |
| 假平台业务测试 | 测试协议协商、配对确认和端到端加密。测试主机名、注册域名和 HTTPS 降级限制。测试嵌入式网页和手动搜索。测试两阶段与最小字段释放（仅用户名不释放密码、仅密码、账密、单次验证码）及草稿隔离。测试 TOTP 计算和剪贴板清除。测试解锁续接及锁定或切库撤销。 |
| 平台合约测试 | 测试双向核对能力清单与 Swift、Dart 通道。测试核对能力名称的禁用词。 |
| macOS 与 Chrome 实机验收 | 验证沙箱内的目录授权及清单写入和清理。验证 Chrome 启动桥接进程。验证用户标识和签名校验。验证 6 种表单组合的单入口显示、焦点切换与两步登录跨页接力。验证改密、只读和禁用框不显示按钮。验证锁定时激活窗口及 Touch ID 解锁。验证跨站嵌入式网页未经授权不能填充。验证敏感剪贴板清除。验证首次离线、同步后断开、重连和客户端切换外观。 |

假平台通过同一宿主接口传入本地消息。
假平台测试不需要 macOS 或 Chrome。
本设计不表示任何验收项目已通过。
