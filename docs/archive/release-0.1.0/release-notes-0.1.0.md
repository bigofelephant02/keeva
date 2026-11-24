# Keelune 0.1.0 发布说明（草案）

> 此为历史发布材料。现行产品与验收范围见 [V1 规格](../../specification/Keelune_V1_SPEC.md)。

> 状态：**V1 发布门槛尚未全部通过**。以下说明用于内部发布评审，不是已上架版本公告。

## 功能

- 本地 KeePass KDBX 4.1 密码库打开、新建、解锁、锁定。
- 条目浏览、搜索、分组、收藏/最近使用（本地元数据）。
- 条目字段编辑、移动、回收站/恢复/永久删除。
- 标签、TOTP、密码生成器、附件、历史记录。
- 批量回收站/移动/标签事务。
- 自动备份：每日/高风险快照、浏览、密码校验、恢复、自动重开、失败拒绝。
- 深色/浅色/系统高对比主题、全屏、紧凑窗口、键盘快捷键。
- 设置窗口：外观、备份、安全、快速解锁状态。

## 安全与隐私

- App Sandbox；Release entitlement 仅用户选择文件读写与 app-scope bookmark；**无网络权限**。
- 密码库只在本地加解密；无云同步、无遥测。
- 备份文件为加密 KDBX，存放在 app 私有目录。
- 剪贴板自动清除、空闲/锁屏锁定、敏感输入使用原生安全输入。

## 已知限制（发布前必须披露）

1. 当前构建为 **ad-hoc 签名**，未使用 Developer ID，未公证；Gatekeeper 首次启动需要用户确认。
2. 真实 App Sandbox 保存授权面板、拒绝/重试、真实磁盘满（ENOSPC）尚未完成人工实机验收。
3. VoiceOver 完整朗读、全窗口键盘焦点链、真实系统“提高对比度”开关未完成实机矩阵。
4. 历史恢复/撤销与保存成功/失败已通过隔离自动化实机；人工逐步走查仍缺。
5. 未进行第三方安全审计、Instruments 长时间性能/泄漏测试；仅完成空载 RSS 与 bundle 扫描。
6. 设置窗口保存/重开、生物识别解锁未启用；快速解锁仅显示设备能力状态。
7. 收藏/最近过滤当前加载页，未实现全库跨页过滤。

## 发布前检查

```bash
python3 scripts/verify_foundation.py
cd apps/desktop && fvm flutter test --no-pub
python3 scripts/verify_release_evidence.py
```

并完成 G-02 人工 GUI、Sandbox/ENOSPC、VoiceOver、签名/公证与安全审计。
