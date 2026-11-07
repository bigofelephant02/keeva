# ADR 022：Core 保存生命周期与尝试快照身份

日期：2026-10-22。状态：首切片 Core 合成模型验证通过；后续真实合成 KDBX 编辑、Native 联合栅栏及独立重开见 ADR 023，F2 未放行。

## 决策

Rust CoreHost 是 revision/saved_revision、dirty、编码、准备、保存中、冲突、待恢复、结果不确定及需重新打开状态的唯一业务来源。新增 save 模块只在 Application 的显式 dev-fixtures 或单元测试下存在；产品 Native 不增加编辑/写入接口，write_status.can_save 继续 false，不向用户展示内部状态或工程诊断。

模型改为 Arc<Mutex<Box<dyn VaultDocument>>>，独立于 host 生命周期 mutex。分页/格式检查/编码不持 host mutex，锁定和授权撤销可在编码暂停时立即推进。投影交付前再次检查 epoch；分页还核对 revision，避免旧投影贴上新 revision。编辑的单字段变更在 model→host 锁顺序内执行，adapter 必须先验证再原子修改，不能在这里执行编码、IO 或 KDF。

每个绑定保存原始加密身份、StorageVersion、权限 generation、source epoch 及 revision。编码借用凭据，不在 ledger 留主密码/keyfile；编码结果在锁外计算 SHA-256，最多 32 MiB。最多 64 bindings/64 attempts，最多 4 个 Encoding/Prepared/Saving。SavePlan 持加密字节，ledger 只记尝试前后的加密身份与元数据，不 Debug/Serialize 密文、摘要、字段或凭据。

每次尝试的 ticket 绑定 session epoch、host generation、权限 generation、source epoch、revision 与唯一 attempt。Core 发布栅栏持 host mutex 只执行可信的 Native fence 和封闭 namespace syscall：锁顺序必须 Core→Native grant。Native revoke observer 必须在 grant mutex 之外同步调用 Core 撤销；不能倒序获取、从 action 重入 Core/registry、做批量写入/hash/sync。后续联合接线与验证见 ADR 023。

## 完成与恢复

- lock/close/lock_all/shutdown、写权限撤销、source 读取刷新开始/发布/撤销和同 source 其他会话锁定，都使旧发布 ticket 失效。未编码完成的尝试取消，迟到 plan 不交付；已有候选身份的尝试保守保留为 Uncertain，不能直接重试。
- commit 返回成功仍不足以清 dirty；Core 接受重新观察的完整加密快照，核对本次候选身份和有效版本。错误身份/不确定结果保留 attempt；冲突/恢复失败也不伪称保存。
- 成功或明确恢复到候选后，更新只读 source 缓存及 epoch，撤销同一来源的其他旧模型，保留当前会话新 revision，避免下一次 unlock_source 又读到旧密文。更新后的缓存超过预算时，不报保存成功，清除该旧缓存并使来源旧会话失效，保留尝试供恢复。
- 恢复只在 Native 已经协调 sidecars 并重新读文件后调用；不能与仍 live 的 Prepared/Saving 竞争。即便 journal 已经 Clean，也对照 attempted identity：候选在场、原始在场、未知外部内容三者分别处理。未知内容不覆盖、不丢记录。
- 同一仍解锁模型重新授权必须保留未保存 revision；关闭后新会话重新关联需要实际快照匹配。解绑/重新授权不会把未保存改动变成 Clean。锁定可丢弃内存中的未保存明文，保留非明文尝试元数据；产品编辑/锁定 UX 尚未提供。shutdown 后旧 host 不能再交付任何成功；进程退出后的恢复仍依磁盘协议，尚无持久化 Core recovery registry。

## 当前证据与后续

Core 27 项测试通过，其中覆盖错误成功身份、已清理 journal 的候选身份确认、迟到编码/发布/完成撤销、真正的 64 MiB source 缓存耗尽、同源其他会话失效、source 刷新/撤销、重新授权不清 dirty、以及模型查询/编码不阻塞锁定。默认 Rust 合计 56（Application 27/KDBX 28/Native 1），原存储 18/vendor 3/开发桥 1、32 点 SIGKILL、Swift ABI v5 与权限/事务 harness 全部通过；日志 target/f2-core-save-state-foundation.log。

这一步的编辑与编码仍使用单元测试合成模型，不能代替 KDBX 编码正确性、真实 Native 联合栅栏或独立客户端验收。下一项为独立 SyntheticEditCodec、开发桥中 Core→Native 发布/撤销接线，再验证实际合成 KDBX 的字段历史/附件保真与故障恢复；不把测试能力打包进产品。

后续更新：dirty 源禁止静默刷新、真实 encoder permit 随工作归还、条件 authority 撤销、缓存耗尽时拒绝迟到解码及真实 KDBX／Native 联合验证已在 ADR 023 补充；以上测试数字为首切片历史记录。
