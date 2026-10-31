# A-04 写入兼容与故障恢复验收

2026-10-31。本关按V1规格§7.1–7.3、§15 FILE-01与跨客户端保真要求核对。结论：受支持本地KDBX4.1路径的A-04有限关卡通过；V1整体发布不通过。未增加用户数据库写入口，也没有扩大支持格式、文件系统或凭据产品范围。

| 要求 | 实际证据 | 范围 |
| --- | --- | --- |
| KDBX4.1读改写与独立客户端 | A-03矩阵；本次保存preservation-summary.json，24组profile/credentials，KeePass完整语义/历史字节、独立重存及XC当前附件核对 | 历史Core/正式目录适配器结果与Native资格组合；不冒称24组均在Sandbox中 |
| 未知结构不丢失 | unknown-refusal-summary.json保留17类拒写、原源不变；当前write_safety未知结构与session_codec只读测试各1项通过 | 17类是共享Core准入探针，不声称当前Native ABI10逐项直接实测；未识别结构安全拒绝，非任意扩展可写 |
| Native正式资格/权限/撤销 | current-local-qualification.log，ABI10四凭据磁盘恢复保存、只读拒绝、权限撤销重授、退役/旧记录拒绝、编码取消及开发符号排除 | 当前local-product特性归档；不等于已安装copy-product归档或真实Sandbox |
| 真实Sandbox保存中断 | matrix-password/combo/keyfile-only/empty-combo.json，共32例；24本轮新增，旧8例独立重新重开/哈希核对 | 每模式8同步检查点，控制器核PID/完整argv后SIGKILL；非物理掉电；开发AES KDF，不扩成算法×GUI笛卡尔积 |
| 发布前/后字节及恢复 | stages0–4原cipher不变，冷认证恢复后保存；5–7认证已发布值、退役记录且cipher不再改写；全部XC重开 | actual run/stage/mode/source hash绑定，正常退出不能冒充中断 |
| 卷满 | sandbox-enospc-evidence.json：实际填充ENOSPC，Native RecoveryRequired且原库/dirty保留，释放空间后重试与XC附件核对 | 区分填充errno28与Native稳定错误；不冒称捕获保存syscall errno |
| 外部覆盖 | 本轮native-conflict-current.log：Native拒绝保存且外写字节保留；结构逆向independent-state.json补共享typed路径 | 不合并或静默覆盖，不以结果文件缺失假装通过 |
| 备份失败/离线 | typed-safe-save-gui-evidence.json与backup-location/gui-functional-state.json：实际失败保留原cipher、仅重试保存、精确保护点及离线不默认回退 | 后续备份策略由这些证据补足，不能只引用旧事务stage |
| 产品冷启动/恢复 | recent-bookmark-renewal、prepublish-recovery-gui、saved-recovery-gui三个证据：书签更新、取消/错密码不损原库、明确恢复/保存、发布后清理不重写、再冷启动无重复提示 | V1主密码产品的两类等价状态；不要求内部四凭据全部GUI重复 |

机器证据位于evidence/sandbox-stage-credentials-2026-10-31/，evidence/sandbox-stage-credentials-2026-10-31/A04-gate-manifest.json分别冻结stage-probe与local-only归档及本轮源码、归档、既有GUI证据hash。原始丰富报告仅提取不含字段内容的状态摘要；不把字段或解密模型写入新文档。两项当前Rust测试都实际运行1项；首次只读筛选未启feature而0项的日志保留但不计通过。5项收集器回归通过。

源码差分审查：对照原八阶段提交eaac167后事务commit/recover和codec/session/preflight/write_safety关键语义未变；fd_directory新增备份操作、后续备份策略及图标/结构保真分别由新的备份/结构/历史证据补足。当前产品kl_local_source_unlock固定EditableKdbxCodec：认证解析后write_safety评估结构/重复键/引用，任何附加restriction在设置session key之前被拒；formal bind再检查supports_recovery_save，输出编码后再次解析复验。typed查询不授予写资格。没有发现旁路。

F2在本关指这一有限的独立客户端互操作与故障恢复组合，不新增全部算法×凭据×阶段×GUI要求。V1产品仅主密码；内部兼容四模式属于额外验证广度，不新增产品入口。保持旧单次报告的历史限制，本表通过后续证据补齐，不篡改旧receipt。

仍未通过：A-05完整Rust类型化接口；B-06视觉/真实VoiceOver与完整物理键盘焦点；F-03设置完整验收、F-04b快速解锁；G-01全部P0、G-02安全/性能及G-03正式签名公证发布。SIGKILL是掉电模拟，不声称物理掉电或任意云盘文件系统支持。当前固定30/37完成、7项未完成。
