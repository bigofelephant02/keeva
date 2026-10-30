# 类型化条目详情元信息合同（A-05）

入口为同一 `vault_native` 静态库内的 `query_entry_detail` / `queryEntryDetail`。通过显式 `host_handle` 查找既有 HostRegistry，再调用原有 CoreHost.entry_detail；不创建第二个 Host、不复制解密模型、不新增值读取或秘密操作能力。

| 输入 | 约束 |
| --- | --- |
| host_handle | Native 发布的实际 host 句柄 |
| session_handle / epoch | 同一解锁会话；沿用 Core query_document 的前后身份、revision 和撤销校验 |
| entry_id | 非空；Core 保留原有 UTF-8 256 字节上限和适配器条目身份校验 |

响应保留 epoch、revision、条目 ID、字段名/protected/empty、直接和继承标签、父分组 ID/名称/回收状态、可选原生图标。图标使用类型化 kind 与互斥 index/base64，保持既有 BuiltIn/CustomPng 语义；KDBX 适配器仍限制自定义 PNG 为 128 KiB。响应没有字段 value、主密码、TOTP URI、附件字节或可操作的文件能力。

Dart `readEntryDetail` 校验请求 ID、epoch/revision、字段个数和名字字节数、唯一字段名、可选父分组及图标形状；不将失败结果回退到 MethodChannel。业务错误沿用 BridgeReadError，所有非预期传输异常变成固定用户文案，不暴露上游诊断。调用者仍须在每次 await 后核对窗口 operation、selectionRequest 与当前会话，不能仅凭 epoch 相同发布旧选择。

产品已替换 main.dart 的两处旧 detail 调用：selectEntry 的 Inspector 元信息读取和 batchAddTags 的直接标签计数。字段值读取、安全输入、复制/TOTP 和附件路径不属于此切片，继续遵循原有能力合同；不能把整个旧 detail 元信息 JSON 通道作为异常回退保留。C ABI 的 kl_entry_detail 仍可供原生合同使用，移除的是产品 Swift MethodChannel 路由，不是该独立 C 入口。

定向验证应包含显式 host 隔离、旧 epoch/锁定/host 移除、NotFound/ID 上限、lock/shutdown 期间的阻塞查询撤销，以及 Dart 完整元信息、精确 revision、非法投影和异常脱敏。源码/生成绑定完成不等于实机 FRB wire 或产品验收；最终执行结果由 progress.md 及实际日志记录。

本轮验证：真实FRB2.13生成；22项Dart适配器测试、合并工作树430项Flutter/analyze、Rust all-features KDBX112/Native26通过（其中2项新详情host/lock/shutdown测试）；Release20实际合成库选中条目显示字段保护位、图标、直接/继承标签及分组，锁定/重新解锁后仍可读取。未执行完整Foundation；字段值仍旧Native路径，写命令/保存/恢复编排未迁移。证据frb-entry-detail-evidence.json。
