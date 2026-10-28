# 需要人工/系统授权的验收项

日期：2026-10-28。以下项目已实现，但当前会话无法自动完成；不得用合成测试替代。

## 1. 真实 App Sandbox 保存授权

状态：代码与合成 Native/Swift 验证通过；`scripts/verify_mac_core_save.py` 的保存授权面板需要人工点击。

人工步骤：

```bash
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_mac_core_save.py prepare
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_mac_core_save.py select
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_mac_core_save.py restore
python3 scripts/verify_mac_core_save.py collect
```

2026-10-28 实测：ad-hoc 签名的隔离 harness 启动后 `outside_write_denied_before_grant=false`，即应用在授权前已经能写该目录，未形成真实 Sandbox 拒绝证据；随后 harness 自行退出，未显示可用面板。用本机 Apple Development 证书重签后结果相同（仍为 false），说明仅换成开发证书不足以让该 ad-hoc/无 provisioning 的 harness 强制 App Sandbox。需要 Developer ID + 正确 provisioning/App Store 签名环境，或修正 harness 的 Sandbox 强制方式后重试。

## 2. VoiceOver 实机

尝试：

```bash
open -a VoiceOver
osascript -e 'tell application "VoiceOver" to get content of last phrase'
```

当前 VoiceOver 停在 Quickstart，AppleScript 查询阻塞；需要在“系统设置 → 隐私与安全性 → 辅助功能/自动化”授权后，人工朗读并记录：
- 登录/解锁；
- 条目列表与详情；
- 编辑工作区错误 live region；
- 设置窗口；
- 键盘焦点链。

## 3. 真实 ENOSPC 与外部写入时序

本地 APFS 空间耗尽已由 `scripts/verify_enospc.py` 覆盖：16 MB 附件库填满 40 MB 卷后正式保存返回 ENOSPC，源库不变。仍缺真实 App Sandbox 下的空间耗尽、观察/提交之间的精确竞态与失败候选清理核对。

## 4. KeePassXC 来源的 4.1 KDF/凭据矩阵

KeePassXC CLI `db-create`/`import` 当前均写 **KDBX 3.1**；GUI 才能选择 4.1 与 KDF/cipher。需要人工用 KeePassXC GUI 生成 24 组 4.1 fixture，再运行产品 edit + KeePassXC reopen。

## 5. 签名、公证与正式安装

当前 ad-hoc，未 Developer ID，未公证。正式交付前需要：
- 签名证书与公证；
- Gatekeeper 首次启动验证；
- 只保留一个 `~/Applications/Keeplune.app`；
- 发布说明与 SHA-256。
