# 自动接续已提交保存：用户任务合同

现行开发规则见 [Trellis 会话生命周期](../../.trellis/spec/vault_application/backend/session-lifecycle.md)。下文保留当时的实现与验收记录。

用户只需编辑后保存一次。普通启动不再要求选择如何处理内部恢复记录；正常成功直接结束，真实失败保留内容并说明原因。此规则是全产品原则，详见[交互简化](interaction-simplification.md)。参考[1Password for Mac](https://support.1password.com/getting-started-mac/)的编辑→Save/⌘S任务流程；不是声称复制其内部存储方案。

## 业务边界

恢复提示1仅是缓存原件hash与合法恢复信封相匹配的提示，并非覆盖许可。记录表示用户已提交并持久保留的保存意图，不包含未点击保存的表单；其持久化可能先于Core revision正式接纳。typed restore再次校验实际原件、候选及凭据；safeSave使用恢复后的精确revision与原有备份/文件/撤销规则，只执行一次。原始高风险提交已要求的快照保留；恢复safe save按现有自动备份配置，不声称重新强制HighRisk。

恢复成功后保存失败保留唯一会话和可见内容，不自动重交表单。成功后投影读取失败不再保存一次；未提交设置/工作区草稿仍只回到编辑而不apply。真实冲突才解释可能内容损失与另存/重新载入/取消；重新载入明确确认。原件丢失的保留内容仅在用户主动选取后认证、选新位置，不再四选。

## 生命周期

Rust restore scope拥有返回前的exact token/writer/authority，Native provisional观察器精确claim才接管。scope结束回收未知回执，取消不等待KDF；已claim但迟到/平台publish失败由RAII exacttoken清理。关闭旧scope不关后来或已转交会话。ABI26，FRB2/schema不变。

## 实际验证

## 2026-11-01：按用户纠正删除普通解锁恢复四选一，自动接续已提交保存

- 用户明确要求全产品简洁有效、流程参考1Password；应用自动处理可安全判断的校验/保存/结果核对/接续/收尾，不让用户管理内部恢复记录。已更新Keelune_V1_SPEC §7.1a和interaction-simplification.md，停止旧77四选一流程验收；不为保留旧设计继续扩展正常另存恢复入口。
- 原件未变的提示触发typed restore，仍核fresh原件/凭据/候选；发布唯一恢复会话后按exact revision自动安全保存一次，无恢复/放弃/另存弹窗，无discard票据。失败保留会话及可见内容，不因IO/投影失败销毁唯一模型。未点击保存表单不自动提交，已提交设置不重复开表单。fresh变为AlreadySaved自动清理继续；真正外改才必要冲突选择，脱离来源由用户主动选取后认证/一次新位置。
- 恢复scope在返回前拥有精确token/writer receipt，新增ABI26窄claim；取消/回执丢失/平台接纳失败精确回收，scope关闭不阻塞KDF，不伤后来会话。Swift只管理opaque能力及发布资源。FRB协议/DTO不变，无无谓codegen。
- 保留同request恢复副本finish一次幂等自动重试，持续失败才必要补救。全量Flutter1213、目标292+末4边界/analyze、Native typed_recovery13、严格Clippy、Foundation66/254.884s、Swift隔离和签名78通过。首轮新增Rust测试误对未锁定Dirty模型刷新source、Clippy风格、Flutterreload误拒新selection均已修正并保留首轮日志，未放松门禁。
- 未注入故障的隔离78，两个原件都在真实备份失败时自动找回内容、无恢复modal；明确选中的原件磁文未变。修复备份位置后再次解锁直接自动保存；最终冷开正常。两份输出/独立重存件共4完整Canonical比较，XC历史/附件bytes/参数保持。原先首个验证脚本取错未选源及header字典索引已修，最终按明确文件分别验证，不拿失败oracle作绿证据。
- 两个78应用包签名/主text/Flutter等价及内部probe marker排除通过，正常退出注销移Trash；旧77三应用也已清。合成库/容器保留，正式65未变。运行后仍保留1份加密记录，不声称全部立即清空；已保存记录自动处理有定向回归，未为截图手工删除数据。见automatic-save-resumption.md及evidence/automatic-save-resumption-2026-11-01/。
- 全产品简化只完成当前保存/启动接续，普通另存finish、结果检查重复选目录、常驻授权按钮、备份前自行处理dirty仍待既有A-05/B-06/F/G任务收敛。固定V1 **30/37完成、7未完成**，A-05/B-06未关闭。

## 全产品后续复核（现有任务范围；实现与适用验证状态）

- [x] 普通另存完成阶段复用同请求一次幂等自动重试，撤销不重试。
- [x] 普通另存/手动备份核对先使用仍有效的原授权，仅真实失效才重新选目录。
- [x] 删除常驻“允许编辑/重新授权”，由实际任务按需获得系统能力，保留真实只读原因。
- [x] 创建备份前对已提交可安全保存的exact revision自动完成保存；未提交表单不自动apply，真冲突/失败才中断。

上述是既有A-05/B-06/F/G的交互审计结果，不增加37项分母。当前新建/条目/附件/历史/回收站/设置的正常提交已有接续保存；完整全产品体验和真实辅助功能仍未验收。

2026-11-01候选79补充：上述4个实现点已完成，Flutter1222/Foundation66/实际备份自动保存及普通另存/冷开、6独立完整比较通过。目录失效/丢ACK的完整桌面故障矩阵仍未通过，不将实现勾选冒充完整产品验收。见../archive/retired-workflows/product-operation-simplification.md。
