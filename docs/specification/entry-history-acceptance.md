# C-07 条目与历史验收矩阵

基线为 `Keelune_V1_SPEC.md` §4、§5、§15 的 ENTRY-01/02、HIST-01/02。本文件只汇总 C-07 的有限闭环，不代替全部 G 项、VoiceOver、性能或发布验收，不更改顶层 37 项计数。

**2026-10-31 复核结论：C-07 的 ENTRY/HIST 验收已通过，顶层项已关闭。** Build26 的删除及 size-only 两条实际隔离 GUI 路径已通过独立完整 Canonical、独立重存再比较、XC 历史/附件及冷重开。Build25 的 IconID 失败保留在审计链中；Build26 修复后 IconID 0 保持，未扩大 normalizer。正式应用已覆盖为Build26，身份/hash与安装状态见current-application-installation.json；这不等于全部V1发布通过。

| 验收项 | 已有权威证据与适用范围 | 复核结论与边界 |
| --- | --- | --- |
| ENTRY-01：保护字段默认遮蔽，显式读取/复制；普通字段仍在 KDBX 加密 | [Inspector 证据](entry-inspector-visibility-evidence.json)、[typed detail 合同](frb-entry-detail-contract.md)、[Release20 实际绑定证据](frb-entry-detail-evidence.json)。Build26 在当前候选实际观察默认遮蔽、显式 reveal/hide、复制成功反馈及 Cmd+L 后秘密动作撤销，有限观察随 [size receipt](evidence/history-size-only-independent-state.json)记录。 | 通过有限产品合同：本轮不改字段值 Native 显示/复制路径；以既有保护位/授权与生命周期测试及本轮实际动作共同复核。没有读取剪贴板 bytes 或字段值，也不把复制成功反馈单独当成剪贴板内容正确性或全部安全审计证据。 |
| ENTRY-02：草稿取消不写盘、失败不丢草稿、保存成功才更新详情 | [Build23 typed save 实机证据](typed-safe-save-gui-evidence.json)：实际保存、备份失败密文不变、重试后独立完整比较/重存、冷重开及附件字节；[空间不足原生证据](sandbox-enospc-evidence.json)与[草稿原生证据](sandbox-formal-native-evidence.json)仅作其限定故障/持久化补充。[全 Flutter 525 项](evidence/history-delete-2026-10-31/flutter-full.log)含修改草稿取消、保存失败保留、只 save 重试和迟到撤销。本轮 Build26 实际打开宽编辑器、不作修改后取消，密文 hash 不变，有限记录随 [size receipt](evidence/history-size-only-independent-state.json)。 | 通过差分复核：workspace 的 DraftSaveCoordinator 与既有失败保留/取消逻辑未被历史删除改动，复用既有 Build23 GUI 与当前 525 项回归；本轮另有真实保存后独立磁盘比较。**未宣称本轮实机修改草稿后取消或注入工作区保存失败**；空编辑器取消不冒充修改草稿取消。旧 target 截图不作唯一证据，Native harness 不冒充主 Flutter GUI。 |
| HIST-01：数量上限独立生效 | [当前库设置 GUI 证据](vault-settings-ui-evidence.json)：Build17 实际将 HistoryMaxItems 改为 0，历史 3→0、HistoryMaxSize 不变、当前 2 条及附件保留，高风险快照等于前密文；它明确沿用旧 normalizer 排除项。[KDBX history 源码](../../crates/vault_kdbx/src/history.rs) `edited_history_obeys_existing_count_size_and_disabled_values` 分别设置另一上限为 -1 证明独立触发，且保留库内特殊值。当前 [Rust workspace 日志](evidence/history-delete-2026-10-31/rust-workspace.log)覆盖该测试。 | 数量侧已有实际 GUI + 独立 XC 读取证据，限定其当时比较范围；不能升级成当前候选所有元数据完整保真。 |
| HIST-01：容量上限独立生效 | [size-only receipt](evidence/history-size-only-independent-state.json)：Build26 实际只改容量为 1 byte，数量保持 -1，历史 3→0；实际高风险快照等于修改前密文。原输出及独立重存输出均完整 Canonical 比较通过，XC 原始限制值均为 items=-1/size=1，3 份当前附件字节一致，冷重开历史 0。 [构造记录](evidence/history-size-only-fixture-construction.json)保留前期准备状态，不代替最终 receipt。 | 通过。与独立数量触发证据组合，两个上限分别验证，没有同时调低两者来推断独立生效。容量按历史字段/二进制计算，不以整个 KDBX 文件大小代替。 |
| HIST-01：恢复旧版先保留当前版本，真实保存后报告成功 | [Build21 一次恢复保存实机证据](history-restore-save-gui-evidence.json)：历史 2→3、实际目录授权、完整 KeePass 比较及独立重存、XC 附件字节、冷启动历史 3 版本；[本轮历史互操作回归日志](evidence/history-delete-2026-10-31/history-interop-regression.log)包含 3 KDF × 2 cipher × 4 内部凭据模式，共 24 组合 × 恢复/反向恢复 = 48 快照的独立完整比较/重存/XC 附件检查。 | 恢复一次保存已有闭环证据。内部四凭据矩阵是兼容性测试，不表示产品提供 Key File/复合凭据 UI。本轮 typed 写路径和手动删除另有 Build26 独立闭环，不以 Build21 截图代替它们。 |
| HIST-02：XC 创建输入→Keelune 保存→XC 仍读历史/元数据 | [delete receipt](evidence/history-delete-independent-state.json)与[size receipt](evidence/history-size-only-independent-state.json)：独立 KeePass PlainXml→XC 2.7.12 import 实际创建 KDBX4.1，记录实际 XC 输入密文 hash；Build26 对此输入执行产品操作后，原输出及独立重存输出均完整 Canonical 比较通过，XC 读历史、元数据及导出 3 份当前附件字节通过。 | 通过所列合成路径。XC 构造对保留字段/标准空字段/内存分配标志的调整单列，不声称构造结果与原 seed 完整 Canonical 相同；**产品比较严格以实际 XC 输入为基线，normalizer 未改变**。此范围不是所有格式/凭据的产品 GUI 承诺。 |
| §5 手动删除所选历史版本 | [实现说明](manual-history-delete.md)、[定向56项](evidence/history-delete-2026-10-31/flutter-targeted.log)、[全525项](evidence/history-delete-2026-10-31/flutter-full.log)、[analyze](evidence/history-delete-2026-10-31/flutter-analyze.log)、[Rust](evidence/history-delete-2026-10-31/rust-workspace.log)/[vendor](evidence/history-delete-2026-10-31/vendor.log)/[Native](evidence/history-delete-2026-10-31/native-harness.log)。最终 [Build26 receipt](evidence/history-delete-independent-state.json)：原始 index0 只删一次，历史3→2；备份失败时密文不变，恢复备份目录后成功；新高风险快照等于操作前完整库；当前及其它历史保真、独立重存再比较、XC附件字节、冷重开2版均通过。 | 通过。先前 [Build25 比较失败](evidence/history-delete-independent-attempt1.log)与[失败产物记录](evidence/history-delete-2026-10-31/failed-release25.json)仍保留；CustomIconUUID 伴随 Builtin IconID 0→48 的丢失已由新候选修复，最终严格比较保持0。不是靠历史计数/截图或修改 normalizer 消除红项。 |

## 本轮源码对验收合同的影响

- `history_dialog.dart` 为已选版本增加“删除此版本…”及明确永久删除确认；说明当前条目和其他历史不受影响。删除接受后冻结原始 index、分页、刷新、字段揭示及另一动作；保存失败只重试 save。关闭失败候选不报告已落盘。
- `main.dart` 恢复与删除共享一次 mutation→一次 typed save，绑定同一 host/session/epoch 和列表所见 revision，并记录已接受的动作/index/revision。已有 dirty 先处理；lock/切库/关闭清除字段 controller，拒绝迟到结果。备份失败区分“未删除/未恢复”和“已保留但未写入”，只展示稳定错误说明。
- `bridge/mutations.dart` 把 DeleteHistory 原始 index 映射到 typed content endpoint；不重新读取最新 revision 后套用旧 index。Rust 必须强制高风险快照并在同锁核对 expected revision，返回该笔修改的 expected+1。Flutter 不重建风险规则。
- Domain/Application/KDBX/vendor 的目标是只删指定历史，不追加当前版本、不裁剪无关历史、不改当前字段/时间/标签/附件。Build26 的最终完整独立比较支持这个合同；Build25 的 IconID 失败说明旧源码/截图通过不足以证明数据保真。

## 关闭判断及证据边界

独立判断：**C-07 可以按其有限 ENTRY/HIST 范围关闭**。数量与容量独立触发、恢复先保留当前版本、XC-created 输入的保存往返、手动删除当前/其它版本保真及实际保护字段动作均有对应来源。此前唯一实际失败——CustomIconUUID 伴随 Builtin IconID 丢失——已在 Build26 上以不改 normalizer 的严格独立比较消除；不能再把 Build25 红项作为当前候选失败，但应保留其来源链。

复用范围必须随最终记录保留：当前 525 项测试与未改动的 workspace 协调器证明取消/失败保留回归；Build23 提供真实保存失败/重试与磁盘比较；本轮仅实机验证空编辑器取消 hash 不变，不声称本轮再次执行修改草稿取消。复制只观察显式动作和成功反馈，没有读取剪贴板内容。这样的限定不妨碍本项差分验收，也不能扩大为完整 G/VoiceOver、安全审计、所有平台/凭据 GUI、F2 全故障矩阵或真实用户数据库覆盖批准。

最终两份 receipt 已同步完整比较 passed、cold2/cold0；size receipt 含 ENTRY 有限观察及取消密文不变，六张 Build26 实机截图路径/hash 已归档，详见[本轮 GUI 汇总](history-delete-size-gui-acceptance.md)。此次复核未发现 C-07 范围内仍缺的唯一具体验收证据。主agent已逐receipt及截图hash核对并更新TASKS：固定37项中27项完成、10项未完成。所有证据只涉及合成数据库与合成凭据。
