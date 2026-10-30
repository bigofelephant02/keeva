# 类型化修改与 Rust 高风险保护

Flutter 将组织、标签、回收、库元数据、历史恢复及独立附件移除请求转换为五个类型化 FRB 入口：mutate_entries、mutate_group、mutate_metadata、mutate_entry_content、empty_recycle_bin。不把通用 JSON 修改命令发给 Swift。完整条目创建/编辑、附件文件导入、主密码重设及另存/恢复仍有旧能力路径，不据此宣称全部迁移。

请求绑定原有精确 host/writer/session/epoch/registration，携带 expected_revision。元数据、历史和附件保留用户所见投影的 revision；原先不带版本的结构操作提交前读取同会话版本。Rust 校验字段组合、条数、重复 ID 和资源边界，并在进入 Encoding 的同一 Core 锁内核对版本。候选加密恢复记录先持久化，再接受修改。

永久删除、清空回收站、至少两项批量中的移入回收站，以及指定历史保留限额，均由 Rust 强制获取备份 scope，先保护原密文；自动每日备份关闭也不能跳过。保护点失败不得接受修改。高风险操作要求当前 Clean 且 revision 等于 saved_revision，避免把已有未保存候选当成受保护的磁盘版本。普通修改仅借 vault/recovery scope。

接受成功时，在释放 Prepared 到 Dirty 的同一把锁内返回本次 SaveStatus，严格为 expected_revision+1。测试平台在 action 返回后插入第二次真实持久候选，验证回包仍属于第一次，不能重新读取最新状态冒领第二次结果。lock/shutdown、能力撤销和平台提交不确定继续服从现有生命周期合同。

Flutter 的批量、移动和独立附件添加/移除确认后直接调用安全保存；失败保留已接受候选，重试只保存，不复制第二次、不再打开文件选择器。附件导入仍通过系统文件能力。此前已有 Dirty 时先要求处理，防止附带保存其他修改。Swift 删除产品 mutate 分支和 NativeMutationRisk；内部 C ABI 仅保留兼容验证。保存后标题从 Rust 读取权威名称，并核对 Clean/精确 revision/会话；可选书签失败不阻止标题更新。

当前源码验证：Application107、Native52共159项测试，两种特性配置的严格 Clippy，以及真实 Swift 四种合成凭据磁盘保存/恢复 harness 通过。FRB 绑定实际重新生成。Flutter全511项及完整analyze通过（首轮7个旧手动保存/错误文案断言失败后按新合同修正，日志保留）。Release24真实Sandbox一次改库名保存与冷重开已执行；独立完整内容/重存及附件验证另见evidence/typed-mutations-metadata-state.json；本文件不能代表完整 F2、视觉或发布放行。

已知边界：safe_save 目前捕获启动时的候选版本，尚不接收 Flutter 的预期候选版本；其内部备份到 Encoding 的版本竞争已防护。本次修改回包不混入后续操作，但没有证明跨两个独立并发产品修改的“只保存本次候选”更强合同。完整入口迁移和此合同仍需后续收敛。固定顶层26/37完成、11/37未完成。

Release24实机与独立比较细节见[限定互操作记录](typed-mutations-metadata-interop.md)。首次设置时间预期遗漏失败已保留，依据官方KeePass设置表单明确Name/NameChanged/SettingsChanged更改，完整Canonical不放宽；XC基于原input逐字节核对3份当前附件，3版历史保持。高风险故障GUI和其它修改实机仍开放。
