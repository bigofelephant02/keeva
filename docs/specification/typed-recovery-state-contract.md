# 恢复状态读取的类型化边界

A-05au，依据 V1 规格 §3.4、§7、§13.4。打开原文件或锁定后，是否存在未保存修改、修改是否已经写入、原文件是否冲突，由 Rust 判断。Flutter 在开始任何普通解锁 KDF 之前完成这次检查；失败时保持锁定和输入，不把错误降级为“没有记录”。

## 实现及删除

主 C ABI16 新增 RecoveryReadScopePort1：注册绑定同一 HostRegistry Arc、source、source epoch、host generation 和固定源身份；回调只同步借用私有目录。登记有界、每 host 一份，替换/注销/锁定/换源/关闭撤销旧结果。保留精确 retain/release、同线程且恰一次 action、最后复核和 outer failure 合同。没有密码、字段或记录明文跨接口。

FRB query_recovery_state 返回精确 host/source/sourceEpoch/registration 与 None / Unsaved / AlreadySaved / Conflict。Core 的 with_source_snapshot 只在短锁内捕获有界密文 provider，锁外借 immutable bytes，动作前后检查 source epoch/generation/read pending；不持 Core 生命周期锁进行读取或哈希。Rust Storage 读取加密记录并计算 disposition；本查询不恢复事务、不归档记录、不写原密码库。格式损坏、权限失败等保持稳定错误。

Swift 只刷新已选原文件、定位私有目录、注册/借用/关闭能力；删除旧 lockedRecovery 业务通道与 openLocation 中的恢复检查和 recovery UInt32 投影。旧 inspectRecovery/savedRecoveryObservation/NativeRecoveryObservation 及相应重载不再在生产 LocalWriteBinding 中定义。历史 C ABI 合同仍由内部 legacy_saved_recovery_cleanup harness 验证，不进入 Runner；它不是真实产品回退。

Flutter 在原文件解锁前读取 typed 状态，取消/迟到/错回执都关闭精确 registration。初始平台异常及非 Map 响应也转固定错误，不能泄露底层路径或绕过界面错误处理。私有目录不可用的既有只读降级仍先刷新原文件，刷新失败不能用旧缓存解锁；只有明确的无私有能力结果才沿平台提示进入只读路径。detached recovery=4 仍走既有独立流程，本项没有冒称该流程及放弃票据/恢复列表/副本均已迁移。

## 验证

- Native local-product141 项串行、5组新增真实富内容 fixture 测试、Application local-write115、strict workspace/all-targets/all-features Clippy 通过。Core immutable borrow 测试与实际 KDF/lock 竞争证明没有持 Core 锁执行回调，晚结果被拒。
- 最终 Foundation66 阶段通过；Swift6/warnings-as-errors 新 provider 覆盖 owned 回调、借用 FD 生命周期、四种加密源登记、替换与精确关闭。SaveAs 历史 harness 另外 typecheck 通过。首轮格式检查失败、迁出旧 helper 后遗失幂等行为及 restore harness 漏引用均已修复；不把这些失败轮记为通过。
- 最终 Flutter887 全量/analyze 通过；含17项 scope/回执/损坏传输测试和 UI 检查失败阻止 KDF、保留密码输入的回归。真实只读降级没有单独 GUI 矩阵，不扩大声明。
- Release61 构建、最低 macOS 部署与严格签名通过。隔离版主 Mach-O __text 与正式候选相等，App.framework 完整 hash 相等，隔离包只更换 bundle ID/签名。仅固定合成丰富库与既有 fixture 凭据。

真实流程：无记录普通解锁；名称修改接受后注入备份路径失败，原 cipher 不变；恢复目录并锁定，出现未保存恢复选择；将另一份已独立验证的有效合成 cipher 原地替换，出现原文件改变/只提供另存等选择，取消；恢复原 cipher，破坏合成私有记录一字节，保持锁定并显示检查失败；恢复记录 exact bytes，再恢复草稿、保存；再次锁定/普通解锁自动清理 AlreadySaved，活动记录消失且退休归档 exact bytes 相同；正常退出冷开确认名称与 cipher 稳定。

全部临时故障已恢复。独立 KeePass 完整 Canonical / 重存和 KeePassXC 附件/全部历史/参数比较共2产物通过，normalizer未改，原始对照未修改；C#比较器仅增加固定61验收目录白名单，原54保留。GUI不能直接证明 KDF 调用计数或竞争矩阵，这些由相应自动化证据覆盖。截图只含恢复提示或锁定页，未记录 Inspector 内容。

证据位于 evidence/typed-recovery-read-2026-11-01/。helper 正常退出、注销、移废纸篓，容器和合成库保留；正式安装另记。固定30/37完成、7项未完成；父A-05及完整视觉/VoiceOver/P0/安全/性能/发布关卡仍开放。
