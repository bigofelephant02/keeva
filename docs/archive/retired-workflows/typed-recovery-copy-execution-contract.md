# 恢复副本执行 typed 合同（A-05bb，产品验收待补）

> **历史记录。** 本文保留旧流程或旧版本的证据，不作为当前产品范围、开发任务或验收依据。现行范围见 [V1 规格](../../specification/Keelune_V1_SPEC.md#v1-明确不做)。

本切片接续A-05ba认证，迁移同一已确认Recovery/DetachedRecovery SaveAsPlan的目标执行、检查、完成和取消。Flutter只保留交互与不透明请求，Rust是状态源；Swift仅系统选址、目录授权、书签、隐藏展示及通用文件接纳。正式应用保持Release65，不自动覆盖。

## 生命周期与门禁

- 主ABI19新增request-bound输出能力注册，复用OutputScopePort1；以真实host/source/request绑定，source0仅表示原件缺失，不伪造活session。普通SessionCopy/ManualBackup与RecoveryCopy purpose明确隔离。
- 认证confirm先短锁核对精确pending request，释放锁后才进入Core确认；末端再核对active/pending。错误的另一个有效plan不能被意外授权。测试必须使用真实第二候选，随机无效handle不足以证明这一门禁。
- typed run复用唯一SaveAsDestination/create/reconcile事务，固定原revision、文件名和目录身份。检查确认缺失只返回ReadyToCreate，必须由用户再次明确重试，不能自动写入；目标已存在不覆盖。
- 完成复用既有finish/proof缓存与RecoveryMutationScope1。即便旧session消失也保留原source epoch/generation、认证并发和恢复退休门禁；重复完成只归档精确加密记录，不重写副本。
- lost ACK、回调次数/线程、外层租约失败与lock/shutdown结果遵守原事务合同；发布后无法确认必须保留不确定状态。scope/owner按精确request关闭，不能清理更新的另一次请求。

## 平台与交互

删除旧saveRecoveryCopy/checkRecoveryCopy/openSavedRecoveryCopy/cancelRecoveryCopy及completeRecoveryCopy业务流程。NativeSaveAsBinding的state/create/reconcile/finish和旧destination包装只存在内部harness，产品只持共享opaque owner和平台目录授权；转移后关闭旧scope不得撤销已接纳文件的授权。

新平台路由只准备输出/重新授权/完成私有目录scope、隐藏旧展示、打开副本和精确结束选择；不查询保存phase或执行业务事务。Flutter维持取消选址、检查结果、确认缺失后明确重试，以及已保存但未完成切换时明确打开的交互。检查授权回执丢失不能直接关闭整个请求，应保留可再次检查的操作。

## 验证边界

最终Foundation66（228.885s，local174/copy175/acceptance176）、严格Clippy、Flutter983/定向271/analyze及签名Release66构建通过；旧C兼容24配置完整独立比较通过，见evidence/typed-recovery-copy-execution-2026-11-01/。本轮实际Release/App Sandbox、关联及脱离原件的完整GUI和独立重开尚未验收，不能仅凭单元测试或删除Swift函数关闭整个迁移。A-05和其余V1顶层关卡保持开放；上一轮Release65的18项实机/4完整比较只证明认证切片，不能复用为本轮执行验收。

2026-11-01 Release67补充：关联原件恢复副本的单窗口创建、精确归档/切换及冷编辑已实机通过，并经4完整独立比较。修复共享completion返回错误DTO导致缺source/request；取消第二选址面板并自动恢复已有目录授权。脱离原件与目标失败完整矩阵尚缺，A-05bb保持未完成。见evidence/single-destination-2026-11-01/。

2026-11-01 B-06ay补充：首次create结果不明先借原request/scope自动核对一次，Created才继续完成，ReadyToCreate仍需明确重试；核对失败再要求必要的权限恢复。Rust支持成功回执丢失后的同目标完整重验，并拒绝处理foreign create/replace事务，见owned-copy-reconciliation.md及output-auto-reconciliation.md。
