# 欢迎与解锁页设计

本文定义欢迎、选库、新建衔接、恢复授权与解锁的跨层契约。页面实现为 [unlock_page.dart](../../app/lib/pages/unlock_page.dart)，门面入口见 [access.rs](../../crates/keeva_facade/src/api/access.rs) 与 [session.rs](../../crates/keeva_facade/src/api/session.rs)。功能范围见[产品清单](../product.md)，视觉与交互状态见[UI 标准](../ui.md)及[统一 H5](../../design/keeva-review.html#access)。

## 1. 分层职责

同时只允许一个活动密码库。页面与平台宿主均不保存第二份解锁状态：

| 层 | 职责 |
| --- | --- |
| Flutter | 订阅状态通知并读取 `access_view()`；维护焦点、库选择器开合、按当前库绑定的未提交主密码草稿；提交类型化 `AccessIntent` 与新建导航。 |
| Rust | 维护最近列表（`access-v2.json`）与当前目标；校验文件头、版本与 KDF；执行主密码/密钥文件组合解密、快速解锁暂停与材料自愈、恢复动作推导、孤儿安全存储清理与 `epoch` 撤销。 |
| 平台宿主（macOS / Android） | 执行[能力清单](../architecture.md#能力清单)中的文件选取、限量读取、安全存储、网页授权与系统生命周期事件上报，原样带回不透明 `token`。 |

## 2. 门面接口与意图契约

```text
start_access(support_dir)                       -> ReplyView
access_view()                                   -> AccessView
submit_access_at(intent: AccessIntent, now_ms)  -> Result<ReplyView, OpenErrorView>
create_vault_validated(...)                     -> Result<ReplyView, CreateValidationErrorView>
file_dropped(handle, context)                   -> ReplyView
report_effect(outcome, now_ms)                  -> ReplyView
run_http_task(token, now_ms)                    -> ReplyView
report_system_event(event)                      -> ReplyView
shutdown()                                      -> ReplyView
```

进程启动仅调用一次 `start_access(support_dir)`：Rust 读取最近记录安排启动恢复，并仅在连接目录、最近记录与安全存储枚举均完整成功时执行 `finish_sweep` 清理孤儿键（任一读取或枚举失败均跳过清理）。页面重建只同步调用 `access_view()`，不重发系统效果。

### 2.1 `AccessView` 投影

- `phase`：`Welcome`（首次无记录）、`Restoring`（启动恢复中）、`Checking`（预检候选）、`Locked`（待输入凭据）、`Unlocking`（读取或解密中）、`Unlocked`（进入工作区）。
- `biometric`：系统当前可用的生物识别方式（`TouchId`、`FaceId`、`Fingerprint`、`Device`、`WindowsHello`）。
- `target` 与 `recent[]`：`VaultSummary` 仅暴露稳定 `id`、`source_kind`（`Local` / `WebDav` / `Dropbox`）、展示名、文件名、目录描述、KDBX 版本、只读标记、已选密钥文件名、`unavailable_reason` 与 `can_reveal_in_file_manager`，不含引用、令牌或秘密。
- `actions[]` 与 `recovery`：Rust 按目标状态计算可执行动作及结构化恢复面板（`PickOriginalFile`、`ReauthorizeDropbox`、`ReauthorizeWebDav`、`Retry`、`OpenOfflineCache`、`ChooseAnother`）。
- `issue`：带单调序号 `serial` 与目标 `id` 的类型化错误（`Open`、`Password`、`KeyFile`、`DifferentFile`、`Quick`、`RequiresPassword`、`SaveFailed`、`Unavailable`），重读同一序号不重复弹出浮动提示。

### 2.2 `AccessIntentKind` 行为

| 意图 | Rust 状态转换规则 |
| --- | --- |
| `OpenFile` / `file_dropped` | 请求本机文件选取或为拖入句柄签发引用；通过大小与 KDBX 头部预检后写入最近列表并设为当前 `Locked` 目标。忙碌或已解锁时丢弃拖入并归还句柄；取消或预检失败保留原目标与未提交密码草稿。 |
| `SelectRecent` | 切换待解锁目标（菜单方向键仅移动焦点，确认后才提交）。 |
| `Retry` / `Reauthorize` | `Retry` 用既有引用或远端来源重检；`Reauthorize` 对本机文件核对新候选 `FileIdentity` 与原目标严格一致（不一致报 `DifferentFile` 并释放候选），新绑定落盘成功后才释放旧引用。 |
| `OpenOfflineCache` | 远端来源遇到 `AuthExpired` 或 `NetworkUnavailable` 且本机存在校验通过的密文缓存时，切换为只读 `OfflineCache` 目标待解锁。 |
| `ChooseKeyFile` / `ClearKeyFile` | 选择、更换或显式清除当前库的本机密钥文件引用（支持 KeePass XML v1/v2、32 字节二进制、64 位十六进制及任意字节哈希）；取消面板保留原选择，解锁成功后才持久化新引用。 |
| `UnlockWithPassword` | 校验非空与长度预算后读取最新密文（及已选本机密钥文件）认证解密；成功才切换为 `Unlocked` 并清空页面密码草稿。文件头认证失败统一按凭据/文件组合错误提示，不武断归因为单一原因。 |
| `QuickUnlock` | 读取安全存储受保护材料并结合已记住的密钥文件引用解密。用户取消验证安静返回；生物识别通过但解密失败时，仅将该库标记为 `RequiresPassword`（按钮原位置灰、单次提示并聚焦密码框），直至用户用正确主密码解锁并成功刷新安全存储材料后恢复；安全存储键缺失（`notFound`）时自动清除失效登记。 |
| `ForgetRecent` / `RevealRecent` | `ForgetRecent` 成功移除当前库后，撤销该库的在途操作。选中剩余可见记录的首项并保持锁定。无可见记录时回到欢迎页。移除其他库或写盘失败时保留当前选择。最后一个使用者释放后归还文件引用。`RevealRecent` 仅桌面端本机文件可用。 |

## 3. 最近列表、新建返回与会话撤销

- **最近列表上限与去重**：最多保留 5 条，按来源去重、按最近打开排序；超限时先持久化新列表，写盘成功后再释放被淘汰且无人持有的文件引用。本机行不标来源胶囊，远端行仅在库选择器内标记 WebDAV 或 Dropbox。
- **新建与设置衔接**：新建密码库（本机或远端条件新建）经认证读回成功后回到解锁页并精确选中新库 `id`，不按最近列表首项猜测。应用内打开设置期间，自动锁定计时、锁屏与睡眠锁定策略照常生效。
- **在途撤销**：提交主密码、有效切库、手动/自动锁定或 `shutdown()` 时推进代次；等待文件面板、生物识别、读取或 HTTP 下载期间的迟到回执仅执行句柄归还与缓冲清零，绝不恢复忙碌态或发布旧库的 `Unlocked` 状态。

## 4. 平台能力与验证边界

欢迎与解锁复用的文件选取、限量读取、安全存储（`keychainPut` 四参数含本地化 `prompt`）、网页授权与系统事件均遵循[架构边界](../architecture.md#能力清单)，目前已接入 macOS 与 Android 双原生宿主。分层门禁见[测试规则](../testing.md)：

- `make test`：Rust 假平台覆盖启动恢复、5 条淘汰写盘失败回滚、`Reauthorize` 身份比对、四类密钥文件格式（含 XML v1/v2）、快速解锁暂停与自愈、离线缓存恢复及锁库/切库撤销；Flutter 交互测试覆盖焦点、忙碌禁重、错误定位与响应式滚动。
- `make test-swift` / `make test-android` 与实机人工验收：验证真实系统文件授权（macOS 文件书签 / Android SAF）、Touch ID 与 Android `BiometricPrompt` 硬件校验及 `make shots` 主题截图一致性。
