# 类型化整库备份恢复

> **历史记录。** 本文保留旧流程或旧版本的证据，不作为当前产品范围、开发任务或验收依据。现行范围见 [V1 规格](../../specification/Keelune_V1_SPEC.md#v1-明确不做)。

本切片属于 A-05，需求基线为规格 §6.3、§7、§13.4。Flutter 负责选择、确认、凭据表单、错误与重新打开的交互；Rust 负责验证票据、会话/版本资格、必须的安全快照、原子替换和成功后的会话撤销。Swift 只提供 owned 目录能力、系统授权与文件重新定位，不再接收恢复密码或决定恢复业务结果。

## 合同

`restore_verified_backup` 接受现有 writer scope、源绑定的 backup read scope、Rust 校验票据、确认前观察到的 revision、备份保留数与密码；返回确切 host/writer/session/epoch/read registration/verification token 回执，错误为枚举。密码进入 Rust 即 Zeroizing。没有新增 C ABI，现有 ABI14 继续兼容独立 harness。

同一 HostRegistry 检查 reader/writer 的 host、session、源命名空间与 epoch。确认时冻结 revision；若尚无目录写权限，Flutter 请求平台授权后复查原版本，不能把用户确认的版本升级为后来版本。取消授权或期间锁定/修改均不提交恢复。无论日常自动备份是否开启，整库替换前必须创建高风险安全快照。

RestoreOperation 在借用作用域外持有：只有所有目录回调及 writer 最终资格检查完成，Rust 才完成恢复并撤销旧会话。否则普通保存口的尾部检查会把有意的会话关闭误判为失败。写入后作用域撤销、回执不匹配和未知传输失败一律按结果不确定处理，不自动重试。失败发生在替换前则保留原文件；成功/结果不确定时清理旧模型。

成功回执属于已关闭的旧会话，Flutter 不再查询该旧 token；清除内容后通过通用平台 `reload` 重开同一位置。重开失败按已可能恢复处理，关闭当前确切 selection，提示重新打开核对。平台 `closeSelection` 只撤销匹配的文件选择。旧 Swift `backupRestore` 分支与 `restoreVerifiedBackup` 封装已删除，不能回退。旧 C ABI 和仅内部 harness 使用的低层兼容恢复入口仍保留，不声称所有 Swift 业务迁移完成。

## 验证状态

Rust local-product117项串行通过，其中4组typed恢复测试覆盖真实不同cipher恢复、自动备份关闭仍必须保护、dirty/原版本/来源/票据/hash/密码拒绝、作用域前后撤销及结果不确定；Foundation66阶段与strict all-features Clippy通过。Flutter全量828通过，最后仅测试新增重开故障后22项preferences与analyze通过，不冒称另跑全量829。Release56构建、最低系统版本与严格签名通过。

隔离56实际修改名称并保存，确认原cipher自动备份存在；正常退出冷启动后，仅普通解锁再浏览/校验备份，恢复请求确实显示目录授权。授权后恢复回锁定页，解锁原库名，最终冷重开及cipher不变。恢复文件exact等于所选原cipher，高风险快照exact等于修改后的恢复前cipher。2产物经完整KeePass Canonical、独立重存、KeePassXC当前附件字节/全部历史及cipher/compression/KDF比较通过，normalizer未改变。首次独立比较因fixture目录中的应用framework符号链接被严格检查拒绝；正常退出、注销并移走helper后原规则通过，没有放宽目录或Canonical检查。

证据见evidence/typed-backup-restore-2026-11-01/；复现内部比较用scripts/verify_typed_backup_restore_gui.py。所有密码库和凭据均为合成，fixture与工具不进入产品；没有读取真实库或新凭据操作。GUI未遍历全部故障，真实VoiceOver与完整P0/发布关卡未通过。父 A-05 保持开放；固定顶层30/37完成、7项未完成。
