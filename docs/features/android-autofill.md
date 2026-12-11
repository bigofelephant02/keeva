# Android 系统自动填充设计（`AutofillService` + `CredentialProviderService`）

> [!IMPORTANT]
> 2026-12-10 已确认本节的目标分层。
> 本轮迁移完成前，不据此声称实现已收敛。

正式接入状态与用户行为见[产品清单 §12](../product.md#android-系统自动填充)及[功能清单](../product.md#1-功能清单)。分层约束见[架构边界](../architecture.md)，Android 宿主总览见[Android 宿主设计](android-host.md)。

| 术语 | 定义 |
| --- | --- |
| `AutofillService` | Android 系统表单自动填充服务，支持应用与浏览器登录框、键盘内联建议、用户名/密码/TOTP 填充。 |
| `CredentialProviderService` | Android 14+ 系统凭据提供者服务（`androidx.credentials`），向系统凭据选择器提供密码凭据（不含 Passkey）。 |
| 两阶段释放 | 查询阶段只返回条目标题与用户名摘要及一次性令牌；用户选择或完成确认后才按令牌单次释放明文凭据。 |
| 受信任浏览器白名单 | 由 Rust `keelune_core` 独占维护的包名与正式签名表。OS 使用签名表校验来源，Rust 判定自动匹配。 |
| 目标来源（`target_label`） | 经校验的网页 origin（`scheme://host[:port]`）或应用包名，供来源确认弹窗向用户明确展示。 |

## 1. 接入范围与只读边界

1. **双框架只读接入**：
   - 同时注册 `KeeluneAutofillService`（`BIND_AUTOFILL_SERVICE`，支持 Inline Suggestion 内联建议）与 `KeeluneCredentialProviderService`（`BIND_CREDENTIAL_PROVIDER_SERVICE`，仅声明 `android.credentials.TYPE_PASSWORD_CREDENTIAL`，不声明 Passkey）。
   - **只读不写库**：`AutofillService.onSaveRequest` 与 `CredentialProviderService.onBeginCreateCredentialRequest` 不写入密码库；后者明确返回不支持异常。
   - **自填充拦截**：Rust 对 `tech.taicheng.keelune` 返回空结果。宿主不再独立判断自填充。

## 2. 层级边界与通道隔离

| 层 | 职责 | 禁止项 |
| --- | --- | --- |
| `keelune_core`（`autofill::system`） | 严格匹配、包名与签名白名单、自填充排除、字段优先级、来源解析、HTTPS 防降级、候选摘要、TOTP 计算、确认及单次释放流程、`epoch/generation` 与超时撤销。 | 平台 `cfg`、`unsafe`、Android SDK 类型、未保存草稿。 |
| `keelune_facade`（FRB + `android_autofill_jni`） | 转换类型化应用请求和 JNI 数据。把 Rust 白名单传给 OS。用 `Zeroizing<String>` 传递释放载荷，并在写入 `JString` 后清零。 | 业务匹配、确认判断、流程分流、明文日志。 |
| Android 原生宿主（`KeeluneAutofillService`、`KeeluneCredentialProviderService`、`AutofillActivity`、`AssistStructureParser`、`SystemFillBridge`） | 提取原始字段提示和 OS 来源事实，调用类型化 Rust 入口，构造 OS 摘要响应，提交结果并回报事实。桥接只传参数及回执。 | 在摘要响应中写明文；在通用平台通道中放业务方法；选择字段优先级、匹配来源、推断确认状态、编排失败恢复。 |
| Flutter（`autofillMain`、`AutofillFlowPage`、`AutofillSettings`、`android_fill_bridge.dart`） | 呈现 Rust 的解锁、候选、确认和完成状态，收集用户选择，呈现系统能力及设置动作。 | 凭据存储、KDBX 解析、来源匹配、过期判定、释放重试和平台专属流程。 |

```mermaid
flowchart LR
    os["Android Autofill / Credential Manager"] <--> svc["KeeluneAutofillService / KeeluneCredentialProviderService"]
    svc -->|类型化应用请求| core["keelune_core::autofill::system"]
    svc -->|PendingIntent 仅带摘要与 token| act["AutofillActivity"]
    act <-->|请求与事实| core
    core <-->|状态与用户决定| ui["Flutter AutofillFlowPage"]
    ui <-->|原子结果提交及回执| act
```

## 3. 严格匹配规则

1. **只读已提交快照**：仅检索已提交 `Database` 且排除回收站分组（`trash_groups`）内的条目；不读取未保存草稿。
2. **原生应用精确匹配（`App`）**：
   - 检查条目标准 `URL` 字段及所有非保护自定义字段（含 `KP2A_URL`、`KP2A_URL_*`、`AndroidApp` 等）中以 `androidapp://`（忽略大小写）开头的值。
   - 规范化包名并精确比对请求 `app_id`；命中则级别为 `MatchLevel::App`，`requires_confirmation = false`。
3. **受信任网页匹配（`Host` / `Site`）**：
   - 签名来自 [Google 官方清单](https://www.gstatic.com/gpm-passkeys-privileged-apps/apps.json)。Rust 只保留 `TRUSTED_ANDROID_BROWSERS` 中的正式签名。宿主通过 JNI 获取同一份 JSON，再交给 `CallingAppInfo.getOrigin`。未核实签名不参与 OS 来源校验。
   - 仅当 `web_origin_verified_by_os == true`（如 `CredentialProviderService` 的 `callingAppInfo.origin`）或 `app_id` 属于 Rust 独占维护的 `TRUSTED_ANDROID_BROWSERS` 白名单时，才允许使用 `web_domain` / `web_scheme`（仅 `http` / `https`，默认 `https`）构造 `matching::Target`。
   - 非可信 App 上报的 `web_domain` 绝不参与自动匹配，防止普通 App 伪造域名套取凭据。
   - 沿用 `matching::Target::classify` 检查条目 `URL` 与非保护扩展 URL 字段：`http://` 目标严格拒绝 `https://` 条目（防降级）。命中 `Exact` → `Host`，`Domain` → `Site`，`requires_confirmation = false`。
4. **手动搜索与确认（`Manual`）**：
   - `search` 非空时匹配非保护 `Title`、`UserName`、`URL`，仍遵守 `field_set` 与防降级拦截。
   - 若搜索命中的条目本身已自动匹配当前目标，保留原级别且 `requires_confirmation = false`；否则标为 `MatchLevel::Manual` 且 `requires_confirmation = true`。
5. **字段约束与排序**：
   - `CredentialProviderService` 传 `require_username_and_password = true`，要求用户名与密码均非空；`AutofillService` `UsernamePassword` 允许至少含密码的条目按最小非空字段释放；`Totp` 仅保留含合法 `otp` 配置的条目。
   - 排序优先顺序：`App` > `Host` > `Site` > `Manual`，同级按小写标题稳定排序，最多返回 24 条。

## 4. 两阶段释放、撤销与安全边界

1. **两阶段一次性令牌**：
   - Rust 为每条候选签发 128-bit 随机 `entry_token`（`SystemFillState`，上限 64 条，60 秒有效窗口，使用单调时钟防止系统时钟回拨延长有效期）。
   - `AutofillService` 与 `CredentialProviderService` 响应体只携带摘要（标题、用户名）与 `entry_token`，严禁提前取出或写入密码、TOTP。
2. **认证与确认**：
   - 密码库锁定时，系统服务返回单个认证入口引导至 `AutofillActivity`（`autofillMain`）完成主密码或指纹快速解锁，解锁后自动重新查询。
   - Rust 管理解锁后的重新查询与候选衔接。宿主按 Rust 给出的状态打开认证界面或提交 OS 结果。
   - Rust 只对有效且不需确认的令牌直接释放。
   - 需确认时，Rust 保留令牌并发布确认状态。Flutter 收集用户决定，再提交 Rust。确认与当前请求绑定，不从可变 `PendingIntent` 读取预确认布尔值。
   - 宿主必须返回类型化完成或失败事实。空回执及未知回执不表示成功。
3. **撤销与清零**：
   - `epoch`（锁库、切库、关闭）、`generation`（保存写回）、60 秒超时或一次性消费后，令牌立即失效。
   - Rust 释放结构中的明文全部包装在 `Zeroizing<String>`，JNI 序列化后的临时缓冲在写入 `JString` 后立即清零，不写入任何诊断或系统日志。

## 5. 真机人工验收项

- 在 Android 14+ 真机系统设置中启用 Keelune 为自动填充服务与凭据提供者。
- 验证原生 App（`androidapp://<pkg>`）锁定解锁填充、已解锁快速填充、以及手动搜索后的来源确认弹窗。
- 验证 Chrome / Firefox 等白名单浏览器自动匹配及 `http://` 页面对 `https://` 条目的防降级拦截。
- 验证 Android 14+ Credential Manager 登录框展示密码候选、认证与回填。
- 验证锁库/切换密码库/超过 60 秒后，点击旧建议卡片不会释放凭据。
