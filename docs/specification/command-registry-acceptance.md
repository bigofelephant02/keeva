# B-07 命令与状态统一验收（2026-10-31）

会话引用、操作代次、窗口导航与完整条目草稿由窗口独立Riverpod provider管理；草稿提交和已接受修改的固定N重试由application协调。历史切片见TASKS B-07a–r。本次收口此前明确的两项剩余范围，不以文件行数作为完成标准。

ActionRegistry提供typed handled/completed/cancelled/disabled/failed结果，void处理只报告handled；固定错误枚举不携带异常/参数/字段值。捕获窗口上下文，失效后不发布错误；availability与sink抛错封闭处理。授权取消与已展示错误区别处理。

菜单、右键、紧凑菜单和Toolbar采用同一Registry可用性；原生菜单/Toolbar使用精确18键、会话与选择绑定的UI快照，缺失/畸形/失效清空。Native不决定Rust业务资格；无token但正在解锁时只保留锁定撤销，防止在途解锁不能取消。系统锁定仍直接撤销会话。设置展示与命令分开避免循环，两项备份资格独立传递。

验证：最终Flutter748项全部通过、analyze干净；Swift6 warnings-as-errors纯UI schema harness通过，菜单编译及Release38构建/签名/沙箱检查通过。Native archive与已验证36相同，本次不声称重跑Rust87项。第一次全量暴露在途锁定回归，修复后通过；真实首候选发现Clean保存错误点亮，新增红测后限定非工作区dirty，最终重建并实机确认。日志保留失败与最终结果，不以重跑掩盖。

最终38实机：只打开既有合成库，Clean原生保存禁用；新建工作区原生保存可用、新建禁用，取消空草稿无写入；独立设置打开/关闭、窄窗CmdF焦点和CmdL撤销通过。先前38候选额外验证菜单/Toolbar侧栏、空标题保存校验、设置前台保存禁用与关闭保留草稿、安全输入CmdL、窄窗详情返回搜索及帮助。先后两候选仅Clean保存资格不同，身份分别冻结，不混淆二者。最终源文件hash匹配，合成密文SHA不变，隔离应用正常退出。

证据：evidence/command-availability-2026-10-31/、evidence/native-command-projection-2026-10-31/。不声称完整视觉、VoiceOver/原生Tab链、F2/P0、安全审计、公证或V1发布通过；A-05尚余类型化业务合同亦不因B-07关闭而消失。固定总数37，当前29完成、8未完成。
