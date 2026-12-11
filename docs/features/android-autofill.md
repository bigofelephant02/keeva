# Android 系统自动填充设计（`AutofillService` + `CredentialProviderService`）

产品行为见[产品清单](../product.md)。分层约束见[架构边界](../architecture.md)，宿主能力边界见[Android 宿主设计](android-host.md)。

| 术语 | 定义 |
| --- | --- |
| `AutofillService` | Android 系统表单自动填充服务，覆盖应用与浏览器登录框、键盘内联建议及用户名/密码/TOTP 填充。 |
| `CredentialProviderService` | Android 14+ 系统凭据提供者服务（`androidx.credentials`），向系统选择器提供密码凭据（不含 Passkey）。 |
| 两阶段释放 | 查询阶段只返回标题、用户名摘要与一次性令牌；用户选择或确认后才按令牌单次释放明文凭据。 |
| 受信任浏览器白名单 | Rust `keelune_core` 独占维护的浏览器包名与正式证书指纹表。OS 用该表校验网页来源，Rust 判定匹配。 |
| 目标来源（`target_label`） | 经校验的网页 `origin`（`scheme://host[:port]`）或应用包名，在来源确认界面向用户明示。 |

## 1. 接入范围与只读边界

1. **双服务只读接入**：同时注册 `KeeluneAutofillService`（`BIND_AUTOFILL_SERVICE`，支持 Inline Suggestion）与 `KeeluneCredentialProviderService`（`BIND_CREDENTIAL_PROVIDER_SERVICE`，仅声明 `TYPE_PASSWORD_CREDENTIAL`，不声明 Passkey）。
2. **只读不写库**：`AutofillService.onSaveRequest` 与 `CredentialProviderService.onBeginCreateCredentialRequest` 不写入密码库；后者直接返回不支持异常。
3. **自填充拦截**：Rust 对宿主自身包名 `tech.taicheng.keelune` 直接返回空结果，宿主不重复判断。

## 2. 层级边界与通道隔离

| 层 | 职责 | 禁止项 |
| --- | --- | --- |
| `keelune_core`（`autofill::system`） | 严格匹配、浏览器包名与签名白名单、自填充排除、字段优先级、来源解析、HTTPS 防降级、候选摘要、TOTP 计算、确认与单次释放、`epoch/generation` 及超时撤销。 | 平台 `cfg`、`unsafe`、Android SDK 类型、读取未保存草稿。 |
| `keelune_facade`（FRB + `android_autofill_jni`） | 转换类型化请求与 JNI 数据；向 OS 提供 Rust 白名单 JSON；用 `Zeroizing<String>` 承载释放明文并在写入 `JString` 后立即清零。 | 业务匹配、确认判定、流程分流、明文日志。 |
| Android 宿主（`KeeluneAutofillService`、`KeeluneCredentialProviderService`、`AutofillActivity`、`AssistStructureParser`、`SystemFillBridge`） | 提取字段提示与 OS 来源事实，调用类型化 Rust 入口，构造摘要响应，提交填充结果并回报类型化事实。专用通道 `keelune/system_fill` 与通用平台通道隔离。 | 在摘要响应中放入密码或 TOTP；在通用平台通道登记填充业务方法；自行匹配来源或推断确认状态。 |
| Flutter（`autofillMain`、`AutofillFlowPage`、`AutofillSettings`、`android_fill_bridge.dart`） | 呈现 Rust 的解锁、候选、来源确认与完成状态，提交用户选择，展示服务启用状态与系统设置跳转。 | 存储凭据、解析 KDBX、匹配来源、判定过期或自行重试释放。 |

```mermaid
flowchart LR
    os["Android Autofill / Credential Manager"] <--> svc["KeeluneAutofillService / KeeluneCredentialProviderService"]
    svc -->|类型化请求| core["keelune_core::autofill::system"]
    svc -->|PendingIntent 仅含摘要与 token| act["AutofillActivity"]
    act <-->|请求与回执| core
    core <-->|状态与用户决定| ui["Flutter AutofillFlowPage"]
    ui <-->|提交结果与回执| act
```

## 3. 严格匹配规则

1. **已提交快照**：只检索已提交 `Database` 并排除回收站（`trash_groups`），不读取未保存草稿。
2. **原生应用匹配（`App`）**：检查标准 `URL` 与非保护自定义字段（含 `KP2A_URL`、`KP2A_URL_*`、`AndroidApp`）中以 `androidapp://`（忽略大小写）开头的值。规范化包名精确等于 `app_id` 时记为 `MatchLevel::App`，`requires_confirmation = false`。
3. **受信任网页匹配（`Host` / `Site`）**：
   - 浏览器证书指纹取自 [Google 官方清单](https://www.gstatic.com/gpm-passkeys-privileged-apps/apps.json)，Rust 在 `TRUSTED_ANDROID_BROWSERS` 中只保留已核实的正式签名，宿主经 JNI 读取同一份 JSON 交由 `CallingAppInfo.getOrigin` 校验。
   - 仅当 `web_origin_verified_by_os == true` 或 `app_id` 命中 `TRUSTED_ANDROID_BROWSERS`（且签名匹配）时，才使用 `web_domain` / `web_scheme`（仅 `http` / `https`）构造 `matching::Target`。非可信应用上报的 `web_domain` 不参与自动匹配。
   - `matching::Target::classify` 严格拦截 `https://` 条目向 `http://` 页面降级填充；命中 `Exact` 记为 `Host`，命中 `Domain` 记为 `Site`，`requires_confirmation = false`。
4. **手动搜索与跨源确认（`Manual`）**：`search` 非空时检索非保护 `Title`、`UserName`、`URL`，仍遵守字段集合与 HTTPS 防降级。已自动匹配当前目标的条目保持原级别；其余候选记为 `MatchLevel::Manual` 且 `requires_confirmation = true`。
5. **字段约束与排序**：`CredentialProviderService` 要求用户名与密码均非空；`AutofillService` 的 `UsernamePassword` 允许按最小非空字段释放，`Totp` 仅保留含有效 `otp` 配置的条目。候选按 `App > Host > Site > Manual` 及小写标题稳定排序，上限 24 条。

## 4. 两阶段释放、撤销与安全边界

1. **一次性令牌**：Rust 为每条候选签发 128 位随机 `entry_token`（`SystemFillState` 上限 64 条，单调时钟 60 秒窗口）。系统服务响应体只含标题、用户名摘要与 `entry_token`，不提前读取密码或 TOTP。
2. **解锁衔接与确认绑定**：锁库时服务返回单个认证入口，由 `AutofillActivity` 拉起主密码或生物识别解锁并由 Rust 自动重查候选。需确认的条目由 Rust 发布确认状态，Flutter 收集用户决定后交回 Rust；可变 `PendingIntent` 不携带预确认布尔值，空回执或未知回执不视为成功。
3. **撤销与清零**：锁库、切库、退出（`epoch` 推进）、保存写回（`generation` 推进）、60 秒超时或单次消费后，令牌立即作废。释放明文全程置于 `Zeroizing<String>`，JNI 临时缓冲在构造 `JString` 后立即清零，不写入任何日志。

## 5. 真机人工验收项

- 在 Android 14+ 系统设置中启用 Keelune 自动填充服务与凭据提供者。
- 验证原生应用（`androidapp://<pkg>`）锁库解锁填充、已解锁直接填充与手动搜索后的来源确认。
- 验证白名单浏览器自动匹配，以及 `http://` 页面对 `https://` 条目的防降级拒绝。
- 验证 Android 14+ Credential Manager 选择器展示候选、认证与回填。
- 验证锁库、切库或超过 60 秒后点击旧建议卡片不会释放凭据。
