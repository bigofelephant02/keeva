# flutter_rust_bridge 合同差距（A-05）

核对日期：2026-11-01；当前普通解锁以typed-unlock-contract.md为准，以下时间线保留历史证据。产品基线是 `Keelune_V1_SPEC.md` §13：Flutter 通过类型化 FRB 异步 API 访问 Rust 业务状态与命令，Rust 为唯一状态源。

## 当前代码状态

最新用户纠正：正常解锁不再四选恢复，已提交保存自动接续；typed restore新增scope-owned receipt和exactclaim/结束，78实际失败保留与自动成功通过。全产品简化仍缺，见automatic-save-resumption.md。旧9入口只是迁移内部合同历史统计，不得为其保留被用户取消的正常产品步骤。

- FRB 2.13 与 C ABI 使用同一 `vault_native` 静态库、同一 `vault_host::HostRegistry`；FRB 协议2，当前开发候选主ABI26（正式Release65仍ABI18）。生成绑定位于 apps/desktop/lib/src/rust/ 和 crates/vault_native/src/frb_generated.rs；启动先验证真实FRB协议，不回退旧桥接。
- 已迁的读取：HostState、统一全部/搜索/分组/标签/收藏最近扫描、分组树、条目详情/字段、历史与附件、当前库设置、结构历史、TOTP/生成器、备份浏览/验证、原文件恢复状态与私有恢复列表。HostState与字段读取的旧JSON/MethodChannel回退均已删除，不能据下面的历史段落重复实现。
- 已迁的业务命令：组织/库元数据/历史/回收站、结构撤销、条目工作区及Rust附件暂存消费、普通安全保存/每日备份、手动备份执行/检查、普通另存/完成/文件切换、主密码、普通及恢复解锁、整库备份恢复、已保存恢复记录清理及编辑授权/重新授权。附件导出已由A-05as经58真实导出/锁定/冷开及独立字节比较验收，正式安装以最新进度为准；A-05整体仍未完成。
- Flutter/Riverpod保存窗口导航、输入草稿和最小会话引用，统一ActionRegistry覆盖菜单/Toolbar/快捷键。Swift保留窗口、系统菜单、文件面板、书签/租约、剪贴板、安全输入、系统事件及本地平台存储；这些平台适配本身不是待迁密码库业务。

独立边界复审补充：旧路由源码0只描述旧清单。保存状态解释/库名JSON已由A-05bl迁Rust证明与typed投影，旧包装由A-05bk移内部harness；普通解锁writer已由A-05bm统一typed授权/确认/Rust claim并删除产品旧bind入口；首次unlock响应丢失的attempt-owned receipt已由A-05bn完成（含readonly/no grant），Rust/Flutter故障证据与76实际冷保存见typed-unlock-attempt-contract.md；完整桌面故障矩阵仍开放。详见swift-boundary-audit.md；均属原A-05，不新增顶层总数或9入口分母。Release72创建成功/冷开及74保存元数据发布/冷开与完整独立比较已补，完整故障验收仍缺。

## 仍需完成的合同

按当前 CoreBridge 路由核对，以下都是既有A-05范围，不另加顶层验收项。状态详见TASKS.md，顶层固定30/37、7项未完成。

| 业务范围 | 当前仍需迁移或收敛的调用 | 入口数 | 要求 |
| --- | --- | --- | --- |
| 新库创建 | createVault / recoverCreation / cancelCreate（A-05bi已删，待产品验收） | 3 | 类型化候选/提交/恢复，Swift只选址与接纳平台位置。 |
| 私有恢复副本 | saveRecoveryCopy / checkRecoveryCopy / openSavedRecoveryCopy / cancelRecoveryCopy（A-05bb已删旧源码，待产品验收） | 4 | 密码、认证已验收；目标执行/完成已接typed，待新候选GUI与独立比较后扣除。 |
| 放弃修改 | prepareDiscard / discard（A-05bg已删，待产品验收） | 2 | 原文件/记录见证、确认票据与撤销由Rust，平台保留书签和记录文件定位。 |

已验收口径仍有3组、9个待完成入口：创建3、恢复副本4、放弃2。这9条旧Swift业务路由源码现已全部删除，Rust typed实现与自动化通过；完整产品验收尚缺，不能按源码删除从9待办扣除。A-05bi最后创建组已迁，真实生产参数typed输出经独立KeePass完整重存比较和KeePassXC检查通过；Release72新建表单/取消实机通过，凭据提交等待用户亲自完成。旧创建Swift包装仅内部harness。附件导入经A-05az源码与验证核对，属于必要系统选址/借权读取与opaque暂存能力传输；Rust负责字节预算、五元身份、零化暂存及typed工作区消费，不能继续把它误列为另一组密码库业务迁移。保留单token回收能力，未调用的产品全量清理包装只留内部harness。详见native-attachment-import-boundary.md。

所有剩余迁移都必须保留原安全事务、原revision、source/session/epoch门禁及真实平台租约；没有异常回退到旧业务入口。C ABI变化同步维护header、Swift harness、错误映射及生命周期。B-07已在有限范围验收，完整A-05与B/F/G其余关卡仍开放。

统一条目查询见frb-entry-query-contract.md，命令分发见command-registry-acceptance.md；最新完成的限定切片以本文时间线末尾和progress.md为准。

## 迁移时间线（历史）

- A-05v已将Inspector字段元信息和批量标签计数迁至query_entry_detail；保留字段名/保护位/空值、标签、分组、图标及revision，删除Swift产品detail路由。真实wire/合并工作树验证见frb-entry-detail-evidence.json。当时保存/恢复/备份编排尚未迁移；普通save现由A-05y完成，其余业务仍不可宣称Swift已完全收敛。

- A-05y已迁移7处普通保存，删除CoreBridge save/daily编排，无fallback；Rust统一每日备份、expected revision及原保存事务，Swift只提供ABI2 scope和可选书签更新。真实wire/GUI/独立重开见typed-safe-save-contract.md。高风险修改分类、mutation、另存为和整库恢复仍开放。

- 2026-10-31 A-05z：组织/回收/库元数据/历史恢复/独立附件移除已用五个typed mutation入口，Swift产品mutate与风险分类删除；159项Rust/511项Flutter及Native harness验证，GUI另记。完整条目编辑创建、附件导入、主密码重设/另存/恢复等旧业务入口仍缺，不关闭A-05。见typed-mutations-contract.md。

- 2026-10-31 C-07：手动删除历史也通过typed content DeleteHistory，原始index+revision、Rust强制高风险点/加密候选、安全保存与撤销同原合同；无Swift产品修改分支。Release26实机与独立完整比较通过，C-07关闭；历史读取/字段值等其余旧业务接口和A-05全量迁移仍开放。

- 2026-10-31 D-05已完成query_structural_history与execute_structural_history强类型命令、Rust有界记录与逆向安全事务，safe_save显式expected_revision且已Clean回执失败可幂等核验；旧C ABI不新增业务入口。Release27/28已交付，不再将持久化Undo列为待实现。
- 2026-10-31 F-03w外部备份位置已交付Release28：settings-window仅窄平台选址/书签，全部备份IO使用既有Rust scoped ABI。backupList/backupVerify/backupRestore的业务MethodChannel、条目编辑/创建、主密码、另存及恢复等仍待typed迁移；本次没有把旧Swift编排搬成第二套Dart业务状态机。

- 2026-10-31 主密码迁移候选30ea6d9：query_save_state/change_master_password 已走 typed FRB，CoreBridge 的 changeCredentials 产品分支删除，Rust 负责强制保护点与原 revision 准入。595 Flutter/67 Native及独立凭据迁移通过，Release29实机提交仍待确认；正式28，完整 A-05/F-03 未关闭。前述主密码旧路径记录是历史状态。

- 2026-10-31 条目工作区迁移候选：commit_entry_workspace/add_entry_attachment/discard_staged_attachments接真实FRB；Rust持有零化暂存，Swift旧edit/createEntry/addAttachment业务路由删除。Native74/Flutter613+后续41定向及Release31有限合成GUI保存通过；普通unlock/create-vault、字段值、另存/恢复/备份等业务MethodChannel仍待清理。完整新建UI与故障矩阵另验，不关闭A-05。

- 2026-10-31 A-05ab关闭：Release31新建安全笔记与附件的真实备份失败保留/仅保存重试、自动选中新UUID、独立完整比较/重存及冷重开补齐；此前“新建UI待验”为历史状态。仅关闭条目工作区迁移，剩余unlock/create-vault/秘密字段读取/另存/恢复/备份等业务接口和全部父级关卡仍缺。

- 2026-10-31 A-05ac关闭：query_entry_totp/validate_totp_uri接真实FRB并删除Swift产品两个业务case；Core118/Native78、Flutter637+后53及Release32真实合成读取/复制/lock/cold、仅标题保存触发URI校验通过。Native clipboard仅通用写入有效期，不持TOTP业务状态。字段值/历史/附件列表和库生命周期/备份/另存/恢复仍待typed迁移，不关闭A-05。

- 2026-10-31 主密码typed成功路径实机已补齐：Release32隔离库由用户亲自输入/确认/提交；新旧密码认证探测、完整Canonical/重存/附件、精确原cipher高风险点及冷重开通过。此前Release29待提交是历史状态，不再作为当前阻断；完整失败/冲突矩阵及其它未迁移接口仍开放。

- 2026-10-31 A-05ad已关闭：历史page/detail/field与附件列表经typed FRB，删除Swift对应产品case；Release33的102历史/103附件分页、详情及编辑追加/取消验证通过。前文将这些读取列为待迁移是历史状态，具体证据见typed-history-reads-contract.md。普通字段读取迁移另记A-05ae，不据此关闭全部A-05。

- 2026-10-31 A-05ae关闭：query_entry_field承载Inspector显式显示/复制、非Protected网址显示与工作区读取；删除Swift field/copyField产品路由。复制绑定读取前clipboard context/revision、最后手势与所见库revision，Native83/Flutter683及Release34合成GUI验证通过。前文普通字段待迁移为历史状态；openURL仍有内部fieldJSON权威读取/最终revision安全核验，不宣称该平台入口业务已收敛。见typed-entry-field-contract.md。

- 2026-10-31 A-05af关闭：generate_password/generate_passphrase走真实typed FRB，复用Core生成及entropy规则，绑定workspace base/instance/phase；Native87/Flutter721与Release36预览/取消/原cipher不变通过。Swift旧生成及五个无产品调用分页/搜索case删除。openURL权威字段读取、库生命周期、备份/另存/恢复和残余旧状态通道仍需逐项清理，A-05未完成；辅助功能观察另归B-06。见typed-generator-contract.md。

- 2026-10-31 A-05ag：openURL额外要求Inspector所见expectedRevision，后台权威读取后exact比较，主线程原有revision/session/epoch/generation末端门禁保留，拒绝打开未展示的新版本地址。只修版本一致性；Native fieldJSON与URL规则仍待完整Rust typed授权迁移，不能将本项视为openURL迁移完成。见website-observed-revision.md。

- 2026-10-31 A-05ah：网址权威读取迁typed prepareEntryWebsite，一次性身份票据由Rust管理，CABI11 scoped consume直接交OS adapter；Swift fieldJSON/旧openURL与版本业务判断删除。候选40真实允许/拒绝/锁定和cipher不变通过，完整Foundation66/Flutter757+最终17通过；是否安装见current-application-installation.json。前文openURL待迁为历史状态，剩余六组见swift-boundary-audit.md，父A-05仍开放。

- 2026-10-31 A-05ai：V1产品KeyFile/组合流程真实删除（Flutter状态/参数/入口与Swift密钥授权状态/四picker分支），旧CoreBridge snapshot/plural附件清理通道删除；typed附件清理/设置snapshot仍有用保留。内部4凭据ABI无变化，758+最终9/analyze及隔离41有限GUI通过；六组必需业务还待迁移，不关闭A-05。

- 2026-11-01 A-05aj/ak：query_session_write_state原子读取dirty/recovery/permission reasons，删除旧页面writeStatus/editingState路由；收藏/最近规则移Flutter，Swift只保精确session/source绑定raw UserDefaults CAS，旧五业务case删除，实际跨库队列风险消除。Foundation68、Flutter769+最终13/analyze及隔离42持久化/lock/cipher不变通过；窗口标记/手动备份hasDirtyEdits等其余编排仍开放。详见两个合同文档。

- 2026-11-01 A-05al：Swift hasDirtyEdits和备份两处dirty规则删除；Rust main ABI12新增专用manual backup prepare并在发布/完成重复校验Clean，Flutter冻结typed所见revision。窗口仅UI位。Foundation68/Flutter770/analyze与隔离43备份/独立XC重开/原cipher不变通过，其他工作流编排仍开放。

- 2026-11-01 A-05am：query_backup_list/verify_backup走独立只读source-bound scope+typed DTO，不要求writer。删Swift两个JSON业务路由/helper与namespace派生；恢复使用已校验SHA/目录身份/revision票据C入口，薄C传输及Native重开仍未全迁FRB，其他库生命周期/草稿/文件切换债务保留。Foundation68、775+最后23/analyze、隔离44真实编辑→自动备份→校验→恢复/独立XC及45最终视觉通过，main ABI13。

- 2026-11-01 A-05ao：普通主密码解锁经typed unlock_vault，删除Swift普通unlock及codec/fallback路径；Swift仅prepare/activate文件和窗口能力，密码不经过普通MethodChannel。恢复草稿为独立restoreUnlock，仍待迁；详情/字段/历史/TOTP/生成器/库元数据修改等此前typed进展不应重复列为旧路径。Rust5+5/Application77/Foundation66、Flutter802及最终13/analyze、Release53cold/lock实机通过，见typed-unlock-contract.md。

- 2026-11-01 A-05ap：恢复解锁亦接typed restore_vault与owned双目录能力口（ABI14），删除Swift产品restoreUnlock和密码/恢复编排；创建、私有恢复副本、恢复记录管理/另存/文件切换及备份恢复重开仍缺。Native36/113/Foundation66、Flutter812及最终24/analyze、54真实恢复保存/独立2产物完整比较及最终55同Rust资格通过；见typed-recovery-unlock-contract.md。

- 2026-11-01 A-05aq：整库备份恢复接typed restore_verified_backup，Swift backupRestore及密码/恢复封装已实删；Rust独占验证/原revision/必须保护点/提交撤销，平台只借目录与通用reload。Native117/Foundation66/strictClippy、Flutter828及最终preferences22/analyze，56冷解锁后授权恢复与最终冷开、exactcipher/保护点及2产物完整独立比较通过；创建/私有恢复副本/记录管理/另存/文件切换仍开放，见typed-backup-restore-contract.md。

- 2026-11-01 A-05ar：已保存恢复记录清理接typed cleanup_saved_recovery与Core源独占ticket；Swift旧业务分支/retireSavedRecovery产品实现删除，历史C合同helper只编译进harness。原文件/缓存全文核对、AlreadySaved精确归档、并行KDF/epoch耗尽/迟到撤销均由Rust，Native124/Application78/Foundation66、Flutter840/analyze、57自然残留冷开清理/最终冷开及2独立完整比较通过；其余创建/另存/私有恢复副本/丢弃/记录管理仍待迁。见typed-recovery-cleanup-contract.md。

- 2026-11-01 A-05as：readonly附件导出接typed export_entry_attachment，新增ABI15/OutputScopePort1，Swift仅输出选址/目录cap，旧产品导出业务函数删除。精确原revision/epoch、create-only/0600、afterpublish及outeruncertainty由Rust。Native130/Foundation66/strictClippy、新Swift6四只读provider、Flutter853/analyze、58实机与XC bytes/原cipher不变通过，见typed-attachment-export-contract.md。

- 2026-11-01 A-05at：编辑授权/重新授权迁typed Rust，删除Swift旧authorizeEditing和生产reconcile/reauthorized编排；scope持有pending与精确confirm/abandon、共享owner及固定旧cookie。修复设置重试前未刷新权威资格造成stale registration，候选不重发。Native136/Foundation66/strictClippy、Flutter869/49/analyze、60真实撤权/取消/重授权/原候选保存/冷开、exact原cipher保护点及2完整独立保真通过；59真实失败如实保留。其余创建/另存/私有恢复副本/记录管理/丢弃/导入边界仍开放，见typed-editing-authorization-contract.md。

- 2026-11-01 A-05au：原文件打开/锁定后恢复状态迁query_recovery_state与ABI16/RecoveryReadScopePort1；Swift旧检查/投影和生产inspect helper删除，失败不KDF、只读降级也先刷新原文件。Native141/Application115/Foundation66/strictClippy、Flutter887/analyze、61真实四状态/损坏阻断/恢复保存/清理/冷开与2完整独立比较通过。未迁放弃票据、恢复列表、detached副本等仍开放，见typed-recovery-state-contract.md。

- 2026-11-01 A-05av：手动备份typed prepare/confirm/run/cancel复用同一Coreplan，OutputScope1持未确认候选、确认后可精确同目标重授；ReadyToCreate等待用户明确重试。删除Swift旧manualBackup/状态分支和Flutter旧共用备份分支，平台仅选址/能力/opaque owner。Native148/Foundation66/strictClippy、Flutter905+最终19/analyze、62真实取消/正常与权限失败检查重试/冷开、原cipher/自动存储不变及4完整独立保真通过；普通另存、私有恢复副本及其它A-05仍开放。见typed-manual-backup-contract.md。

- 2026-11-01 A-05aw：普通另存固定typed所见revision，删除Swift面板后重新采样；Rust普通Session Copy身份隔离与锁后精确释放已补，锁后进度查询合同保留。仅前置边界切片，不宣称saveAs/check/finish/openSavedCopy已typed；见save-as-request-boundary.md。

- 2026-11-01 A-05ax：普通另存prepare/confirm/run/finish/cancel完整typed，删除Swift普通业务路由/prepare包装，平台系统选址/书签/展示/文件接纳保留；ABI17/私有恢复mutation scope只借private目录，复用原plan/finishproof且不依赖已关闭旧session。Foundation66/Native161、938+最终269/analyze、四凭据授权转移、64实际权限失败/检查缺失/明确重试/副本解锁冷开及4独立完整比较通过。63误撤交接grant失败记录保留，64已修；私有恢复副本及创建/记录管理/导入仍缺，父A-05开放。见typed-session-copy-contract.md。

- 2026-11-01 A-05ba：恢复副本认证改用typed prepare/confirm/cancel，Swift prepareRecoveryCopy与产品认证包装实删；ABI18平台scope只借目录/原Rust见证，密码直接进入Rust零化。Native168/Foundation66/Flutter964、65关联与脱离原件各9项实机及4完整独立比较通过。目标保存/检查/完成仍旧流程，剩3组11入口；见typed-recovery-copy-auth-contract.md。
