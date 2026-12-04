# Keelune 主流程诊断日志交接

## 当前状态

用户曾看到「无法读取密码库」和「当前文件无法读取」。随后用户报告可以解锁。本次故障未复现，根因未确认。当前目标是让下次偶发故障留下脱敏证据。

本次只查阅了源码并讨论设计。尚未改动产品、运行测试或提交代码。用户已回答七项设计问题。最后一张卡询问是否开始实施，用户改为请求交接。下一会话先确认需要计划、规格还是实施。

## 已确认的七项决定

| 决定 | 约定 |
| --- | --- |
| 存储 | 使用跨平台本地滚动日志。默认关闭。 |
| 开关 | 在应用设置增加「诊断日志」。持久保存开关。同步修订产品清单第 13 节，并在第 11 节说明入口。 |
| 归属 | Rust 统一写文件。平台失败时回传系统错误域和数字错误码。Flutter 转发回执。 |
| 脱敏 | 文件名、路径、库名均不得入日志。库使用不透明 `vault_id`。文件身份可记录 SHA-256 的前 8 个十六进制字符。短指纹只供诊断，不能判断授权或文件等同。 |
| 范围 | 覆盖启动恢复、选库、重试、重新授权、新建、主密码和快速解锁、锁定、安全保存、关闭与退出。也覆盖剪贴板写入与清除、附件导出及设置保存。跳过浏览、搜索和焦点变化。正常转换记 `INFO`。失败、撤销和阻断记 `WARN` 或 `ERROR`。 |
| 取用 | 应用设置提供「导出日志…」和「清除日志」。关闭开关时保留已有日志。 |
| 格式与上限 | 采用 JSON Lines，每行一个事件。Rust 使用类型安全的事件枚举和字段白名单。复用现有依赖。每份最多 2 MiB，共保留 3 份，含当前文件。Unix 文件权限为 `0600`。诊断写入失败不得阻断主流程。 |

## 排查线索

`app/lib/pages/access_feedback.dart` 将 `Unreadable` 显示为同一张恢复卡。现有源码中有多条路径可到达此状态。

- **身份校验**：`crates/keelune_core/src/session/access/files.rs` 在恢复、重试或解锁时核对最近记录。预期身份存在，但读回身份缺失或不匹配时，Rust 标记 `Unreadable` 并发出 `DifferentFile`。重试会再次核对。同路径替换是可能情形，本次没有证据证明发生过替换。
- **系统文件访问**：`app/macos/Runner/ScopedFiles.swift` 解析授权书签、打开并读取文件、查询身份。Swift 会将系统错误归类。`crates/keelune_core/src/session.rs` 又将 `InvalidReference` 和 `Io` 归为 `OpenError::Io`。现有回执不能还原原始系统错误码。
- **文件预检**：在恢复、重试或重新加载时，文件大小、KDBX 头部、版本或密钥派生参数检查失败也可触发同一恢复卡。见 `crates/keelune_core/src/kdbx/mod.rs` 和 `session/access/files.rs`。

测试时应能从日志区分上述阶段，并关联一次失败和后续成功。文件身份匹配失败不等同于读取字节失败。

## 实现入口与建议

以下是供下一会话核实的实现细节。七项决定见上表。

- Rust 设置与会话：从 `crates/keelune_core/src/settings.rs`、`session.rs`、`session/access/`、`session/create.rs`、`session/save/` 开始。旧设置缺少开关时取 `false`。建议将日志放在应用支持目录的 `logs/` 中，在启动恢复前加载开关。
- 平台与桥接：核对 `crates/keelune_platform/src/lib.rs`、`crates/keelune_platform/tests/contract.rs` 和 `crates/keelune_facade/src/api/`。macOS 入口为 `ScopedFiles.swift`、`SecureStore.swift` 和 `MainFlutterWindow.swift`。Flutter 入口为 `app/lib/platform/platform_channel.dart` 和 `app/lib/host/effect_host.dart`。变更桥接后运行 `make frb`。
- 设置界面：`app/lib/pages/app_settings.dart`。导出可复用 `pickSaveFile` 和 `writeNewFile`。建议按时间顺序导出保留的文件。核对锁定状态下的设置入口，以及导出、清除、轮转并发时的结果。
- 日志字段：建议记录固定事件类型、阶段、结果及可用的系统错误码。系统错误域采用白名单。可用操作编号关联请求与回执。操作编号须与访问令牌区分。可选细节包括耗时、字节数、会话代次和书签过期标记。各字段按需要纳入白名单。
- 禁止记录主密码及摘要、密钥文件内容、钥匙串材料、原始文件身份、书签、访问令牌、剪贴板内容、网址、条目字段、完整投影或原始异常文本。不要序列化完整请求、回执或系统错误对象。
- 验证只用合成数据。在文件名、路径、书签、秘密字段及系统错误文本中植入可识别的测试值。逐行解析本地和导出的 JSON，检查白名单并断言测试值未泄露。覆盖默认关闭、跨启动恢复、轮转、权限、关闭后导出、清除及写入失败。按项目门禁运行 `make check` 和 `make test`。Swift 改动另按测试规则验证。

## 工作区与规范

交接时已有修改涉及 `design/keelune-review.html`、`docs/architecture.md`、`docs/README.md`、`docs/product.md` 和 `docs/ui.md`。`docs/features/autofill.md` 为未跟踪文件。接手时先检查 `git status --short` 和 `git diff`，保留已有改动。

先读仓库根目录 `AGENTS.md`。架构边界见 `docs/architecture.md`。测试门禁见 `docs/testing.md`。界面规范见 `docs/ui.md` 与 `design/keelune-review.html`。

## 建议技能

- `codebase-design`：划分脱敏事件接口与平台错误回执的职责。
- `tdd`：验证脱敏、轮转及失败处理。
- `flutter-cross-platform-uiux`：实现并核对设置页控件。
- `code-review`：按产品规格和仓库规范审查最终改动。
