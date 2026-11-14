# 主动恢复备份与已保存恢复草稿

基线：规格 §6.2/§6.3、A-04、F-03；本切片对应 F-03l，不关闭顶层验收或真实用户覆盖写入门槛。

## 已复现问题

cfe93be 前后的旧流程：合成库编辑→保存成功，恢复草稿是 AlreadySaved；主动恢复保存前备份后，原始密文精确恢复且 KeePassXC 可重开，但同一草稿的旧 base 又等于当前文件，因而被误判为 Unsaved。实际 Release GUI 提示“发现未保存的修改”，自动回归在 RESTORE_INVARIANT_202 失败。现场保留，未恢复或丢弃草稿。

## 当前合同

新增 additive `kl_local_restore_backup_recovery` 同步借用原库、备份、原 context 绑定的恢复目录三个完整 Native scope。ABI10/localABI1及既有结构布局不变。旧路径与旧双目录符号保留，因不能判断持久草稿，统一返回 RECOVERY_REQUIRED，不执行文件系统 IO；非法限额、无效上下文、锁定等业务错误仍按原验证返回。Swift 正式流程改用完整接口；私有目录便利方法只接受 app 自己解析的备份目录，外部位置必须单独授予能力。

在独占 Core restore ticket 下：认证备份，核对原文件，读取并校验原 context 的加密恢复 envelope。没有活跃记录时正常继续；有记录时必须是对应当前已保存密文的 AlreadySaved，Unsaved、损坏、冲突或错误目录拒绝。创建恢复前保护点后，按精确 envelope hash 归档已保存记录，再清除对应 Core recovery marker，最后原子替换原库并正常轮换。

归档保留加密内容，不永久删除。archive/link/fsync/移除活跃项均经过 Core→Native 发布 fence，陈旧 ticket不能清 marker，已有新版 envelope不会被旧 hash退役。归档后原库写入失败，旧文件和保护点保留；Core marker只清理精确归档对象，重新授权后仍能继续编辑，不会等待已不存在的活跃记录。归档失败不替换原库；不确定结果关闭旧会话并要求重新打开核对。

## 验证

Core local-write 98项、Native local-product严格Clippy通过。恢复矩阵每种 transport扩为20场景，新增：保存后恢复、保存后原目录只读、保存后恢复目录只读、在途未保存、冷启动残留未保存、冷启动冲突草稿。拒绝时比较原密文与活跃 envelope；成功退役或原库失败时比较加密 archive与原 envelope；原库失败后重新授权并编辑验证 marker清理。成功由 KeePassXC独立重开。原有锁定/撤销/外部修改/份数1等14场景保留。

当前隔离Release实际编辑保存→恢复→重新认证无误报，冷重开及10轮锁定解锁通过；两份加密档案保留，活跃草稿为0，最终密文与初始SHA-256一致且KeePassXC重开核对原标题。先前Impeller退出另由B-06aj规避，未将那次退出误报为GUI通过。默认reader/qualified六符号隔离通过；此记录时全量 Foundation 尚在运行，最终结果须以原始报告为准，开始运行不等于通过。Native harness 为合成 backend，不证明真实 App Sandbox/File Provider授权或冷恢复。外部备份位置设置、持久bookmark、VoiceOver及完整发布验收仍未完成。
