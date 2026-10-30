# 单历史删除与历史容量独立生效：Release26 验证

本轮仅使用 KeePassXC 2.7.12 实际导入创建的两份合成 KDBX 4.1；凭据未改变。完整来源、构造时的 XC 差异和哈希链已记录，不能将合成构造的部分比较冒称原 seed 全元数据无损。产品写入始终对**实际 XC input**执行完整、不放宽的 Canonical 比较。

- **删除单历史**：先注入备份目录 blocker，操作失败、历史仍为3版且密文不变；恢复目录后只删除领域 index0（界面最旧一行），一次确认安全保存为2版。新高风险点与操作前密文精确匹配，正常退出、冷启动从最近项重开仍为2版。独立 KeePass expected 只执行 History.RemoveAt(0)，当前字段、Times、其它历史/元数据均不改；原始产物比较、独立重存再比较通过，XC 两份均核对历史数及三个当前附件原字节。[完整 receipt](evidence/history-delete-independent-state.json)、[独立日志](evidence/history-delete-independent.log)。
- **容量独立生效**：从数量、容量均无限制且有3版历史的独立 XC 基线，仅把容量改为1字节，数量仍无限制，明确确认清理后一次安全保存，历史为0。高风险点匹配操作前密文；独立 expected 仅显式设置 HistoryMaxSize=1、有效 SettingsChanged 并清空超限历史，不改当前字段/Times。完整比较、独立重存复核、XC 原始 limits（count=-1、size=1）及两份各三个当前附件字节通过，冷启动重开仍为0。[完整 receipt](evidence/history-size-only-independent-state.json)、[独立日志](evidence/history-size-only-independent.log)。

原始两份 input 哈希均未改变；六张 Release26 实机截图的 SHA256 已并入各自 receipt。实际 GUI由自动化操作，使用真实授权面板，非人工点击验收。

Release25 的首次删除独立比较失败于自定义图标的 builtin fallback：0变48、CustomIconUUID相同。未放宽 Canonical；修复保存独立 fallback 后，Release26 原样比较通过。[失败诊断](evidence/history-delete-independent-attempt1.log)及内部 attempt25 加密产物/哈希清单均保留，不将旧失败重新标记通过。

ENTRY 限定观察：冷重开后受保护字段默认遮蔽，显式查看后隐藏、复制反馈及 CmdL 锁定后秘密操作消失；未读取剪贴板物理字节或记录字段值。宽编辑器仅打开后取消，密文仍等于已独立验证的保存产物；本轮未修改草稿，不能据此新增“修改草稿取消”证明。该项复用既有适用 GUI 证据与当前协调器测试。物理附件孤儿池回收由 Rust 定向测试证明，Canonical 证明存活引用的字段/历史附件字节保真；完整 G、VoiceOver 和所有算法/凭据矩阵仍分别验收。
