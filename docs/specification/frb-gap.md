# flutter_rust_bridge 合同差距（A-05）

核对日期：2026-10-28。产品基线是 `Keelune_V1_SPEC.md` §13：Flutter 通过类型化 FRB 异步 API 访问 Rust 业务状态与命令，Rust 为唯一状态源。

## 当前代码状态

- `flutter_rust_bridge` 2.13 已在 Flutter/Rust 依赖中；生成绑定在 `apps/desktop/lib/src/rust/` 和 `crates/vault_native/src/frb_generated.rs`。
- FRB API 已并入 `vault_native` 的**同一静态库**；Native C ABI 和 FRB 读取同一个 `vault_host::HostRegistry`，避免两个业务状态源。
- `apps/desktop/lib/main.dart` 的 `synchronize()` 优先调用 `hostStateAny()`，失败回退 MethodChannel 的 `snapshot`。当前 Rust API `host_state_any()` 返回 `Result<String, String>`：HostState 仍以 JSON 字符串跨桥，Dart 再做类型检查。
- `hostStateAny()` 选择注册表中的首个 host，适配目前的单窗口 V1；尚未使用显式 host handle。unlock/edit/save/recovery 等会话与写入路径仍主要经过 Swift C ABI/MethodChannel。
- Riverpod 与 ActionRegistry 尚未接入，`main.dart` 继续承担大量会话、导航和草稿编排。

## 尚未通过的合同

1. 将 HostState 改为 FRB 生成的结构化请求/响应及明确错误类型，不再把 JSON `String` 称为类型化业务 API；对 host 选择使用明确句柄或同等可验证的单实例合同。
2. 迁移至少一个带 `handle + epoch` 的真实用户业务切片，并验证 lock/shutdown 后在途异步结果撤销；不能只验证 `hostStateAny()` 能返回字符串。
3. 写入路径迁移时保留 macOS 原生文件能力、安全事务、错误分类和现有故障注入结果。FRB 与 MethodChannel 并存期间不得建立第二套 Rust 状态源。
4. 把菜单、Toolbar、快捷键与 Flutter 操作收敛到统一 ActionRegistry，并以 Riverpod 显式管理会话/导航/草稿；再清理旧 JSON 与回退路径。

以上工作对应 `TASKS.md` 的 A-05 与 B-07，**尚未完成**。已通过的 A-05j 只证明单静态库 FRB 可读取 HostState JSON，并不证明完整类型化合同。
