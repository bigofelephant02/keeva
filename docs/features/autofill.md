# Chrome 自动填充设计（macOS）

产品行为见[产品清单](../product.md)。交互基线见统一 H5 的[自动填充](../../design/keelune-review.html#autofill)与[设置](../../design/keelune-review.html#settings)。分层约束见[架构边界](../architecture.md)，界面规范见[UI 标准](../ui.md)。

| 术语 | 定义 |
| --- | --- |
| 自动填充 | Chrome 扩展按用户手势填写网页登录框或验证码输入框。 |
| 桥接进程 | Chrome Native Messaging 启动的 macOS Swift 辅助进程，仅转发字节帧。 |
| 注册域名 | 公共后缀加左侧紧邻一段域名（`eTLD+1`）。 |
| 网页来源（`origin`） | 协议、主机名与端口组成的浏览器来源标识。 |
| 两阶段释放 | 第一阶段仅返回候选摘要与不透明令牌；第二阶段按用户选择释放最小必要字段。 |
| 配对 | 用户在主窗口确认信任某个 Chrome 扩展实例并双向固定公钥。 |

## 1. 通信路径与最小权限

macOS Chrome 扩展采用 Manifest V3。`content_scripts` 匹配 `http://*/*` 与 `https://*/*`（`all_frames: true`）。`permissions` 仅声明 `activeTab`、`webNavigation`、`storage` 与 `nativeMessaging`，不申请 `<all_urls>`，也不声明 `host_permissions` 或 `web_accessible_resources`。注入控件通过生成产物 `ui_assets.g.js` 内联样式与品牌图标，不向宿主网页暴露静态资源路径。

Chrome 通过原生消息通道启动应用包 `Contents/Helpers/` 内的桥接进程。桥接进程以四字节长度帧转发 `stdin/stdout` 与共享 IPC 目录（`~/Library/Caches/tech.taicheng.keelune.ipc/`，权限 `0700`）Unix 域套接字之间的密文字节；主应用与桥接进程均启用 Hardened Runtime 并采用同一叶证书签名。

## 2. 层级边界

| 层 | 职责 | 禁止项 |
| --- | --- | --- |
| `keelune_core` | 协议编解码、版本与能力位协商、Noise 端到端加密与配对状态、网址匹配与搜索、两阶段最小字段释放、TOTP 计算、网页扫码绑定、解锁续接、`epoch` 撤销与外观同步。 | 平台 `cfg`、`unsafe`、套接字 I/O、异步运行时、读取未保存草稿。 |
| `keelune_platform` | 定义本地 IPC 与窗口激活原子能力、`Effect` 与 `Outcome`。 | 出现[平台层禁用词](../architecture.md#禁止出现在平台层的内容)。 |
| `keelune_facade` | 暴露开关、配对确认、已配对客户端列表、撤销及网页扫码绑定确认的 FRB 视图与意图。 | 业务匹配、加解密或释放判定。 |
| Flutter | 呈现自动填充设置、配对确认、已配对列表、解锁界面与网页扫码绑定确认框。 | 存储配对密钥、解析扩展协议载荷、决定凭据释放。 |
| macOS 平台层 | 监听共享 IPC 目录套接字，校验对端 UID、程序标识、Hardened Runtime 标志、IPC 目录权限与同叶证书 SHA-1 指纹，执行 `activateWindow`。 | 解析业务载荷、保存配对或会话状态、接触明文凭据。 |
| 桥接进程 | 转发 Chrome 原生消息长度帧与本地套接字字节；主应用未运行时仅回报断开。 | 业务判断、加解密、缓存业务消息或读取 KDBX。 |
| Chrome 扩展（[chrome](../../extensions/chrome/)） | 识别表单字段与页面 `origin`，发起 Noise 握手与请求，维护当前标签页内存级同源接力。 | 持久化明文凭据、自行判定网址匹配、无手势静默填充或静默截图。 |

```mermaid
flowchart LR
    chrome["Chrome 扩展"] <--> helper["桥接进程"]
    helper <--> mac["macOS 平台层（本地 IPC 套接字）"]
    mac <--> host["宿主 Effect/Outcome 循环"]
    host <--> core["keelune_core"]
```

## 3. 平台原子能力

Chrome 自动填充仅使用 `localIpcListen`、`localIpcStop`、`localIpcSend`、`localIpcClose`（对应 `localIpcConnected`、`localIpcMessage`、`localIpcDisconnected` 事件）与 `activateWindow`。完整签名、对端身份校验规则及禁用词约束见[架构边界](../architecture.md#能力清单)与[平台合约测试](../../crates/keelune_platform/tests/contract.rs)。平台只持有系统连接句柄并原样转发字节与回执，不保存会话或配对状态。

## 4. 信任、加密与协议能力

### 4.1 进程校验与 Noise 配对

- macOS 平台层在接受本地套接字连接时核验桥接进程的用户 UID、程序标识、Hardened Runtime 标志、共享 IPC 目录权限及同叶证书 SHA-1 指纹。
- 仅当用户主动点击扩展操作时，扩展才发起首次配对；主窗口弹窗提示用户确认（意外弹窗须拒绝）。
- 确认后，Rust 与扩展基于 `X25519` + AEAD（Noise `v1` 协议与扩展侧 WASM）双向固定对端静态公钥；后续重连双向核对公钥。若主应用静态公钥变更（例如重装或重置安全存储），扩展在握手第 2 步立即终止并提示「Keelune 主机身份已变更」，仅在用户显式点击「重置并重新配对」后轮换本地密钥并重新在主窗口确认配对。
- 配对密钥仅存入本机安全存储，不写入 KDBX。用户可在设置中单独撤销任一客户端，Rust 立即拒绝已撤销公钥的新请求。

### 4.2 协议能力位协商

- 握手消息携带协议版本（`v1`）与能力位掩码，会话仅启用两端能力交集，不向旧客户端静默授予新能力。
- 能力位 `1–15` 为只读查询、凭据释放、TOTP 与外观同步；能力位 `16` 为网页扫码绑定（总掩码 `31`），未协商该位时拒绝扫码写入请求。

### 4.3 网页扫码绑定（能力位 16）

扩展仅在用户从工具栏或扩展快捷键主动触发时，依赖 `activeTab` 调用 `captureVisibleTab` 截取当前可见标签页（无需 macOS 屏幕录制权限，页面内注入按钮不可静默触发）。扩展不解码 `otpauth://`，图片不落盘、不写日志，按以下有界预算分片加密上传：

| 预算项 | 硬上限 |
| --- | --- |
| Noise 密文 / 明文单包 | 65,535 字节 / 65,519 字节 |
| 本地 IPC 单帧 / 排队帧 | 96 KiB / 16 帧 |
| 原始图片单片 / 单次总计 | 32 KiB / 2 MiB（最多 64 片） |
| 图像长边缩放 / 上传超时 / 流控 | 最多 2048 px / 15 秒 / 最多 4 个在途确认（每连接单活动采集） |

Rust 独立核对声明字节与累计分片，拒绝乱序、重片、缺片与超限，并在结束、取消或断连时立即释放图像缓冲。

状态流转固定为：`Uploading → Decoding → PendingMainWindowConfirm → Saving → ReadbackVerified → Released`（异常终态为 `Cancelled / Failed / Rejected`）：

1. **校验与确认**：请求绑定原始网页 `Context`、连接 ID、请求 ID 与当前密码库 `epoch/snapshot`。锁库时走解锁续接并重验来源；当前库只读、存在未保存编辑草稿或保存进行中时直接拒绝，不覆盖用户草稿。Rust 在会话锁外识别二维码后请求 `activateWindow`，在主窗口展示来源、发行方、账户与预览（不向 Flutter 或扩展暴露原始 TOTP 密钥）；覆盖既有 TOTP 须二次确认。
2. **保存与唯一快照续接**：「保存并填充」复用写前核对、替换与认证读回事务。常规保存推进 `snapshot` 时会撤销所有旧自动填充请求；Rust 仅对本次认证读回产生的新快照原子续接该唯一绑定请求（锁库 `epoch` 变化、切库、其他保存、页面导航、断连或超时仍立即撤销）。认证读回通过后，Rust 从新快照计算当前验证码并仅向原请求单次释放，保存结果与回填结果分开回报。

### 4.4 外观同步与两阶段释放

- **外观同步**：配对连接建立及客户端切换配色、深浅色、图标或材质时，Rust 推送渲染配置；扩展仅缓存最近一次外观用于离线兜底，不修改宿主网页自身样式。
- **两阶段最小字段释放**：
  1. 查询阶段仅返回 `entryToken`、非保护标题与用户名、匹配级别及是否含 TOTP，绝不含密码、验证码或种子密钥。
  2. 释放阶段重新校验配对、解锁状态、网页 `origin` 与 `epoch/generation`，并按表单需求仅释放最小字段（仅用户名、仅密码、用户名加密码或单次 TOTP），绝不向仅用户名表单释放密码。
  3. 锁库、切库、关闭主窗口锁库或退出时推进 `epoch`，立即作废全部待释放令牌与挂起请求，且拒绝跨 `origin` 复用令牌。

> [!WARNING]
> Rust 无法追回已释放给网页的明文凭据；跨站或跨域名确认前，扩展必须向用户明示真实目标来源。

## 5. 匹配、接力与系统清单

- **网址匹配与防降级**：仅检索当前库已提交快照并排除回收站；按标准 `URL` 字段优先精确主机名匹配，其次同注册域名（`eTLD+1`）匹配，`localhost` 与 IP 按端口区分。严格禁止将 `https://` 条目自动填入 `http://` 页面。
- **嵌入式框架（`iframe`）**：扩展同时上报 `topOrigin` 与 `frameOrigin`；两者同源或同属一个 `eTLD+1` 时按 `frameOrigin` 自动匹配，跨站 `iframe` 必须拒绝或经用户显式确认目标来源。
- **手动搜索与同源接力**：手动搜索匹配非保护标题与用户名，跨域名选择须经用户二次确认（确认仍不可绕过 HTTPS→HTTP 防降级）。两步登录时，扩展仅在当前标签页内存短时保留绑定 `origin` 的不透明条目标识用于下一页候选排序，不缓存密码或免验授权；切源、关页、锁库、切库或超时即清除。
- **验证码复制与解锁续接**：复制验证码时由 Rust 请求 `clipboardWrite(concealed: true)` 并在到期后执行 `clipboardClearIfToken`。锁库收到请求时，Rust 保留单个挂起请求并调用 `activateWindow`，解锁后重验客户端与来源再返回候选摘要。
- **主机清单登记**：macOS 安装包向 `/Library/Google/Chrome/NativeMessagingHosts/tech.taicheng.keelune.json` 写入允许的扩展来源与桥接进程绝对路径，应用内开关仅启停本地 IPC 监听；升级与卸载处理见[用户指南](../user-guide.zh-CN.md#升级与卸载)。

## 6. 验收门禁

> [!IMPORTANT]
> 自动测试与实机验收全程只使用合成密码库与合成凭据；`make test` 与 `make test-extension` 不能替代 macOS 与真实 Chrome 实机验收。

| 验证层 | 覆盖内容 |
| --- | --- |
| 假平台与协议互操作（`make test`、`make test-extension`） | 协议版本与能力位协商、Noise 握手与公钥固定、主机名/`eTLD+1`/HTTPS 防降级、跨站 `iframe` 与手动搜索确认、两阶段最小字段释放、网页扫码分片预算与唯一快照续接、解锁续接及锁库/切库撤销。 |
| 平台合约与安装包检查（`make test-rust`、`make test-package-macos`） | 双向核对能力清单与 Swift/Dart 通道、禁用词筛查、安装包解包核对桥接进程与 Native Messaging 清单路径。 |
| macOS 与 Chrome 实机人工验收 | 验证安装包系统级清单与用户级旧清单优先级、首次主动配对与重连、对端签名校验、多类登录表单与同源两步登录接力、锁库唤醒与 Touch ID 解锁续接、网页扫码绑定回填、敏感剪贴板到期清理及外观同步。 |
