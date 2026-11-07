# ADR 048：另存副本的创建事务与Core联合发布

日期：2026-10-23。状态：正式创建适配器与Core进度／故障核对已实现；Native／Swift与另存界面未接入，4.0产品仍只读。

## 正式创建链路

`UpgradeCopyDestination`只接受确切目录descriptor、文件名与显式平台fence，保留目录身份／单文件状态和唯一target handle，不保留FD／路径／平台授权。复用正式filename-bound journal、create-no-replace原子发布、文件／目录同步和事务恢复。没有replace参数或原库locator；既有文件、硬链接或保存中出现的未知文件均不能被此接口覆盖。

Core的copy计划新增Prepared／Creating／Reconciling／NeedsReconciliation／Created；所有状态均在Rust，不进入UI业务镜像。第一次创建绑定唯一target，失败不能悄悄换目标或重试。编码候选之外，在任何IO前另预付最大32MiB验证snapshot与元数据；完成接收snapshot所有权，先在生命周期锁外比较完整密文，再释放实际snapshot，最后发布结果并归还额度。空、超限capacity、零版本或非候选内容不报成功。

每个namespace动作按Core锁→plan状态→平台grant的固定顺序执行单个sealed mutation；大量读取、hash、stage、sync均在短锁外。Core会核对host stream、session／epoch、generation、revision和source epoch／pending读取。host stream用于跨host状态归属，即使锁定后仍能读取本计划的无秘密进度。

在途publication被丢弃、任何IO错误、未知内容、锁定或完成前撤销均保留NeedsReconciliation。显式reconcile必须使用原target和新有效授权，先处理已知存储事务，再比较目的文件：候选完整存在才Created；核对后确实不存在才回Prepared；未知字节保持不变并拒绝。accessor外层在inner创建成功后仍可失败，因此提供`accessor_failed`降回不确定；它须在完整accessor结束后调用，不能把inner返回值直接发送给UI。

产品Native须保持destination／plan owner并把真实scope借给适配器；当前正式Native不启用copy-upgrade、没有新增C ABI或产品写入入口。内部验证的synthetic fence绝不作为产品授权。

## 验证与限制

新增七项联合存储回归：创建中文副本且原文件不变；同名原库拒绝／未知内容保留／禁止换target；撤销后明确核对才重试；逐个namespace执行后注入失败不误报成功；锁定前拒绝全部IO；平台检查暂停时Core锁定立即返回且无迟到发布；完整accessor结束失败降回不确定并以原target核对。正式存储合计18项。

新增三项Core进度回归：publication丢弃／未知内容与原target核对、短发布后锁定不报Created、验证snapshot编码前预付且消费后归还。Application合计53项，KDBX copy-upgrade46项。Foundation包括正式copy存储特性；常规整体测试、Clippy、默认Native隔离及既有Swift正式保存回归分别记录实际结果。

24组官方KeePass认证4.0输入→Core转换→本适配器真正创建4.1副本→独立字段／保护／有序历史／附件字节与再保存／XC语义附件／Core重开，原文件不变。用于额外SIGKILL的输入为实际4.0源和本轮正式创建的4.1候选，覆盖path／FD／authorized create与replace的48个存储点；这些是字节事务证据，不等同Native或Core copy业务状态的跨进程恢复，也不等同物理掉电。

源文件的外部变化检查、真实Native scope及晚到回调、C header／Swift生命周期接线、NSSavePanel与目录授权、目标来源绑定／重开、真实沙盒／GUI升级仍待完成。完整目标和第3项未完成。当前运行的用户试用窗口／旧包没有被操作或替换。证据见macos-copy-create-evidence.json。
