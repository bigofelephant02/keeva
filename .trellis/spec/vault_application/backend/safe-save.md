# 普通安全保存：Flutter → typed FRB → Rust

## 已迁移的产品流程

Flutter的7处普通保存（条目工作区、手动保存、分组、回收、当前库设置、主密码重设、历史恢复）统一使用safeSaveVault。强类型request绑定host/writer/session/epoch/registration；policy只含自动备份开关和1..100份数；返回epoch/revision/saved_revision/phase及稳定BridgeSaveError，不传路径、FD、密码或完整模型。

Swift的产品`case "save"`、SavedPayload和每日保存编排已删除，没有异常回退。Swift只提供saveScopeIdentity及refreshSavedLocation：前者借当前精确授权，后者严格核对已保存版本后更新原子替换后的书签/最近位置。书签失败不能把已提交保存说成失败。内部C ABI和Swift租约验证适配仍用于既有F2 harness，不是第二条产品保存业务路径。

## Rust事务与撤销

scope port ABI2仅接受mask3（vault/recovery）或7（另含backup），版本1拒绝；关闭每日备份不获取备份目录。Rust取时间与既有sourceID命名空间，在原始base检查后先ensure旧密文保护点，再调用同一save_scoped恢复候选/票据/原子提交路径。备份失败不进入原库保存；外部修改不覆盖。Core publication witness在namespace syscall前校验live token/sourceepoch/authority/revision，不持Core锁做KDF、整库读取或平台scope获取。

保存绑定捕获revision；save_prepare_recovery_revision在同一Core锁中核对并进入Encoding，拒绝备份后插入的新候选，保留其Dirty和恢复数据。成功/提交不确定后外层失败、重复action或撤销仍是CommitUncertain；Dart在FRB与可选书签刷新后均核窗口代次，不发布迟到结果。

### 自动备份位置的发布与借用

Rust 使用同一个持久化入口确认备份目录引用。选目录与打开目录由平台执行。只有实际可用的目录能够提交，Rust 持锁核对持久化后的确切引用。

macOS 在打开目录选择器前通过 `kl_backup_selection_reserve_change` 向 Rust 领取备份位置切换票据。macOS 与 Windows 共用先核对不确定提交、再签发票据的 Rust 入口。有活动租约或另一个切换时，Rust 拒绝领取。系统选择器关闭时，取消或失效的界面可撤销原票据。Rust 只允许仍有效的票据进入 `kl_backup_selection_finish_change`，依次调用准备选中目录和持久化引用的原生能力，确认保存后才发布新代次。Swift 用平台锁保护本地书签与新代次的交接。目录借用及空闲探测按 Rust 代次登记，释放时传回系统观察到的可用性。所有调用返回后才销毁 C ABI 状态。 首次迁移或后续切换的提交结果不确定时，Rust 暂停目录借用和更改。读回权威引用并完成平台接管后，Rust 发布新代次并重新探测可用性。

设置窗口通过 `kl_backup_settings_begin` 将窗口和操作身份绑定到上述票据。只有同一身份和票据成功完成持久化，Rust 才记录回执；进行中的操作不受竞争预约失败影响。回执只能随对应的已提交代次读出，关闭窗口会撤销该窗口的回执和提交资格。Swift 传递系统面板结果、书签能力与对应位置的显示信息。

## 相关合同

- [备份目录租约与共享事务](backup-transaction.md)
- [历史验证与复现入口](../../../../docs/specification/typed-safe-save-contract.md)
