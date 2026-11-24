# V1 发布证据索引（G-02）

> 此为历史发布材料。现行产品与验收范围见 [V1 规格](../../specification/Keelune_V1_SPEC.md)。

日期：2026-10-27。仅合成库、合成凭据和隔离 Release；不包含真实用户密码库。

## 发布验证入口

`python3 scripts/verify_release.py --full` 已通过，结果：`target/release-verification.json`（fmt、workspace tests、Flutter analyze/test、证据索引、clippy all-features、Foundation）。

## 自动验证

| 项目 | 证据 | 结果 |
| --- | --- | --- |
| Foundation（Rust/ABI/Swift harness） | `target/foundation-g02.log` | 见运行记录 |
| Flutter 测试 | 195 项 | 通过 |
| Rust clippy all-features | `-D warnings` | 通过 |
| 附件互操作 | `scripts/verify_attachments.py` | 24/24 |
| 历史互操作 | `scripts/verify_history.py` | 24/24 |
| 管理/新建 | `scripts/verify_management.py` | 24/24 |
| 新建附件 Native/Swift | `scripts/verify_create_attachments.py` | AES-AES 四凭据恢复/保存与 KeePassXC 当前附件字节通过；C-06k 隔离 GUI 成功保存通过，完整故障/Sandbox 未验收 |
| 原子编辑附件 Native/Swift | `scripts/verify_atomic_edit_attachments.py` | AES-AES 四凭据权限失败/恢复与 XC 当前附件字节、一次历史 XML 通过；C-06p Flutter/隔离 GUI 成功保存通过，完整故障/Sandbox 未验收 |
| 模板标准字段删除 | `scripts/verify_atomic_edit_attachments.py --remove-standard-fields` | AES-AES 四凭据、KeePass 全语义/二进制比较、隔离 GUI 删除/撤销/重开通过；C-06q，非完整 Sandbox/VoiceOver 证明 |
| 标签/移动 | `scripts/verify_edit_move.py --tags` | 通过 |
| 回收站 | `scripts/verify_recycle.py` | 24/24 |
| 恢复 | `scripts/verify_restore.py` | 5/5 |
| 批量 | `scripts/verify_batch.py` | 3/3 |
| 深组闭环 | `scripts/verify_deep_group_edit.py` | 82 节点 |

## 真实 macОS 窗口截图

| 场景 | 文件 |
| --- | --- |
| 浅色条目详情 | `target/b06-light.png` |
| 深色条目详情 | `target/b06-dark2.png` |
| 全屏三栏 | `target/b06-fullscreen.png` |
| 设置窗口 520×552 | `target/settings-window3.png` |
| 设置深色/紧凑/3 份保存 | `target/settings-saved.png` |
| 冷启动设置重开 | `target/settings-reopened.png` |
| 高对比主题 | `target/b06-high-contrast.png` |
| 保存成功后详情 | `target/c07-saved2.png` |
| 保存失败保留草稿 | `target/c07-failed2.png` |
| 历史浏览 | `target/c07-history.png` |
| 历史恢复并保存 | `target/c07-history-saved.png` |
| 历史撤销 | `target/c07-history-undone.png` |

截图由隔离 Release 自动打开/解锁/操作后抓取，不是人工逐步点击。窗口为合成库；不含真实用户数据。

## 仍未完成的 G-02 门槛

1. 人工逐步 GUI 走查（当前为隔离自动化触发）。
2. 真实 App Sandbox 拒绝/重试、真实 ENOSPC、外部写入精确时序。
3. VoiceOver 朗读、完整键盘焦点链、高对比实机截图。
4. 性能基线与安全审计。
5. Developer ID 签名/公证、正式安装包与发布说明定稿。

## 风险披露草案

- 产品仍为本地优先 KeePass 客户端；不提供云同步、浏览器扩展或生物识别解锁。
- 部分 macOS 辅助功能与 App Sandbox 场景尚未完成实机验收。
- 自动备份/恢复默认开启；真实磁盘满、外部非协作写入与恢复后自动重开仍需实机验证。
- 所有当前证据来自合成库；不得把测试凭据或 fixture 打包进用户应用。

## 2026-11-01：普通另存限定验收（Release64）

见[合同](../retired-workflows/typed-session-copy-contract.md)与[evidence/typed-session-copy-2026-11-01/release64-verification.json](../../specification/evidence/typed-session-copy-2026-11-01/release64-verification.json)。63失败被保留，64的真实普通/失败重试/冷开和4独立完整比较通过；这不是完整V1发布关卡通过，正式安装另以current-application-installation.json为准。
