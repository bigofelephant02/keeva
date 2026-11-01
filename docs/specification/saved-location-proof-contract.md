# 保存后位置证明与库名投影（A-05bl）

此切片解决c9955a4边界复审中的Swift保存状态解释和库名业务JSON读取；普通解锁writer准入另做，完整A-05不据此关闭。

## 权威与发布

Core check_saved_location在单mutex中复用binding()检查token/live/source epoch/session revision，再要求authority非零且匹配、Clean、无attempt、revision=saved_revision=expected。publish_saved_location从同一检查一直持锁到一次封闭namespace action，期间无bulk IO/hash/KDF/等待或Core重入。Native C check/publish额外核对精确host registry/Context Arc/writer/token。主ABI23，FRB2，没有新业务FRB schema或新状态副本。

Swift删除savedLocationState字段判断与kl_session_vault_name/JSON helper，只调用窄status proof。NativeRecoveryWorkspace.rememberSelection保留完整CAS/private-file检查，序列化、写入、hash和同步均在Core锁外；最终rename是Core fence→Native lease.publish。为避免Native IO锁→Core反序，在同次withDirectory授权栈内短withDescriptor复制一个owned FD，IO结束即关闭，任何FD均不传Rust或逃出同步能力栈。原其它Sources读取路径不改；vault lease外层也只做短前后检查。临时文件仅为该次owned staging，拒绝出版时清理，不改旧记录。

Dart保存确认后复用typed queryVaultSettings，只有epoch和expected saved revision精确匹配、名称在传输限额内才vaultNameVerified=true；name=null可表示可信未设置。名称读取失败/旧revision时仍调用Native尽力更新书签，但不改标题。平台在自身Rust proof下决定可否改元数据。任意可选刷新失败均不能撤销已确认保存，也不能自动再写一次。

## 验证

Core4与Native3目标测试包括错误owner/token/epoch/authority/revision、dirty、同revision在途attempt、authority替换、source刷新、close/lock/shutdown、无效action不调用、错误透传及action与检查共享Core锁。Swift workspace测试验证拒绝发布后旧版本/无pending残留、成功恰调用一次。严格Clippy、Foundation66/281.936秒、Swift6、旧包装负编译隔离、Flutter1114/定向124/analyze通过；Dart新增13项包括name失败/错revision/锁定及平台拒绝不重做save。

签名Release74实际同源冻结通过，隔离helper只打开已标记的内部合成副本（已有1个标题条目）。首次明确目录授权后改名Synthetic Typed Metadata，窗口正确更新；冷启动解锁后再次改为Synthetic Location Restored，无授权面板，第二次冷启动正确保留库名和编辑能力。没有改主密码、历史限额或条目内容。Sources无pending残留，之前Documents中的用户创建合成库hash不变。

两次保存各经官方KeePass2.61.1完整Canonical比较、独立重存后再次完整比较，以及KeePassXC原件/重存件检查。比较只允许显式Name/NameChanged/SettingsChanged差异，其余条目、历史、附件与元数据保持。官方KeePass源码逐文件未改，自有oracle扩展参数复用原比较规则。独立检查期间快照hash不变，不记录解密XML。证据evidence/saved-location-proof-2026-11-01/。

source/helper签名、主text、Flutter等价与source hash核对通过；临时app退出注销移Trash，合成文件与容器保留，正式65未更新。普通解锁writer准入、原9入口完整产品矩阵与其它V1关卡仍开放；固定30/37完成、7未完成。
