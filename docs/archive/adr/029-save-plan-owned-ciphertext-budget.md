# ADR 029：保存计划按实际密文所有权计费

日期：2026-10-22。状态：共享额度、所有权回归与独立客户端重验通过；F2 总关卡未放行。

## 决策与生命周期

SavePlan 可在调用方手中存活，撤销 ticket、锁定、关闭 host 或完成提交都不代表其中的 Vec 已释放。仅限制 Core 中 active attempt 数不能约束这些仍持有的密文。

显式 dev-fixtures 的 CoreHost 在同一 Application 库映像共享独立 256 MiB plan 字节池。save_prepare 在修改 phase／ticket 和调用编码器之前预留每文件最大 32 MiB 输出加 SavePlan 结构大小；不足返回 ResourceLimit，保留 Dirty／revision／attempt=None，且不调用编码器。保留每 host 四个实际编码工作名额及既有 active／attempt 数量限制。

编码成功后同时检查 Vec length 与 capacity，不允许超过 32 MiB；额度收缩到实际 capacity 加结构大小。包括结构是为了让空密文的通用测试 codec 也不能产生无限多零费用计划。最大预留还包括结构，因此不能把 256/32 宣称为八个同时最大编码名额。

reservation 是 SavePlan 的最后一个字段，密文先释放、再归还额度。ticket/session/host 与实际 allocation 生命周期分离：取消、锁定、shutdown、成功提交、删除 host 都不提前归还调用方仍持有的计划费用；暂停编码也继续支付最大预留，直到真正退出。失败／迟到结果不交付计划，并按真实 drop 释放。额度不是权限，所有 epoch／generation／authority／revision 栅栏继续生效。

提取内部通用 ByteBudget／ByteReservation，源缓存继续使用自己独立的共享池，额度及释放规则不变。SavePlan 不可 Clone／Debug／Serialize；无 C header、产品 ABI v5 或开发桥 v2 合同变化。合成编码外层 writer 使用精确扩容，避免 Vec 倍增越过 32 MiB capacity 上限。此处尚不约束 vendor 内部 DTO/XML／压缩／加密／HMAC 峰值，也不是进程 RSS 或跨 image／进程统一预算。

## 验证与边界

- 小池真实 Core 回归：取消／lock／shutdown／成功提交后仍持 plan，另一个 host 在编码前拒绝；最后实际 drop 才允许继续。默认 host 共享同一池，单元场景使用注入小池隔离。
- codec 调用计数证明额度不足时未开始编码；长度很小而 capacity 超标也拒绝；零 capacity 输出仍支付结构费用；失败保留 Dirty 且无 attempt。
- 编码线程暂停后 shutdown，不提前归还额度；工作退出后旧结果 InvalidHandle，新 host 可以继续。外层 writer 在 32 MiB 边界精确扩容，下一字节拒绝。
- 完整 Foundation：默认 Rust 75（Application 43／KDBX 31／Native 1），开发 KDBX 35、存储 18、vendor 定向 6、独立桥 2；fmt／Clippy／release、上游指纹、生产图／符号隔离、32 点 SIGKILL、Swift 静态／动态 ABI 与 36 点联合取消／恢复通过。日志 target/f2-plan-ownership-foundation.log。
- 24 组实际合成编辑再次通过官方 KeePass headless 与 KeePassXC 比较及再保存／Core 有界重开，实际候选另通过 32 点 SIGKILL。证据 docs/f2-plan-edited-preservation-evidence.json；本轮未重跑 OS 面板／实际沙盒，没有用户库／用户窗口操作。

产品没有保存／测试／调试入口，真实覆盖仍关闭。继续编码及解析中间分配、最坏样本测量、OS 权限变化和产品 dirty／冲突／恢复交互。
