# 手动备份的类型化执行与检查

> **历史记录。** 本文保留旧流程或旧版本的证据，不作为当前产品范围、开发任务或验收依据。现行范围见 [V1 规格](../../specification/Keelune_V1_SPEC.md#v1-明确不做)。

A-05av，依据 V1 规格 §6.2、§7、§13.4。手动备份只能来自同一所见版本的 Clean 会话，保存到用户选择的新文件；不关闭原会话、不归档恢复记录、不修改原文件，也不参加自动轮换。

## 责任边界

Rust 复用既有 SaveAsPlan 的 ManualBackup purpose、SaveAsDestination 和原 create-only 事务，没有另一套备份状态机。prepare_manual_backup 冻结会话/epoch/revision/目标身份；confirm_manual_backup 精确转移未确认请求的归属；run_manual_backup 显式 create 或 reconcile；cancel_manual_backup 幂等释放候选。主ABI16与OutputScopePort1均不变，header补齐未确认请求生命周期说明。

未确认候选由输出 registration 持有；丢失 prepare DTO、外层失败、注销、替换和 drop 都精确取消。观察者接纳之后才 confirm；确认 ACK 丢失时 Flutter 用已知 request 取消。确认后，旧 scope 注销不再错误取消保留的候选。新 scope 只可排他绑定同一 request；Rust 重查相同目录 identity、basename、所见版本与 Clean 状态，不能选新目标后偷偷重新编码。

执行始终复用同一份密文。Namespace action 已尝试发布后，内层、外层或尾部锁定/状态读取失败不能被转换成普通失败；结果保留 CommitUncertain，等待用户明确检查同一位置。查询发现目标不存在时返回 ReadyToCreate，绝不当作保存成功。Flutter 显示“尚未生成备份”并等待单独点击“重试保存”，不会自动 create。取消/结束仅释放候选和能力，不删除已写文件。

Swift 删除旧 manualBackup 业务路由、savingAsIsBackup、completeSaveAs 中的备份状态判断、manual C prepare 分支。新增部分只有系统目标/目录面板、owned 输出能力、接纳不透明 context 和撤权观察者；更换 grant 共享 owner，先安装新观察者/移除旧观察者，再关旧 scope。Native owner 的 C close 只是资源生命周期兜底；create/reconcile/finish 判断不再在 Swift 执行。普通另存/恢复副本仍有旧编排，不据此宣称整个 SaveAsBinding 已迁移。

Flutter 删除 runSaveAs 的备份分支，手动备份界面只保最小 request/revision 回执与用户交互：检查、取消检查、明确重试、结束。错误使用固定产品文案，不显示内部路径或工程信息。原会话与选择保持，成功显示“备份已保存，当前密码库保持打开”。

## 验证

- Native local-product148 串行、7项新真实合成库测试、最终 strict workspace/all-targets/all-features Clippy、Foundation66通过。新增 Swift6 四凭据 opaque owner 测试证明旧 wrapper 释放与旧 grant 撤销不损害新 owner，最终 owner 释放关闭候选且原会话保持打开。Clippy首次仅因helper放在test module之后失败，移动后通过。
- Flutter905项全量通过；最后去除恒假 null 判断并补空selection前置拒绝后，19项桥接/UI专项及 analyze、最终62构建通过。首次两个UI测试的异步回调断言误用expect，改expectSync后通过；旧invalid回执场景现在按明确结果检查/结束验证，不冒称成功。
- 19项专项覆盖 lost prepare/adopt/confirm/run/check-scope ACK、精确取消、锁定迟到、错回执、检查取消及 ReadyToCreate 后不自动写。真实 Core/Storage provider 的 wrong-thread/zero/duplicate、同目标重授权、已有目标拒覆、旧版本/错owner与发布后不确定由 Rust 7项覆盖，不把 widget 测试当真实文件证据。
- Release62 最低 macOS 部署和严格签名通过；隔离包的 Mach-O __text 与候选相等，App.framework 全文 hash 相等，仅 bundle ID/签名不同。

实机仅固定富内容合成库：普通解锁而不授权原库 writer；取消备份面板不生成目标；选择独立输出目录创建 backup-success.kdbx；另一份目标在目录授权前临时 chmod0500，Rust 准备候选后写失败，原库仍打开；立即恢复0700并明确检查同一目录，出现“尚未生成备份”，此时目标仍不存在；单独点击重试才生成 backup-retry.kdbx，并观察成功提示。原库 cipher 与固定 input 完全一致，自动备份存储/索引未变，两个实际目标为0600。锁定、正常退出、冷开原库成功。

独立 KeePass 对两份备份及各自独立重存共4产物完整 Canonical、KeePassXC 当前附件/全部历史/元数据及cipher/compression/KDF参数比较通过；normalizer未改。初次 CUA 键盘输入曾附加到默认文件名，产物原样另存为内部证据后重新用AX setValue核对准确目标；文件面板期间遇空闲锁定则取消并重新解锁，未改安全设置，不将中断操作当成功。

全部临时故障已恢复；helper正常退出、注销、移废纸篓，合成库和数据容器保留。证据见evidence/typed-manual-backup-2026-11-01/，正式安装另记。固定30/37完成、7项未完成；普通另存/创建/私有恢复副本/放弃票据与列表/附件导入等A-05剩余，以及完整视觉/VoiceOver/P0/安全/性能/发布仍开放。

2026-11-01 B-06ay补充：首次create结果不明先借原request/scope自动核对一次，Created才继续完成，ReadyToCreate仍需明确重试；核对失败再要求必要的权限恢复。Rust支持成功回执丢失后的同目标完整重验，并拒绝处理foreign create/replace事务，见owned-copy-reconciliation.md及output-auto-reconciliation.md。
