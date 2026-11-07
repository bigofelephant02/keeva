# ADR 015：有界 host 事件与生命周期快照

日期：2026-10-21。状态：接受 Foundation 轮询协议；不代表 Flutter/多 Engine 或异步订阅已验收。

## 决策与原因

Rust CoreHost 持有有限 journal，成功的状态变更与事件在同一 host mutex 下发布。事件只是 `{sequence}` 失效通知，不作为增量业务模型。消费者在变更后重新获取原子生命周期快照，避免镜像逐条应用时遗漏 source 刷新删除会话、授权撤销、全宿主锁定等关联变化。快照与其游标来自同一次持锁读取。

快照仅含 cursor、host generation、最多 64 个 session（handle/epoch/unlocked/source）及最多 64 个 source（handle/epoch/has_snapshot/read_pending）。不含条目、字段、路径、bookmark、凭据、加密数据或解密模型；也不包含尚未发布的在途解锁。source 曾发布空快照时 has_snapshot 仍为 true，字节是否合法由 codec 判断。

采用非阻塞、不消耗的拉取协议，保留每 host 最近 256 个事件，每次 1–64 个。没有 subscriber 注册、外部 callback、确认队列或消费者积压。每个消费者自己持有 cursor；慢消费者不妨碍其他读者或 writer。此选择便于先证明恢复语义，再在 F4 接入 Flutter 的调度/后台队列，而非引入现在尚无调用者的推送生命周期。

## 游标和恢复合同

- cursor = 唯一进程内 stream + 单调 sequence。stream 与 sequence 使用不复用的句柄分配器，sequence 可以跳号，不可持久化或自行计算下一值。
- `{0,0}` 仅作 bootstrap，返回 resync_required。外来 stream 返回 InvalidHandle；未来 sequence 或非法批量返回 InvalidArgument。
- 未溢出时 cursor 指向本次最后交付事件，watermark 指向当前尾部；按 cursor 分批继续可读到尾部。查询和尺寸探测不消费事件。
- 已丢失记录时 events 为空、resync_required=true。消费者先清除旧视图，再获取完整生命周期快照，并从该快照的 cursor 继续；不能仅确认 watermark 后继续使用旧模型。
- lock_all 清空 sources/sessions、递增 generation，保留 stream 和 journal 并发布变更。destroy/shutdown 使查询 InvalidHandle；无需交付终止事件，消费者必须清除失效宿主的本地状态。
- 所有成功变更均失效通知，包括 read begin/cancel/publish、source create/revoke、unlock/lock/close/lock_all。读查询、失败操作和撤销后迟到的解锁/读取不会产生新的成功状态。重复 lock 可能通知，消费者不得按事件数量推断特定动作。
- 全局数字耗尽不回绕：若变更后不能分配事件序号，宿主 fail closed 并释放全部 sessions/sources，返回 ResourceLimit；不可继续复用部分状态。

快照与查询都可能在返回途中被新变更撤销。消费者必须串行处理自己的 UI 更新，并在呈现保留结果前对照当前 Rust stream/sequence/generation、session epoch 和 handle 有效性；事件队列不是锁屏时限或数据清零保证。未经重验不得应用晚到的旧快照，也不能把投影缓存视为 Rust 的第二份状态源。KDF 本身仍不可中断，撤销只禁止发布。

## ABI v4

保留 v1/v2/v3 入口与原错误码，增加 `KlHostCursor`、`kl_host_snapshot` 和 `kl_host_events`。输出是 caller-owned UTF-8 JSON，最多 64 KiB；借用、零输出、尺寸探测和 BUFFER_TOO_SMALL 合同沿用 entries_page。短缓冲区不写入部分结果，探测与重试之间快照可变，调用者必须有界重试。C header 是 schema/状态码和生命周期合同来源。

Rust Domain 定义传输无关 DTO，Application 管理 journal 与原子快照，Native 负责 C/JSON 适配；未增加 Flutter/FRB/Swift/KDBX 依赖到核心。源码和验收见 `docs/f2-host-events-evidence.json`。

## 实际验证与边界

Rust 测试覆盖每类变更、读/失败不发事件、慢快消费者、256 个事件保留上限、分页、外来/未来游标、溢出恢复、并发 source/session 快照关联不变量，以及撤销后迟到结果不改变快照/游标。Swift 静态/动态 harness 从真实 C header 解码 JSON，验证实际合成库解锁/锁定后的快照、独立消费、不消耗的探测、短缓冲区、溢出后的锁定恢复与错误输出清零。常规 Foundation 同时回归原文件授权与协调、vendor、存储故障恢复。

两个消费者是两个独立 cursor，尚非两个实际 Flutter Engine。没有 FRB 推送、异步任务执行器、跨进程广播、自动文件监听、UI 展示或签名扩展验收；没有重跑实际 App Sandbox。生产写回资格/read-write 授权/dirty 恢复和全进程资源预算继续阻塞 F2 放行。
