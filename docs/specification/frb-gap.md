# flutter_rust_bridge 合同差距（A-05）

核对日期：2026-11-01；当前普通解锁以typed-unlock-contract.md为准，以下时间线保留历史证据。产品基线是 `Keelune_V1_SPEC.md` §13：Flutter 通过类型化 FRB 异步 API 访问 Rust 业务状态与命令，Rust 为唯一状态源。

## 当前代码状态

- `flutter_rust_bridge` 2.13 已在 Flutter/Rust 依赖中；生成绑定在 `apps/desktop/lib/src/rust/` 和 `crates/vault_native/src/frb_generated.rs`。
- FRB API 已并入 `vault_native` 的**同一静态库**；Native C ABI 和 FRB 读取同一个 `vault_host::HostRegistry`，避免两个业务状态源。
- `apps/desktop/lib/main.dart` 的 `synchronize()` 优先调用 `hostStateTyped(hostHandle)`，从生成的 `BridgeHostState` 直接校验会话；类型化读取失败时不再回退 MethodChannel 的 `snapshot`，按锁定类/连接类错误撤销当前 UI 会话。HostState 与默认列表的 FRB 业务错误已是稳定 `BridgeReadError` 枚举。旧 JSON HostState、任意 host 读取及冗余 All 分页包装已删除，只保留显式 host 的类型化入口；FRB 协议版本为 2，Native C ABI 现为 14。
- 启动必须完成 FRB 初始化与协议版本检查才挂载密码库界面；失败不再静默进入旧桥接路径，显示不含内部细节的重试状态，重试前清理失败初始化。
- Swift 解锁结果传入实际 Rust host 句柄，FRB 按该句柄从同一 HostRegistry 查询。条目列表的全部/搜索/分组/标签分页已通过统一 BridgeEntryQuery 走会话绑定 FRB；收藏/最近的库内扫描也复用该接口。分组树分页也已迁移 query_group_page，保留层级、标签、回收站/回收状态和条目数；本地收藏/最近元数据、详情字段元信息已由A-05v迁移；普通安全保存已由A-05y迁至typed safe_save，Swift只借scope和刷新书签；字段值、unlock/recovery/另存为等仍经过旧业务路径；条目工作区/主密码/TOTP已分别迁移，见下文。
- 当前库设置增加 `query_vault_settings` 类型化只读查询，复用同一 HostRegistry；完整 host/handle/epoch 绑定、revision、原始 nullable i64 历史上限及回收站投影直接生成 Dart/Rust 绑定。Rust 在途锁定/关闭撤销及 Dart 缺省/无限制/大整数/错误脱敏已覆盖；已接产品当前库设置读取，修改仍是旧Native命令加typed普通保存，不据此关闭 A-05/F-03。见 [vault-settings-frb-contract.md](vault-settings-frb-contract.md)。
- ActionRegistry 已接入搜索、新建条目、保存、打开、新建库、另存为、设置、侧边栏和 Flutter 锁定；原生消息、快捷键及对应 Flutter 入口共用执行，原生菜单可保存活动草稿。原生系统锁定继续直接撤销 Rust 会话。Riverpod 已接管独立窗口作用域的侧边栏/窄窗页面/中等窗口临时面板导航；Riverpod 也已持有类型化会话引用与界面操作代次，兼容 MethodChannel 参数为只读映射；条目/批量动作已接入统一分发；Riverpod 已接管字段/分组/模板/标签的草稿历史栈与输入合并定时器；Riverpod 也已持有草稿阶段与实例代次，约束加载/保存和迟到结果；附件草稿元数据/暂存 token/移除集合也已由 Riverpod 管理并按作用域清理；当前字段/元数据也已进入 Riverpod provider，参数化分组动作已统一分发，旧逐字段弹窗已删除；条目/分组暂存写盘与批量授权协调已抽离，其他桥接业务和对话框编排仍待清理。

统一条目查询的字段、边界和生命周期见 [frb-entry-query-contract.md](frb-entry-query-contract.md)。

## 尚未通过的合同

1. HostState 的结构化响应、显式 host 句柄及稳定错误枚举已落地；HostState 的 MethodChannel 异常回退已移除，并区分锁定类/连接类错误；旧 JSON API 已移除，尚未迁移的 MethodChannel 查询/命令仍待处理。
2. 统一条目列表查询已迁移：全部/搜索/分组/标签及收藏最近扫描都使用 host + handle + epoch + offset + BridgeEntryQuery，返回强类型分页和稳定错误，不存在列表异常回退。Rust 四类查询的 lock/shutdown 在途撤销矩阵与参数路由已覆盖；分组树分页已迁移，详情元信息已迁移，字段值等其余读取仍待迁移。
3. 写入路径迁移时保留 macOS 原生文件能力、安全事务、错误分类和现有故障注入结果。FRB 与 MethodChannel 并存期间不得建立第二套 Rust 状态源。
4. Riverpod与菜单/Toolbar/快捷键ActionRegistry有限范围已于B-07验收；继续清理尚未迁移的Rust查询/命令，见command-registry-acceptance.md。

以上剩余业务合同对应 `TASKS.md` 的 A-05，**尚未完成**；B-07已独立验收。A-05k–r 覆盖 HostState、统一列表查询、启动门控、显式 host 路由、稳定错误和在途撤销；其余读取/写入路径及状态/动作层仍未达到完整合同。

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
