# flutter_rust_bridge 合同差距（A-05）

核对日期：2026-10-30。产品基线是 `Keelune_V1_SPEC.md` §13：Flutter 通过类型化 FRB 异步 API 访问 Rust 业务状态与命令，Rust 为唯一状态源。

## 当前代码状态

- `flutter_rust_bridge` 2.13 已在 Flutter/Rust 依赖中；生成绑定在 `apps/desktop/lib/src/rust/` 和 `crates/vault_native/src/frb_generated.rs`。
- FRB API 已并入 `vault_native` 的**同一静态库**；Native C ABI 和 FRB 读取同一个 `vault_host::HostRegistry`，避免两个业务状态源。
- `apps/desktop/lib/main.dart` 的 `synchronize()` 优先调用 `hostStateTyped(hostHandle)`，从生成的 `BridgeHostState` 直接校验会话；类型化读取失败时不再回退 MethodChannel 的 `snapshot`，按锁定类/连接类错误撤销当前 UI 会话。HostState 与默认列表的 FRB 业务错误已是稳定 `BridgeReadError` 枚举。旧 `host_state_any()` JSON 和 `host_state_any_typed()` API 仍保留供迁移，尚未清理。
- 启动必须完成 FRB 初始化与协议版本检查才挂载密码库界面；失败不再静默进入旧桥接路径，显示不含内部细节的重试状态，重试前清理失败初始化。
- Swift 解锁结果传入实际 Rust host 句柄，FRB 按该句柄从同一 HostRegistry 查询。默认全库条目分页已走会话绑定 FRB 结构化查询；搜索、分组、标签、unlock/edit/save/recovery 等路径仍主要经过 Swift C ABI/MethodChannel。
- ActionRegistry 已接入搜索、新建条目、保存、打开、新建库、另存为、设置、侧边栏和 Flutter 锁定；原生消息、快捷键及对应 Flutter 入口共用执行，原生菜单可保存活动草稿。原生系统锁定继续直接撤销 Rust 会话。Riverpod 已接管独立窗口作用域的侧边栏/窄窗页面/中等窗口临时面板导航；Riverpod 也已持有类型化会话引用与界面操作代次，兼容 MethodChannel 参数为只读映射；条目/批量动作已接入统一分发；Riverpod 已接管字段/分组/模板/标签的草稿历史栈与输入合并定时器；Riverpod 也已持有草稿阶段与实例代次，约束加载/保存和迟到结果；附件草稿元数据/暂存 token/移除集合也已由 Riverpod 管理并按作用域清理；当前字段/元数据也已进入 Riverpod provider，参数化分组动作已统一分发，旧逐字段弹窗已删除；条目/分组暂存写盘与批量授权协调已抽离，其他桥接业务和对话框编排仍待清理。

## 尚未通过的合同

1. HostState 的结构化响应、显式 host 句柄及稳定错误枚举已落地；HostState 的 MethodChannel 异常回退已移除，并区分锁定类/连接类错误；仍需移除旧 JSON API 及尚未迁移的 MethodChannel 查询/命令。
2. 默认列表分页的 `host + handle + epoch` FRB 只读业务查询已迁移，Rust 阻塞查询验证 lock/shutdown 后在途结果撤销，隔离实机无回退探针确认命中 FRB，故障探针确认强类型错误不回退。默认列表的传输异常/无效类型化投影也已禁止回退，失败清除列表总数和批选；仍需迁移搜索、分组、标签、收藏/最近扫描及写入命令。
3. 写入路径迁移时保留 macOS 原生文件能力、安全事务、错误分类和现有故障注入结果。FRB 与 MethodChannel 并存期间不得建立第二套 Rust 状态源。
4. 把菜单、Toolbar、快捷键与 Flutter 操作收敛到统一 ActionRegistry，并以 Riverpod 显式管理会话/导航/草稿；再清理旧 JSON 和尚未迁移的查询/命令路径。

以上工作对应 `TASKS.md` 的 A-05 与 B-07，**尚未完成**。A-05k–n 证明只读 HostState 和默认列表分页的结构化传输、显式 host 路由、稳定错误与在途撤销；其余业务路径及状态/动作层还未达到完整合同。
