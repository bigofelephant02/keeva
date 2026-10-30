# 持久化结构操作撤销验收

2026-10-31，V1 SPEC §11、TASKS D-05通过。固定28/37完成、9/37未完成。正式应用已更新Release27，来源15d2be9；安装hash见current-application-installation.json。

## 行为与架构

Flutter负责输入/草稿/密码库命令的焦点路由、菜单展示及保存重试；Rust保管有界会话记录、执行逆向命令并作为新事务安全保存。Swift仅转发原生菜单和系统文本响应链，不保管业务历史。记录不包含整库、密文快照、秘密字段或附件载荷；复制重做依源UUID与payload见证重新取得内容。

条目移动、标签增删、回收/恢复、复制；分组创建/名称与标签/移动/回收/恢复；批量移动/标签/回收/复制及多步均覆盖。精确恢复相对未选中兄弟的位置及标签差值；审计时间、PreviousParent遵循新事务，不回滚历史或已裁剪记录。首次创建回收站的撤销保留空系统回收站；禁用回收策略下恢复的逆向不启用策略。永久删除不承诺撤销；不支持的编辑、锁定、关闭、切换及重授构成记录边界。

候选接受与实际写盘分离：只有Clean或已核验CandidatePresent才推进一次游标，失败与真正Uncertain保留pending。外部改写拒绝覆盖。每条512KiB、绑定32条/16MiB、进程64MiB预算，复合steps/atoms/affected也在接受前检查。逆向删除自己创建的对象始终要求高风险保护点。

若磁盘已读回验证并进入Clean、仅外层回执失败，不回滚已确认事实；同epoch/authority/revision且原密文仍匹配时幂等确认，不备份、不重写、不重复游标。真正Uncertain仍走原reconcile。Flutter只重试同revision保存；保存成功但刷新失败明确提示已保存。输入不能Undo时不得回落密码库命令。

## 源码与独立验证

证据目录：evidence/structural-undo-2026-10-31/。

- Core116、KDBX最终128、Native最终60；Domain5/Host3。vendor23及独立fallback1通过。最终严格默认/all-features Clippy、fmt通过。Flutter最终557与analyze通过，3项新增读取故障证明inverse/save各一次且已保存反馈正确。
- 独立KeePass创建富内容输入，19场景126份原始/独立重存快照完整Canonical比较及XC当前附件字节通过，含批量、多步、首次/禁用回收站和外部改写拒绝。Canonical未修改。multi_step为三次分别save；多stage合并一次save另由Core/adapter测试证明，不冒称独立矩阵已覆盖。
- 真正失败/Uncertain、游标、epoch/regrant、pending预算、幂等确认由Core/Native真实KDBX测试覆盖。四凭据原生ABI通过，local-abi-menu-final.log归档hash与最终Release27完全一致；旧C ABI未新增业务命令，主ABI10/local1/scope2保持。
- 首次workspace Storage83中1项恢复后读取Conflict，原失败binary的exact及完整83复测均通过，未确诊根因。保留rust-post-review.log与storage-original-artifact-{exact,all}.log，不将首次失败改写为通过，也未放宽见证。

## 实际Release验收

三份独立合成库分别执行条目移动、标签增量、分组名称与标签修改，均实际保存forward、Undo、Redo。每个阶段经完整独立比较、独立重存再比较及XC附件字节核对，共18份文件；见gui-*-receipt.json及gui-state.json。未访问真实密码库。

原生菜单Undo、⌘Z/⇧⌘Z、搜索焦点禁用不fallthrough、锁定后禁用、冷启动解锁无旧会话记录均实际观察。截图接口不可用，因此证据为AX观察、文件hash和独立比较，不作为完整视觉或VoiceOver验收。

三类文件矩阵运行于Release27菜单分类修复前候选，随后只修单操作receipt kind（单条移动不再显示批量），补128项adapter回归、重建并实际验证最终菜单“撤销移动条目”与Undo成功。完整独立比较语义不受kind影响，未重复声称三类文件全部由最终二进制重新生成。两候选身份见release27-functional-identity.json与release27-identity.json。

正式应用签名/hash一致并覆盖~/Applications/Keeplune.app。旧正式26、隔离候选及构建.app正常退出、注销并移入废纸篓；仅应用包，未动密码库、密钥或容器。首个未实现Clean重试的27候选从未运行/安装，其不合格receipt保留。

## 不替代的门槛

本轮独立结构矩阵为合成纯密码AES/AES；不替代完整算法/凭据F2、App Sandbox、全P0、完整视觉、VoiceOver、安全/性能审计或发布验收。其余9个顶层任务仍开放，V1目标尚未完成。
