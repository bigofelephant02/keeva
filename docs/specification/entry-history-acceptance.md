# C-07 条目与历史验收矩阵（待最终复核）

基线为 `Keelune_V1_SPEC.md` §4、§5、§15 的 ENTRY-01/02、HIST-01/02。本文件只汇总 C-07 的有限闭环，不代替全部 G 项、VoiceOver、性能或发布验收，不更改顶层 37 项计数。

**2026-10-31 当前结论：C-07 仍开放。** 正式应用仍为 Build 24。Build 25 已完成源码验证及隔离 GUI 删除/冷重开，但独立完整比较失败，未安装为正式应用；不能凭版本数变化或截图把手动删除判为通过。后续修复必须以新的实际产物复验，保留失败证据。

| 验收项 | 已有权威证据与适用范围 | 当前状态 / 闭环所缺 |
| --- | --- | --- |
| ENTRY-01：保护字段默认遮蔽，显式读取/复制；普通字段仍在 KDBX 加密 | [Inspector 证据](entry-inspector-visibility-evidence.json)：普通 URL 自动展示、受保护 URL 不自动读、锁定清理及实际 Native 验证；[typed detail 合同](frb-entry-detail-contract.md)与[Release20 实际绑定证据](frb-entry-detail-evidence.json)：元信息投影不包含字段 value，保护位保真；[Build25 GUI 取消记录](evidence/history-delete-2026-10-31/cancel-state.json)记录实际当前保护字段遮蔽。 | 既有有限证据可复用。本轮新增的是历史删除及 typed mutation/save，不改变字段值的 Native 显示/复制路径；不能把元信息查询测试当成复制授权测试。最终候选应确认保护字段仍默认遮蔽、显式动作及 lock 后清除；没有当前证据时不把所有安全/复制生命周期扩大宣称通过。 |
| ENTRY-02：草稿取消不写盘、失败不丢草稿、保存成功才更新详情 | [Build23 typed save 实机证据](typed-safe-save-gui-evidence.json)：实际保存、备份失败原密文不变、重试后独立完整比较/重存、冷重开及附件字节；[真实空间不足证据](sandbox-enospc-evidence.json)：源文件及 dirty 保留、释放空间后同候选重试并独立重开；[Sandbox 原生草稿证据](sandbox-formal-native-evidence.json)：取消/恢复与持久化边界，明确并非主 Flutter GUI。当前 [全 Flutter 525 项](evidence/history-delete-2026-10-31/flutter-full.log)含 workspace 取消、失败保留、只 save 重试和迟到撤销。 | 既有成功/失败证据可复用，但 Native harness 不替代 GUI。`main.dart` workspace 仍经 DraftSaveCoordinator，普通保存改用同一 typed safe_save；本轮历史回调复用 MutationSaveCoordinator。旧 `target/c07-*.png` 仅由 TASKS/progress 记录，不把已清理的构建截图当成唯一可复核证据。当前候选独立比较红项修复后，需确认实际保存/详情与磁盘一致。 |
| HIST-01：数量上限独立生效 | [当前库设置 GUI 证据](vault-settings-ui-evidence.json)：Build17 实际将 HistoryMaxItems 改为 0，历史 3→0、HistoryMaxSize 不变、当前 2 条及附件保留，高风险快照等于前密文；它明确沿用旧 normalizer 排除项。[KDBX history 源码](../../crates/vault_kdbx/src/history.rs) `edited_history_obeys_existing_count_size_and_disabled_values` 分别设置另一上限为 -1 证明独立触发，且保留库内特殊值。当前 [Rust workspace 日志](evidence/history-delete-2026-10-31/rust-workspace.log)覆盖该测试。 | 数量侧已有实际 GUI + 独立 XC 读取证据，限定其当时比较范围；不能升级成当前候选所有元数据完整保真。 |
| HIST-01：容量上限独立生效 | 同一 Rust 测试以数量 -1、容量为当前快照的实际计算大小，验证容量独立修剪；计算采用历史字段/二进制内容而非 KDBX 文件大小。 [size-only fixture 构造记录](evidence/history-size-only-fixture-construction.json)已准备实际 XC 输入，数量保持 unlimited，仅计划将容量从 unlimited 改为 1 byte。 | **待本轮 GUI size-only 实际保存、独立比较、快照与冷重开。** 构造记录 `gui_action_performed=false`，不得称已完成容量 GUI 验收。应证明数量值不变且非数量触发，当前条目/附件及无关元数据保持。 |
| HIST-01：恢复旧版先保留当前版本，真实保存后报告成功 | [Build21 一次恢复保存实机证据](history-restore-save-gui-evidence.json)：历史 2→3、实际目录授权、完整 KeePass 比较及独立重存、XC 附件字节、冷启动历史 3 版本；[本轮历史互操作回归日志](evidence/history-delete-2026-10-31/history-interop-regression.log)包含 3 KDF × 2 cipher × 4 内部凭据模式，共 24 组合 × 恢复/反向恢复 = 48 快照的独立完整比较/重存/XC 附件检查。 | 恢复一次保存已有闭环证据。内部四凭据矩阵是兼容性测试，不表示产品提供 Key File/复合凭据 UI。本轮 typed 写路径及手动删除必须另验，不能仅复用 Build21 截图。 |
| HIST-02：XC 创建输入→Keelune 保存→XC 仍读历史/元数据 | [delete fixture 构造记录](evidence/history-delete-fixture-construction.json)与 [size fixture 构造记录](evidence/history-size-only-fixture-construction.json)：独立 KeePass PlainXml→XC 2.7.12 import 实际创建 KDBX 4.1；构造阶段对已存在字段值/保护位/附件字节核对，保存实际 XC 密文 hash 作为产品基线。 | 构造已经完成，**产品输出往返尚未通过**。XC 构造对保留字段、标准空字段/内存分配标志的调整单列，不宣称与原 seed 完整 Canonical 相同；产品输出必须对实际 XC 输入严格比较，不能扩大 normalizer 以吞掉差异。 |
| §5 手动删除所选历史版本 | [实现说明](manual-history-delete.md)、[定向 56 项](evidence/history-delete-2026-10-31/flutter-targeted.log)、[全 Flutter 525 项](evidence/history-delete-2026-10-31/flutter-full.log)、[analyze](evidence/history-delete-2026-10-31/flutter-analyze.log)、[Rust](evidence/history-delete-2026-10-31/rust-workspace.log)/[vendor](evidence/history-delete-2026-10-31/vendor.log)/[Native](evidence/history-delete-2026-10-31/native-harness.log)。GUI 已有[确认](evidence/history-delete-2026-10-31/delete-confirmation.png)、[取消 hash 不变](evidence/history-delete-2026-10-31/cancel-state.json)、[备份阻断](evidence/history-delete-2026-10-31/delete-backup-blocked.png)、[删除后 2 版本](evidence/history-delete-2026-10-31/delete-saved-two-versions.png)、[冷重开 2 版本](evidence/history-delete-2026-10-31/delete-cold-two-versions.png)。 | **🔴 未通过：独立完整比较失败。** [失败日志](evidence/history-delete-independent-attempt1.log)发现带 CustomIconUUID 的分组 Builtin IconID 从 XC 基线 0 变成 KeePass 默认 48，Custom UUID 相同仍不等于保真；[Build25 失败产物记录](evidence/history-delete-2026-10-31/failed-release25.json)确认未安装。截图与版本数只能证明 GUI 流程发生，不能证明“其它数据不变”。vendor 修复中。 |

## 本轮源码对验收合同的影响

- `history_dialog.dart` 为已选版本增加“删除此版本…”及明确永久删除确认；说明当前条目和其他历史不受影响。删除接受后冻结原始 index、分页、刷新、字段揭示及另一动作；保存失败只重试 save。关闭失败候选不报告已落盘。
- `main.dart` 恢复与删除共享一次 mutation→一次 typed save，绑定同一 host/session/epoch 和列表所见 revision，并记录已接受的动作/index/revision。已有 dirty 先处理；lock/切库/关闭清除字段 controller，拒绝迟到结果。备份失败区分“未删除/未恢复”和“已保留但未写入”，只展示稳定错误说明。
- `bridge/mutations.dart` 把 DeleteHistory 原始 index 映射到 typed content endpoint；不重新读取最新 revision 后套用旧 index。Rust 必须强制高风险快照并在同锁核对 expected revision，返回该笔修改的 expected+1。Flutter 不重建风险规则。
- Domain/Application/KDBX/vendor 的目标是只删指定历史，不追加当前版本、不裁剪无关历史、不改当前字段/时间/标签/附件。**这是待严格证明的合同，不是据源码已宣布的最终结果**；当前 IconID 红项说明独立完整比较不可省略。

## C-07 关闭前仅剩的有限证据

1. 修复并冻结 IconID/CustomIconUUID 双重保留，复跑针对性 vendor/KDBX 回归与独立完整比较；保留 Build25 失败记录，不用更新 normalizer 规避差异。
2. 用修复后的实际隔离 Release，重新完成 XC-created 历史单项删除：取消密文不变、强制备份失败不接受删除、成功后仅删指定原始版本、当前条目及其他版本/元数据/附件完全保留；独立 KeePass 重存再比较、XC 读取及附件字节、冷重开。记录产物身份与 hash。
3. 同一冻结候选执行已准备的 size-only GUI，数量保持 unlimited，仅容量触发；核对高风险快照为修改前完整库，实际保存后独立往返及冷重开。与已有限数量独立触发证据组合，不把“同时调低两个值”当作两项分别通过。
4. 最终复核 ENTRY 有限证据与当前 typed 读取/修改/保存链路，记录复用范围和本轮实际动作。四项都无红项后再由主 agent 更新 C-07 顶层状态；本文件不提前勾选、不变更固定分母。

这些剩余项不扩大为全局 G/VoiceOver 验收，也不代表完成 F2 全故障矩阵或批准真实用户库覆盖。所有记录仅用于合成数据库与合成凭据。
