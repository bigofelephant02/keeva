# ADR 014：只读文件源、StorageProvider 与授权撤销

日期：2026-10-21。状态：接受 Foundation 只读接线；不放行保存、F3 或 F4。

## 决策

Rust Application 管理 source、缓存的加密快照、版本、read ticket、会话和撤销 epoch。Apple adapter 保留 URL/bookmark/scope/coordinator，仅执行有界 I/O；不建立 Swift 数据库状态。`ReadOnlySource` 实现现有 StorageProvider port，声明 `read_only=true`、条件替换 Unsupported，任何 commit 均返回 ReadOnly。Domain/Application 没有 Foundation、C ABI 或 KDBX 类型依赖。

采用两阶段发布而非 Rust 持有 Swift callback/context：先在 Rust 注册 source 并取得单次 read ticket，再执行原生读取，最后带 ticket 发布加密字节。读取失败 cancel；新 begin 使旧 ticket 失效。读取中的 unlock 返回 Conflict；未有快照返回 NotFound。每次接受快照分配不复用的进程内 StorageVersion，并删除此前绑定该 source 的所有会话，即使字节相同也如此。此保守策略仅用于当前无编辑的 Foundation；不代替未来 dirty/外部变更决策。原生 observation 用于单次读取一致性，尚未跨 ABI 建立保存版本或自动文件变更监听。

解锁从 Rust StorageProvider 取快照，释放 host mutex 后执行 codec，发布文档前重新校验 host generation 与 source epoch。删除授权源、刷新、session lock、lock_all 或 shutdown 可撤销在途解锁。session lock 同时取消该 source 的 pending read；其他已打开会话保持独立。lock_all/shutdown 清空全部 source 注册、缓存和会话；lock_all 后须重新注册。关闭某个会话不会撤销共享文件授权源。

`NativeReadSourceBinding` 注册 grant 撤销观察者：`NativeFileAccess.revoke/revokeAll/shutdown` 在 grant mutex 外同步调用 Rust source_revoke，再取消 coordinator。另用独立 revocation mutex 串行化重复撤销，避免后到的 revoke 提前返回而首个 Rust callback 尚未结束。注册与 grant 校验在同一个 mutex 内；若授权已撤销则注册失败并清理 Rust source。binding 析构移除 observer 并撤销 source；callback 仅捕获不复用的数字句柄，不持有 Swift 对象/context。宿主提前销毁后清理返回 InvalidHandle，不能误命中新宿主。此连接保证显式 Native 撤销完成后，旧 Rust 会话不可再查询、晚到读取/解锁不可发布。它不自动检测 OS 外部权限变化，也不能擦除调用者已持有的投影。

## ABI v3 与边界

C header 增加 source create/read begin/cancel/publish/revoke/unlock，保留全部 v1/v2 入口及错误码；凭据存在性、UTF-8 和 keyfile 限制沿用 v2。失败清零输出。失效 ticket 返回 StaleEpoch；失效 source/session/host 返回 InvalidHandle；pending read 返回 Conflict；缓存超限返回 ResourceLimit。ReadOnly 是内部 StorageError，没有新增 commit ABI 或 Native 状态码。

每 host 限 64 sources、4 个 source 持有 pending ticket、64 MiB 常驻加密缓存，每份快照 32 MiB。Native registry 另限 4 个实际 I/O。这些不是解锁中的快照副本、所有解密模型、多个 host 或进程总内存上限；KDF 准入/队列与模型预算仍待完成。取消/撤销只禁止发布，不能中断已开始的 KDF。版本不可持久化；不得用只读 grant 静默获取写权限。

## 验证与余项

- Rust 测试覆盖只读 StorageProvider、跨 host source、重放/替换/cancel ticket、缺失/读取中快照、刷新旧会话、source/KDF/lock/shutdown 竞争、缓存和准入限制。
- Swift 静态/动态 C ABI harness 覆盖密码/keyfile/组合 source 解锁、输出清零、ticket 重放与锁定取消。
- Swift 6 文件 harness 在真实合成文件上覆盖 refresh/revoke/revokeAll/shutdown/析构、撤销后的绑定注册失败，以及 native read 暂停时旧 Rust 会话同步失效、晚到读取拒绝。
- 常规入口仍验证 vendor、生产依赖图不含开发 writer、原生协调、16 点 SIGKILL 恢复。命令和结果见 `docs/f2-source-binding-evidence.json`。

本次 source 接线在非沙盒 harness 中验证。ADR 013 的实际 ad-hoc App Sandbox 选取/第二次启动 bookmark 恢复证据使用先前的直接字节解锁路径，没有重跑新 binding 的沙盒验收，不能合并宣称。下一项为有界 host 事件/状态恢复、写回资格与只读原因、read-write 授权/事务、dirty/恢复、OS 权限/stale 与资源测量；完整 F2 尚未放行。
