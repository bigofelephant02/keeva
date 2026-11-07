# ADR 021：Native 写授权与 Rust 事务发布的开发桥

日期：2026-10-21。状态：接受合成非沙盒跨层验证；产品保存、Core dirty/epoch 与实际沙盒 Rust 保存待验收。

## 分层与发布合同

延续 ADR 019/020：Native 管理 bookmark、scope、目录协调、FD lease 和 generation；Rust 保持版本观察、事务及恢复决策。新增独立 foundation/fixture_bridge workspace，固定开发 ABI 1，不作为产品 workspace 成员或 vault_native 依赖。产品 ABI 仍为 v5；独立 C header、Swift binding 与 harness 同时维护。常规验证检查默认 Native 依赖图和静态库符号，确认没有开发 writer/桥接。

FdFixtureState 新增 bind_fenced，NamespaceFence 借用期与 BorrowedFd/provider 一致。NamespaceMutation 的构造封闭在 FD adapter 中，只表示一次相对目录 rename/link/unlink，execute 消费该值。临时文件写入、完整摘要、fsync、Core 调用和恢复决策不进入平台发布栅栏；fenced provider 的所有提交与恢复 rename/link/unlink 都经同一 fence，包括备份、intent、目标、恢复副本发布和清理。

开发 C 回调同步执行，不能跨线程派发或保存 action/context/FD。每次 publish 要么在 Native grant mutex 内执行一次封闭 syscall，要么拒绝且不执行。Rust 在触及 context 前检查调用线程，并检查执行次数，不接受“成功但没有执行”或重复执行。不能从 action 回调重入 registry、Core 或执行任意任务。

Native lease 的 IO 锁改为 NSRecursiveLock，仅允许外层同步 withDescriptor 中的可信桥接在同线程嵌套 check/publish。这是对 ADR 019 原先一概禁止 lease callback 重入的窄化例外；registry 重入、跨线程回调和任意业务重入仍禁止。外层 IO 锁让 FD 在整个 Rust 调用期间保持打开；revoke/shutdown 只撤销状态并取消 coordinator，不等待这个 IO 锁。每个短发布另经 grant mutex 与撤销串行化。

## 开发 ABI、错误与生命周期

- kltf_abi_version=1；state_new/close/run。最多 32 个观察 state，只记目录身份/最多 64 个版本，不拥有 FD/路径；固定合成 locator vault.kdbx、私有目录及既有 marker 检查。
- run 仅 observe/commit/reconcile，输入为最多 32 MiB 加密字节，输出为版本或恢复类别；不输出数据库投影、密码或字段。失败输出归零，错误为固定码，无路径/底层错误文本。
- 输出状态 9（CommitUncertain）优先于 10（revoked）。即使拒绝了某个目标发布，保守的不确定分类也不宣称保存成功。scope/lease 结束、grant 撤销或 shutdown 后不再开始发布，版本结果不得交付。Native 外层 withDirectory 的最终检查也必须通过；bridge 返回本身不能替代它或未来 Core epoch 检查。
- state_close 使后续 handle 失效，但并不取消已取得 Arc 的同步调用。取消必须撤销 Native grant；尚无 Core host/session lock/shutdown 接线，不能把开发 state close 当产品锁定。
- 已经发布的内容不回滚。通常保留 intent/备份供新授权显式恢复；但若清理先完成，随后才撤销，intent 可以已经不存在。reconcile 返回 Clean 只描述现场，不能证明本次保存成功。未来 Core 必须保留尝试的加密快照身份，保持 dirty/uncertain，核对后才能报告已保存。

## 验证范围

常规 Foundation 加入独立桥的 fmt/test/Clippy/build 及 Swift 6 严格 harness。使用脚本新建的两个不同加密合成 KDBX 和私有临时目录，覆盖：

- 正常创建/替换、备份、跨 lease 版本重用、过期版本冲突和过期 lease 拒绝。
- revoke/shutdown × 全部 8 个事务阶段，共 16 个暂停点；撤销在 staging 继续之前返回，目标保持完整旧/新库；重新建 Native authority 后显式恢复。清理后的撤销报告 uncertain，现场 Clean 不冒充保存成功。
- create/replace × 4 个真实 namespace 发布边界，共 8 个拒绝点，覆盖 rename/link/unlink；保证后续发布不开始，保留可用现场。
- 恢复缺失目标时的 backup link 同样受撤销栅栏约束，新授权可再次恢复；实际 FIFO/锁 FIFO 在同进程通过 Darwin.mkfifo 构造后交给 Rust 拒绝。
- 开发 ABI 的版本、参数/输出清零、32-state 限额、close/旧 handle、拒绝回调、零次/两次 action 均有验证。
- 原默认 Rust 45、存储 18、vendor 3、32 个 SIGKILL、Swift ABI v5/只读/目录能力均继续通过。

压力复查中观察到并行 Rust FIFO fixture 的 mkfifo 子进程会伴随瞬时 flock WouldBlock，使测试尚未到达目标注入点。推断与 fork 到 exec 之间继承锁 FD 的窗口有关。已移除该子进程构造，把 FIFO 检查移至 Swift 同进程，并为最终复查测试断言确实到达注入点；不放宽 Conflict，也不在实现内重试掩盖。随后 8 次完整存储回归和最终 Foundation 通过。

本轮 scope backend 为明确注入的计数实现，真实 NSFileCoordinator/FD IO，未声称新桥经过实际 App Sandbox 写 bookmark 验证。既有 ADR 019 的独立沙盒证据仍只覆盖平台能力。不是独立客户端条目修改往返、硬件断电、非配合 writer CAS、文件提供商或 F2 总放行。

## 产品约束与后续

用户要求产品不包含测试/调试能力，已记入 AGENTS.md。主应用删除 demo MethodChannel、示例库/密码打包、工程标签及只读资格诊断面板；内部 harness 不被主应用引用。保留只读状态和任务相关错误，真实密码库覆盖仍关闭。

下一阶段把 attempted snapshot/dirty/save/uncertain/recovery 与 Core epoch/source generation 接线，再做合成条目编辑及独立客户端重开。新桥也须在独立实际沙盒流程重验；主应用不因本切片获得写入能力。
