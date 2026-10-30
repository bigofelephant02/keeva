# Typed metadata GUI 保存与独立重开

Release 24 在隔离应用中打开合成库，通过当前库设置仅将库名改为 `Synthetic Typed Metadata`，一次确认保存。GUI 操作及冷启动重开由主 agent 验收，合成凭据未改变；原生窗口标题同步为权威库名。操作时间、冷启动结果和产物哈希见 [receipt](evidence/typed-mutations-metadata-state.json)。

独立 KeePassLib 2.61.1 成功载入 GUI 产物，完整 Canonical 比较通过，再独立重存并重新比较通过。KeePassXC 分别重开两份产物，核对历史版本数量保留（包含三版本历史），每份当前附件实际导出三次，与原始合成库独立导出的对应字节逐字节一致。历史附件字节、字段、保护属性、自定义头、墓碑和其它元数据由完整 KeePass Canonical 比较覆盖。输入库 SHA256 不变。

## 首次失败及明确期望修正

首次比较只允许 Name/NameChanged，实际在 `Meta/SettingsChanged` 失败；[原始失败日志](evidence/typed-mutations-metadata-independent-attempt1.log) 保留。查验官方 KeePass `KeePass/Forms/DatabaseSettingsForm.cs` 第 289、294 行：OnBtnOK 先更新 SettingsChanged，再更新名称及 NameChanged。源码 SHA256 为 `ea38ea9c9cb0612a86f59f0c4d71d4c63c95b4b9ee9c546e60e2b09f54a5877e`，与现有 Rust metadata 修改合同一致。

因此独立 expected 显式设置这三个元数据值：固定新名，NameChanged 与 SettingsChanged 相等，均不得早于各自 baseline 或晚于验证时 UTC+1分钟；KeePassXC 另核对其落在记录的 GUI 操作窗口内（KDBX 秒精度允许边缘一秒）。Canonical 本身没有修改，也没有泛化忽略任何 XML 节点。独立引擎自检及既有九项负例通过。[最终比较日志](evidence/typed-mutations-metadata-independent.log) 保留。

XC 验证只在内存解析 XML；KDBX4 时间按 base64 秒数解码。原始合成库的当前附件实际有三个，因此验证使用该库独立导出的名称/字节和实际数量，不沿用其它 rich fixture 的两附件默认值。临时明文附件在比较后删除，不记录 XML、凭据、字段投影或附件字节。

本证据仅覆盖一个 AES/AES、密码凭据合成库的真实 typed metadata 修改、保存、标题刷新、冷启动和独立客户端重开/重存；不代表全部 typed 操作、算法/凭据矩阵或完整 V1 验收。
