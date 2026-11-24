# 类型化备份浏览与所见恢复合同

> **历史记录。** 本文保留旧流程或旧版本的证据，不作为当前产品范围、开发任务或验收依据。现行范围见 [V1 规格](../../specification/Keelune_V1_SPEC.md#v1-明确不做)。

2026-11-01，A-05am。main ABI13；local ABI1、原save scope ABI2不变，新增独立BackupReadScopePort ABI1。

## 本次删除与精确边界

删除CoreBridge.backupListJSON、backupVerifyJSON、backupVaultID、BackupFailure及backupList/backupVerify产品路由；Flutter删除旧JSON列表/校验解码和尺寸helper。备份命名空间、列表、认证、文件身份和恢复资格归Rust；Flutter负责分页、密码/确认/错误交互。Swift新reader provider仅持平台所选目录代次，注册时提供Native来源身份，目录在同步callback栈中借用，不保存FD/模型。恢复改走已校验票据C入口，不接收任意name/vaultID；旧Swift restoreBackup仅内部兼容harness仍用，产品不再调用。

恢复仍使用薄C传输及Native重开/书签更新，尚未全部迁为FRB会话命令；打开/解锁/创建、草稿与文件切换等其余编排继续归A-05，不能称六组全部清空。单纯新增平台scope不等于新增Swift业务。

## 权威与撤销

- 注册精确host/source及可选session，Rust原子捕获source epoch/generation；锁定选中来源允许独立浏览，无writer/原文件覆盖权限要求。无选库为空列表。None-session票据在解锁后失效，必须重建并重验。新注册、锁定/关闭/销毁、source替换撤销旧工作；全局注册有界。
- 平台provider固定所选目录generation，切目录、重选同点/default均废旧代次；活动lease阻切换，失败持久化不撤销原选择。代次失配在打开目录前拒绝，外部授权失效不回退默认目录；Rust另绑定dev/inode。
- 每页10项，按时间/sequence最新优先。只读bind不initialize、不写index或轮换。Rust加载有界index及本页密文，顺序hash每份最多32MiB；条目票据只保留文件名/hash/大小，列表刷新撤旧票据、后页index变化拒混页。
- verify只接受所列entry token，重核SHA及平台/Core生命周期；凭据立即Zeroizing，使用同Host unlock预算的瞬时校验，不创建第二Host/会话，不返回字段/密码。只返回库名/条目数与verified token。错密码不被平台coordinator误判为目录离线。
- 恢复冻结确认前所见revision，三scope内以已验证ticket解析namespace/name/预期hash。实际读取的同份cipher先核hash再认证/恢复；同revision的非Clean、外部修改与旧授权均拒。安全快照和RestoreTicket事务合同复用，原文件publication后晚撤销仍CommitUncertain，不能报未写入。恢复成功需重新解锁；书签重开失败仍明确可能已替换。

## 验证与局限

Rust新增9项实际fixture测试：锁定只读、同名替换、page0撤票据、分页index改变、provider零/重复/outer失败、目录inode变化、精确host/session/source/注册替换、在途lock/shutdown与release重入、所见revision/SHA恢复及publication后撤销。首次fixture目录非0700被生产检查正确拒绝，补测试私有权限；不降低生产校验。严格Clippy首次新增参数超限，归并RestoreBackupSelection后通过；恢复认证改复用同Host瞬时预算。Foundation完整68阶段通过，含新provider严格Swift6编译与代次harness。

Flutter全量775通过，最后列表视觉清理23项/analyze通过；首轮lazy列表测试未滚到未构建控件、旧单位文案变化已修复。分页在途拒重复、失败保留前页可重试，跨scope畸形投影拒绝、锁定/迟到验证撤销、确认取消/恢复冲突与不确定结果有覆盖。

隔离Release44真实公开标题编辑保存→每日备份→typed列表/旧主密码校验→verified票据恢复通过。恢复密文与所选备份逐字节相同，恢复前高风险快照与已编辑密文相同，独立KeePassXC重开；原不可变fixture不变。恢复后锁定浏览两份及锁定校验通过，锁定时仅说明解锁后重验，不暴露可直接恢复按钮。正常退出进程消失。44截图发现毫秒/长自动名杂乱，最终45只改日期到分钟/类型/大小呈现；最终45冷启动锁定列表截图确认日期到分钟/类型/大小、无长自动名，Rust归档hash与44实测完全相同，正常退出进程消失。45冷态CUA AX未取得Flutter内容节点，改用实际截图核验，不能算VoiceOver通过；最终45已按b3cca72源码hash匹配后覆盖正式应用，安装记录见current-application-installation.json；44被45取代未单独交付。GUI使用合成库，无真实库/凭据访问。完整逐屏视觉、VoiceOver、全部GUI失败矩阵和V1发布不据此放行。

固定顶层30/37完成、7未完成。证据见evidence/typed-backup-browser-2026-11-01/。

## 2026-11-01：B-06aw备份主密码原生输入补漏

辅助功能复核发现旧校验表单仅TextField(obscureText:true)，未复用项目既有NSSecureTextField；固定引擎的普通editable代理不能作为受保护输入。现使用protectedTextField及明确“该备份的主密码”label，保autofocus/Return/取消/锁定撤销，返回立即清controller，不再保留第二套输入实现。其余obscure控件已核对使用同一适配器。3项mac专项/全量778/analyze通过，Rust与Swift源码/归档均未变化，不重复无关Foundation68。

隔离46实际AX为命名安全文本栏，输入既有合成密码后仅记录“AX不含明文”布尔，Return得到2条目校验摘要，输入退出原生树；取消返回列表不显示校验结果，输入时CmdL关闭prompt、只留主解锁安全框。空表单截图确认视觉，原cipher不变、正常退出。没有读取真实库/凭据，未录入新凭据。完整普通字段Native AX命名/显隐态、生成器返回焦点及真实VoiceOver仍待验，不能用此修复关掉B-06。
