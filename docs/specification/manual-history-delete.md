# 单个历史版本删除

规格§5要求历史可查看、恢复、手动删除，并且删除真实保存后生效。历史面板现在可选一个版本，点击“删除此版本…”查看说明，再确认永久删除；不改变当前条目或其它历史。恢复与删除共享一个修改/保存生命周期，接受候选后冻结版本索引、分页和其它动作，失败只重试保存，不再执行删除。

Flutter通过既有typed mutate_entry_content发送DeleteHistory、原始索引及用户所见revision。Rust在同锁进入Encoding时核对revision，强制操作前高风险快照（每日自动备份关闭也不跳过），保护点失败不接受候选。已有Dirty时先处理旧修改，不能把未保存状态当成受保护磁盘版本。锁定/切库/关闭清理可见历史字段并撤销迟到结果。

Domain增加DeleteHistory；第三方库类型仍仅在适配器内。KDBX适配器删除指定原始索引，不调用CreateBackup、不触发无关历史限额裁剪，不改当前字段、时间、标签和附件。vendor新增窄单项删除方法，复用既有资源引用重建，只回收被删版本新产生的孤儿binary；共享、其它历史/条目引用，以及未知未引用资源池保留。

源码验证：Application107、KDBX114、Native54共275项，vendor定向20项，Flutter525项及analyze、两种配置严格Clippy通过。新增实际加密重开删除及非法索引、mandatory/off/备份失败/旧revision不改变候选、共享附件引用/未知资源池测试；Flutter覆盖确认取消、原始索引保真、只save重试、锁定迟到、错误脱敏及700×600/2x文字。

首次KDBX测试在解析后插入Base64样式CustomData字符串，首次序列化重开触发既有解析类型识别。修正为先加密重开真实baseline，再严格比较值和类型，未修改产品解析器或放宽比较。失败日志移除完整断言值，保留测试名/位置。vendor不属于workspace，最初两次Cargo调用不适用，随后使用既有manifest及target/vendor-tests验证入口通过；不将失败命令称为通过。

既有24种KDF/cipher/凭据组合的历史恢复及反向恢复共48份快照，独立KeePass完整比较/重存复核与XC历史/附件字节回归通过（内部原生harness，非GUI）。

实际删除、容量独立触发清理、XC创建历史来源与独立客户端验证待补。C-07保持开放，固定顶层26/37完成、11/37未完成。常规Foundation、完整P0与发布关卡不据本文件宣称通过。

Release25实机备份故障阻断、恢复后单项删除、冷重开2版已执行，但独立全比较发现CustomIconUUID伴随Builtin fallback丢失（0→48）；Canonical不改，失败25不交付，修复后须复做实机及独立比较。详见progress与history-delete-independent-attempt1.log。

Builtin fallback修复已通过275项workspace、21项vendor定向/新增矩阵、两配置Clippy及24种历史互操作回归；Group/Entry/History保留原None/0/23语义。Release26重验尚待执行，正式24不变。

2026-10-31最终：Release26实机单历史删除、备份故障阻断/修复、严格独立比较/重存与XC附件、冷重开2版全部通过；同候选容量独立触发及冷重开0版通过。见history-delete-size-gui-acceptance.md和entry-history-acceptance.md。C-07现关闭，固定顶层27/37完成、10/37未完成；此前段落保留为按时点记录，不是当前失败状态。
