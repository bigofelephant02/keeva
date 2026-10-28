# flutter_rust_bridge 合同差距（A-05）

核对日期：2026-10-28。产品基线是 `Keelune_V1_SPEC.md` §13：Flutter 通过类型化 FRB 异步 API 访问 Rust 业务状态与命令，Rust 为唯一状态源。

## 当前代码状态

- `flutter_rust_bridge` 2.13 已在 Flutter/Rust 依赖中；生成绑定在 `apps/desktop/lib/src/rust/` 和 `crates/vault_native/src/frb_generated.rs`。
- FRB API 已并入 `vault_native` 的**同一静态库**；Native C ABI 和 FRB 读取同一个 `vault_host::HostRegistry`，避免两个业务状态源。
- `apps/desktop/lib/main.dart` 的 `synchronize()` 优先调用 `hostStateTyped(hostHandle)`，从生成的 `BridgeHostState` 直接校验会话；异常时回退 MethodChannel 的 `snapshot`。旧 `host_state_any()` JSON 和 `host_state_any_typed()` API 仍保留供迁移，尚未清理。
- Swift 解锁结果传入实际 Rust host 句柄，FRB 按该句柄从同一 HostRegistry 查询。unlock/edit/save/recovery 等会话与写入路径仍主要经过 Swift C ABI/MethodChannel。
- Riverpod 与 ActionRegistry 尚未接入，`main.dart` 继续承担大量会话、导航和草稿编排。

## 尚未通过的合同

1. HostState 的结构化响应和显式 host 句柄已落地；仍需明确错误类型，并移除旧 JSON API 与 MethodChannel 回退。
2. 迁移至少一个带 `handle + epoch` 的真实用户业务切片，并验证 lock/shutdown 后在途异步结果撤销；不能只验证 `hostStateAny()` 能返回字符串。
3. 写入路径迁移时保留 macOS 原生文件能力、安全事务、错误分类和现有故障注入结果。FRB 与 MethodChannel 并存期间不得建立第二套 Rust 状态源。
4. 把菜单、Toolbar、快捷键与 Flutter 操作收敛到统一 ActionRegistry，并以 Riverpod 显式管理会话/导航/草稿；再清理旧 JSON 与回退路径。

以上工作对应 `TASKS.md` 的 A-05 与 B-07，**尚未完成**。A-05k/l 只证明只读 HostState 的结构化传输、显式 host 路由与 Flutter 会话比对；不能代替会话绑定的真实业务命令与在途撤销验收。
