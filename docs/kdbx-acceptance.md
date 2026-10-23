# F2：KDBX 与本地存储验收清单

状态：进行中，尚未放行。头部/KDF/有界解压/XML/附件限制已实现并验证（ADR 008）。已通过 KeePassXC 4.0 合成库只读、窄 smoke、keyfile、开发存储恢复，以及下述有明确边界的 4.1 丰富内容比较。完整保真、真实文件授权/协调与资源测量仍待执行。

本机证据见 `f2-read-evidence.json`。KeePassXC 2.7.12 CLI 默认创建 3.1，已验证拒绝；Rust 4.1 合成库经其编辑保存后为 4.0，故不能标记 4.1 元数据往返关卡为通过。当前无产品写入 API。

keyfile 读取证据见 `f2-keyfile-evidence.json` / ADR 011：Rust 验证 AES/Argon2d/id 与缺失/空/正常主密码的 keyfile 组合；KeePassXC 2.7.12 创建的 v2 keyfile 已验证组合和 keyfile-only 模式下的 XML v1/v2、raw32、hex64、任意文件哈希等价读取及坏摘要拒绝。完整独立客户端算法/内容往返仍待执行。

丰富内容证据见 `f2-preservation-evidence.json`：KeePassXC 实际导入并保存的 4.1 合成库，经过 Rust 有界读取/另存后，保留配置及六种 KDF/cipher 输出均由该客户端重开、导出/比较通过。覆盖两份有序历史和两个当前条目的共享附件字节等；排除读取时会被 KeePassXC 重写的 `_LAST_MODIFIED`、Generator/HeaderHash。保留键、历史独占附件、未知字段、嵌套组/回收站、完整独立输入和 KeePass 验证仍未通过，生产写入继续关闭。

## 独立样本矩阵

后续证据 `f2-keepass-evidence.json` / ADR 012：官方 KeePassLib 2.61.1 headless 引擎生成 24 个 4.1 样本，覆盖六种算法与四种凭据状态；Rust 另存后经该引擎精确比较、独立再保存及 Core 重开通过，KeePassXC 同时比较/导出当前附件。新增实际核对历史独占附件、保留时间键、嵌套组/回收站及七种 typed public custom data；修复第三方 force-once 标记丢失。四类合法认证的未知结构可读，但开发 writer 在创建输出前拒绝。它不等同 packaged KeePass GUI、生产写回资格或真实路径授权/协调放行。

每个样本记录生成客户端及版本、数据库版本、KDF/外层算法、合成数据说明、预期语义与文件哈希。由 KeePass 和 KeePassXC 分别生成并读取结果，禁止用同一个 Rust 库自读自写替代。

| 样本 | 必验行为 |
|---|---|
| 4.1 + AES-KDF / Argon2d / Argon2id | 主密码、正确/错误 keyfile、正确/错误组合钥匙；错误和资源预算符合合同 |
| 4.1 + AES256 / ChaCha20 | 成功认证与解密、改动后可由两个独立客户端重开 |
| 4.1 元数据 | 组标签、QualityCheck、PreviousParentGroup、自定义图标名称/修改时间/删除记录、自定义数据修改时间保留 |
| 内容与关系 | 嵌套组、UUID、历史、附件引用/去重、protected 字段、回收站、删除记录、Unicode/空字段保留 |
| 插件/未知字段 | 无法保真的内容触发只读或拒绝覆盖，不能静默丢弃 |
| 3.1 / 4.0 | 明确只读或显式升级策略，保留原文件备份；不宣称原格式透明保存 |
| 损坏和恶意输入 | 截断、非法尺寸、篡改 HMAC、超大 KDF 参数、压缩炸弹、极深 XML/过多字段应有明确拒绝与资源上限 |

## LocalProvider

macOS 只读授权/协调新增证据见 `f2-native-file-access-evidence.json` / ADR 013：原生 opaque 文件能力通过真实跨进程 NSFileCoordinator 排他/取消；ad-hoc 签名 App Sandbox helper 在授权前拒绝直接读取，系统选择器授权及第二次启动 bookmark 恢复后成功读取合成库并交给 Rust 解锁。该能力尚未接入 Rust StorageProvider，也不授予写权限；保存协调/事务及 OS 权限移除等关卡仍待验证。

已实现的开发 prototype 见 ADR 007 / `f2-storage-evidence.json`：私有合成目录中验证条件提交、备份、显式恢复、16 点 create/replace SIGKILL 和参与者排他。它只对配合协议的写入者提供条件替换，最后复查与 rename 之间的非配合外部写入窗口未消除；默认 Native 图没有此 writer。此证据不等于真实文件授权/协调或断电关卡通过。

接口围绕加密快照和 opaque version。先定义能力（原子替换/条件提交/文件协调），再实现平台支持；不是所有路径/URI 都具备同样保证。

| 场景 | 验收要求 |
|---|---|
| 创建/读取/提交 | 读回的是有效加密 KDBX；版本变化可被检测 |
| 两个写入者 | stale expected_version 不覆盖新内容；重试不得悄悄丢弃用户修改 |
| 外部客户端修改 | 提交前重查版本并报告 Conflict；不把 advisory lock 视为外部客户端一定配合 |
| 磁盘满/拒绝授权 | 原文件保留、dirty 状态明确，失败不回报“保存成功” |
| 写到一半退出 | 临时文件/备份策略保证至少可恢复旧或新完整数据库 |
| 原子替换与刷盘 | 验证同目录替换、文件及必要目录同步；能力不足时明确降级行为 |
| Apple bookmark / Android URI | 原生能力句柄，不统一转成普通文件路径；过期授权有恢复流程 |

F2 放行需要独立客户端结果、故障注入记录及资源测量。未通过前，生产 Core 继续保持无覆盖写入 API。

## 只读 source 接线（2026-10-21）

Rust ReadOnlySource/StorageProvider、ABI v3 ticket 与 Native 显式授权撤销已通过合成 Foundation 验证（ADR 014、`f2-source-binding-evidence.json`）。刷新/撤销拒绝旧会话与在途解锁发布，生产无 commit ABI。host 事件、OS 外部权限变化、写回资格、read-write 授权与 dirty/恢复仍待验收；新 binding 没有重跑沙盒，不能替代 ADR 013 或 F3。

有界 host 失效事件、原子生命周期快照与漏事件恢复已在 ADR 015 / ABI v4 的 Rust 与 Swift 静态/动态 harness 验证；这是独立游标轮询，不是实际多 Engine 或异步推送验收。

ADR 017：模型前重复字典键/UUID/历史/附件引用检查及生产读取身份防护已通过 17 个负向、24 + 7 个保真正向样本；负向客户端超时明确单列。资格仍受完整取值语义、只读原因、write grant/授权事务与 dirty/恢复约束，未开放产品覆盖保存。

ADR 018 / ABI v5 已验证只读原因状态与桌面披露。通过现有检查仍返回 format_not_fully_validated，当前 can_save=false；新查询不是覆盖保存放行。

ADR 019 已验证原生目录 write grant 与实际沙盒三阶段、FD lease、发布栅栏与撤销；这不自动放行 Rust 保存或覆盖写入。授权 FD 事务、dirty/uncertain/恢复与独立修改往返仍需接线验收。
