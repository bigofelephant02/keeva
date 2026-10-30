# Rust 每日备份准入

> 本文记录当时限定切片。后续ABI2与普通typed保存已由A-05y完成，当前状态见[typed-safe-save-contract.md](typed-safe-save-contract.md)；本文“尚未接产品”的句子是当时的历史边界。


Swift保存路径已删除kl_backup_due的query-then-create分支。现有private/scoped create入口由Rust ensure_snapshot决定同UTC日复用已有Automatic/HighRisk，或创建新点；HighRisk始终新建。底层force create仍保留，Manual不参与此存储。

按目录dev/inode及vault ID的有界Weak锁串行本进程索引读改写；不是跨进程锁。复用须对应普通、非空、<=32MiB文件，缺失/异常拒绝。时钟回退时本次HighRisk仍保留；Automatic若按既有轮换无法保留，发布前拒绝。两条ABI创建均在任何IO前预检输出，失败out_len=0。授权撤销和发布不确定合同保留，未扩大写入资格。

验证：Native27/Storage83全部通过，Clippy -D warnings及fmt通过；严格Swift真实临时目录验证private/scoped同日复用、高风险新点、次日新点、短输出无IO和撤销，5份快照逐字节等于合成原库。初次新private harness未建立0700目录而触发既有拒绝；补齐平台调用前提后通过，保留attempt1日志，没有为此放宽产品权限。Release21构建及签名检查通过。日志与源码观察指纹见evidence/rust-backup-admission-*和release21-build.log。

这只迁移每日快照准入，尚无typed FRB写入口。Swift仍有开关/高风险分类、保存、另存为和恢复编排；A-05保持开放。当前V1固定26/37完成、11未完成。当前实现不证明快照已通过密码认证，也不证明跨进程并发、外部文件篡改或完整Foundation/发布关卡。
