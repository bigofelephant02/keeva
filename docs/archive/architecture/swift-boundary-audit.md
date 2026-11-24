# Swift遗留边界核对

> 本文记录所列提交或发布候选的当时状态。现行项目规则见 [文档入口](../../README.md)。

## A-05bm 当前状态

c9955a4复审三项实现均已处理：保存证明/typed库名、普通writer typed授权与Rust claim、旧包装内部隔离。产品不编译旧bind constructor或通用state读取；保留平台身份/observer接纳门禁。签名75实机两次保存冷开和独立比较通过。首次unlock响应丢失已由A-05bn以Rust attempt-owned receipt处理，Native只管理opaque能力生命周期，76实际冷保存通过；旧9入口完整矩阵未验收，30/37、7未完成。以下分节为历史证据。

## A-05bl 后当前活跃边界

savedLocationState业务字段解释、kl_session_vault_name JSON已删除；Rust提供精确saved-location check/publish，Swift只封装平台元数据rename与identity门禁；库名来自Dart的typed投影。Source元数据发布在Core与Native共同门内，不是先读状态再无保护写文件。两次实际保存/冷开和完整独立比较通过。

c9955a4复审第1项已解决、第3项旧包装由A-05bk解决；第2项普通activateUnlocked→NativeLocalWriteBinding.init→kl_local_bind准入仍未迁完整typed授权管线。现有只比较authority的接纳检查属于必要平台身份门禁，不应为了删行直接去掉。下一切片复用typed编辑授权并删除产品旧constructor。

旧清单9入口全矩阵仍待验收，V1仍30/37、7未完成，不用旧路由0掩盖余项。

## A-05bk 后当前状态

仅内部使用的旧LocalWriteBinding业务方法及ReadSourceBinding.unlock已移出产品文件，旧附件描述类型也移内部harness。普通编译无11个业务成员名与4个harness grant访问器；legacy文件和编译条件均不在Xcode目标，编译器正/负验证及四凭据兼容harness通过，签名73构建通过（未实机运行73）。

以下c9955a4审计第3项已由此切片解决；第1/2项活跃保存证明/库名读取和普通writer准入仍未解决，继续归原A-05，不改变37总项或9入口验收分母。Swift代码量不是完成标准，Rust权威准入与完整产品验收仍需证明。

## 2026-11-01 c9955a4 独立复审：旧路由为0不是业务全清零

旧清单的MethodChannel业务路由已删除，这一事实不等于所有Swift业务实现或业务调用已迁完。复审明确发现：

1. CoreBridge.savedLocationState仍解析KlLocalState.phase/revision/saved_revision，refreshSavedLocation仍直接读取kl_session_vault_name业务JSON。bookmark IO本身保留，但其保存资格应由Rust窄证明提供，库名应取typed投影。
2. 普通activateUnlocked仍通过NativeLocalWriteBinding.init→kl_local_bind→save_attach_formal触发writer业务准入。规则虽在Rust，尚未走完整typed授权/接纳/确认合同；应复用现有authorizeVaultEditing管线和已有grant，无额外文件面板。
3. LocalWriteBinding/ReadSourceBinding仍将只被harness调用的旧edit/mutate/save/restore/credential/unlock包装编入产品；这些将移内部legacy扩展，不能仅以无产品调用为由说它们已经不存在。

这些是原A-05的内部边界债务，不是新产品需求，不增加37总项或原9入口验收分母。当前9入口成功/故障验收与上述内部边界必须都完成，A-05才可关闭。用户要求的进度不能用“路由计数0”掩盖这些事实。必要平台身份/authority检查、lease/书签、输入/窗口/菜单与原始本地偏好仍保留。

## 当前剩余（2026-11-01，Release64之后核对）

已识别的旧Swift业务路由源码剩余0入口：最后创建3入口由A-05bi删除，旧NativeNewVaultRequest移内部harness。对应类型化实现已汇合，但完整产品验收仍3组9入口（创建3、恢复副本4、放弃2），不能把源码清零当作A-05完成。Swift保留真实文件能力与授权、窗口菜单/输入/剪贴板、本地平台元数据及Rust权威证明后的文件接纳，未宣称Swift文件或所有C调用都应清零。附件导入是已核对的必要平台文件能力，业务校验/暂存/修改在Rust，不另计一组。窗口、菜单、书签、输入和剪贴板等平台适配保留。路由以对应版本源码为准；下文六组及行数为历史快照。


2026-10-31，候选40源码：产品Swift22文件约5094行，无import SwiftUI；CoreBridge1529行。这些行数含必要平台适配，不是全部可删除，也不作为验收目标。用户再次明确：不需要的实现直接删，不留重复路径。

仍待清理六组，全部归原有A-05，不新增顶层任务：打开/解锁/重载；创建及失败恢复；草稿恢复/放弃/已保存记录清理；另存/手动备份/文件切换；备份列表/校验/恢复；旧状态通道及收藏/最近元数据编排。

Flutter拥有内容、表单、导航、确认与错误交互；Rust拥有认证/会话/密码库和本地业务数据规则、保存/恢复/备份策略。Swift只保留macOS窗口菜单、系统选址、授权/书签/协调、原生安全输入、剪贴板与浏览器等薄系统能力。不能把整套Swift业务挪进Dart，不能只新增Rust接口却继续维护Swift同一协调流程。

已无调用的入口和V1不需要的产品KeyFile/复合凭据流程应直接删；仍必需的流程按完整workflow迁移后删旧实现。内部四凭据兼容测试与底层能力属于开发验证，不能伪装成产品入口。每次迁移同时报告删除路径和剩余范围；Swift平台测试仍必需，测试数量不代表业务继续放在Swift。

## 候选41实际删除

产品Swift22文件5038行，CoreBridge1473行（比40净少56）；Flutter主文件净少约167行。KeyFile/复合模式及4个原生选择/清除入口、旧CoreBridge snapshot和plural附件清理通道已删除，不再列为未来任务。设置独立snapshot与typed附件清理仍需保留。六组必需流程仍待逐条迁移/删除，未因此宣称边界已完成。见v1-password-only-cleanup.md。

## 候选42状态与本地元数据迁移

CoreBridge1398行；页面writeStatus/editingState路由和phase helper、五个收藏/最近业务路由及其排序/数量/去重规则已删除。Rust提供原子会话状态；Flutter管理本地展示规则；新增61行Swift仅原始偏好IO/CAS与平台会话防护。旧v1数据实机保留、冷重开/筛选通过。窗口标记/手动备份hasDirtyEdits phase推断仍属于后续窗口投影/备份迁移，不能据此称六组全部清空。见session-write-state-contract.md、local-entry-metadata-contract.md。

## 候选43手动备份策略与窗口标记

删除CoreBridge.hasDirtyEdits和两处手动备份业务判断；Rust专用备份用途在prepare/发布/finish及重复完成检查Clean，Flutter冻结所见revision，Swift不在系统选址后升级版本。窗口只接收精确source/session绑定UI展示位并在清理时撤销，Flutter表单修改也能标记。平台文件选址/授权与copy transport仍保留；普通SaveAs/切换、打开/创建/恢复及备份管理剩余编排仍待迁移，不称六组全部完成。Foundation68、Flutter770/analyze、Release43合成备份/独立XC重开/lock/原cipher不变通过；窗口标记实机与VoiceOver未额外确认。

## 候选45备份浏览与所见恢复保护

backupListJSON/backupVerifyJSON/backupVaultID/BackupFailure及两个旧业务case实删，Flutter删旧JSON列表/校验解析；Rust独立只读scope、命名空间/目录身份、分页SHA票据与瞬时认证接管浏览/校验。恢复产品不再收任意name/vaultID，所见verified票据+确认revision经Rust三scope核验。Swift仅代次固定目录provider、薄C借权与重开/书签适配；恢复尚有C传输/重开编排债务，其余打开/创建/草稿/另存继续开放。Foundation68/775+最终23/analyze、隔离44完整真实备份恢复与独立XC，最终45同Rust归档与列表视觉通过；AX/VO不冒称通过。见../archive/retired-workflows/typed-backup-browser-contract.md。

## 2026-11-01：删除无产品调用的字段校验

删除 `native/apple/FieldInputLimits.swift`、只覆盖该旧实现的 `field_input_limits_smoke.swift`、CoreBridge失效错误映射、Xcode源文件引用及Foundation旧测试步骤，共110行。全仓引用核对确认不再有调用或类型引用；现有Flutter输入提示及Rust字段边界保持原路径。Release编译、全仓引用核对及Foundation完整66阶段通过（删除旧校验编译/执行两阶段）。此处是无用代码清理，不代表打开、创建、保存、恢复与另存编排已全部迁移；A-05仍开放。

## Release53普通解锁

Swift旧普通unlock入口、普通密码Data及codec/fallback编排删除；Rust通过typed unlock拥有认证结果。新增Swift仅scope/ticket/平台接纳和精确展示撤销，不接收普通密码；新增平台防护使本轮Swift净行数没有减少，不以行数声称迁移完成。restoreUnlock仍保留恢复密码和现有C恢复路径；打开/创建、草稿/另存/文件切换及恢复重开继续A-05。Rust5+5/Application77/Foundation66、Flutter802及最终13/analyze、最终53冷解锁/lock和原cipher不变通过，见typed-unlock-contract.md。

## Release55恢复解锁

旧restoreUnlock分支、恢复密码Data、事务恢复/认证/writer创建编排及unlockPayload库名JSON helper已删除；普通与恢复解锁均直达Rust typed API。新增RestoreScopeBinding只实现双目录lease、owned注册/注销和现有writer平台绑定，属于必要系统能力；不以Swift净行数判断业务是否迁完。旧四凭据C/内部harness保留，不作产品fallback。当前待迁集中于打开/创建、私有恢复副本、恢复记录检查/归档、另存/文件切换及备份恢复C传输/重开；不重新列已完成的条目/TOTP/生成器/备份浏览等。验证见typed-recovery-unlock-contract.md。

## Release64普通另存与文件切换

普通saveAs业务case、候选准备及普通检查/收尾业务已从产品Swift删除并接typed Rust；旧NativeSaveAsBinding.prepare仅内部兼容harness。私有恢复副本仍有旧C认证/写入编排，现明确命名为recoveryCopy，不将其伪装成已迁完；创建、恢复记录与导入继续。新增Swift仅私有目录owned scope与系统选址/书签/opaque所有权/展示撤销，普通与备份共用平台适配。64修复实际交接时注销scope误关目录grant的问题；四凭据实际同grant借权和GUI副本立即/冷开通过。具体范围与证据见../archive/retired-workflows/typed-session-copy-contract.md，父A-05仍开放。
