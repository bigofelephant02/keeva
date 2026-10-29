# Keelune V1 跨客户端 KDBX 互操作矩阵

本文件逐项记录 Rust 写入路径在独立客户端合成 fixture 上的覆盖范围与缺口。它是 [TASKS.md](TASKS.md) 中 A-03 的工作底稿，不是 V1 放行证明；任何结果只使用临时合成库和固定合成凭据。每个探针的报告只输出结构、哈希和通过/拒绝状态，不输出字段值、解密 XML 或凭据。

## 读取方式

- “修改”指通过 Rust 产品编辑命令改变当前条目字段或组织结构，再加密写出新文件；仅重新序列化不算修改。
- “独立重开”指用 KeePassXC CLI 或未修改的官方 KeePass 引擎重新认证并导出/比较；不是用 Rust 自己再读一次。
- “拒写”指 Rust 在创建输出文件前返回受限状态；源文件字节必须保持不变。
- 表中“已覆盖”不自动等于 V1 验收。F2 打包客户端、故障恢复、真实路径授权和性能门槛仍按 A-04/G 阶段单独判定。

更新：2026-10-29。A-03f–l 的既有结果按 TASKS/progress 同步到此索引；本轮新增运行证据是 A-04g 大附件验证。

## 覆盖矩阵

| 类别 | 独立来源 | Rust 读取 | 修改 | 加密写入 | 独立重开 | 结论 | 证据与缺口 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 深层分组（80 层） | KeePassXC 独立导入合成 4.1 | 通过 | 最深层重命名与分组标签编辑 | 通过 | KeePassXC 逐层重开 | **原样保留 + 修改成功** | A-03f/h：`verify_deep_groups.py`、`verify_deep_group_edit.py`，逐层核对与源文件不变；不宣称已穷尽深树移动/删除组合。 |
| Protected 字段 | KeePass 官方引擎与 KeePassXC 合成 4.1 | 通过 | 六个字段 staged edit 通过 | 有界写盘 + 备份通过 | KeePass 精确比较、KeePassXC 重开 | **原样保留 + 修改成功** | `verify_keepass_preservation.py`、`verify_edited_preservation.py --staged-fields`、`verify_keepassxc_edit_preservation.py`：自定义 Protected 值、`ProtectInMemory` 与密码保护位保持。 |
| 附件（当前与历史引用） | KeePass 官方引擎创建，KeePassXC 核对当前字节 | 通过 | 添加/删除/恢复通过 | 通过 | KeePass 精确比较、KeePassXC 导出字节 | **原样保留 + 修改成功** | `verify_attachments.py`、`verify_keepassxc_edit_preservation.py`：历史专用附件字节由 KeePass 比较，KeePassXC CLI 只导出当前附件。 |
| 17 MiB 附件与预算拒绝 | KeePass 引擎创建基础富内容库，合成不可压缩附件 | 通过 | 原子字段/附件编辑，失败恢复 | 通过 | KeePass 全模型/历史/二进制比较及重存，XC 导出精确字节 | **预算内成功，超预算安全拒绝** | `verify_large_attachments.py`，AES-AES 四种凭据；33 MiB 输入拒绝、原库未变；另有 Release GUI 17 MiB 保存和 XC 字节核对。未宣称所有算法的大文件矩阵或 App Sandbox 完成。 |
| 历史 | KeePass 官方引擎；KeePassXC 创建双上限 | 通过 | 字段编辑追加历史、上限裁剪通过 | 通过 | KeePass 顺序比较、KeePassXC 重开 | **原样保留 + 修改成功** | `verify_history_compatibility.py`、`verify_edited_preservation.py`、`verify_keepassxc_edit_preservation.py`。 |
| TOTP URI | KeePassXC 导入含 `otp` 的合成 4.1 | 通过 | 编辑同一条目其他字段后仍保留 URI | 通过 | KeePassXC 重开并比较完整语义 | **原样保留（存储）** | `verify_preservation.py`、`verify_keepassxc_edit_preservation.py`。本行只证明 URI 存储；计算与 UI 的既有证据另见 TASKS 的 F-02，完整辅助功能验收仍归 B-06/G。 |
| 回收站 | KeePassXC `rm` 产生真实回收站 | 通过 | 回收/恢复/永久删除由 Native 探针覆盖 | 通过 | KeePassXC 重开、KeePass 比较 | **原样保留 + 修改成功** | `verify_keepassxc_recycle.py` 证明独立来源 UUID/`PreviousParentGroup`；`verify_recycle.py` 覆盖产品操作。两者不是同一个 fixture，未合并证明“独立来源 + 产品操作”同时发生。 |
| 标签（条目/分组） | KeePassXC 导入合成 4.1 | 通过 | 产品分组标签编辑，直接/继承标签筛选 | 通过 | KeePassXC 重开分组标签与语义 | **原样保留 + 修改成功** | A-03g–i、D-03：`verify_deep_group_edit.py` 与 Rust/Widget 证据；继承为只读投影，不扁平写回。完整 GUI/辅助功能矩阵仍归 G。 |
| 未知扩展/歧义键 | KeePass 官方引擎认证的 17 类合成变体 | 只读打开通过 | 不适用 | **明确拒写** | KeePass/KeePassXC 读取状态逐项记录 | **安全拒写** | `verify_unknown_preservation.py`：元素、属性、注释、重复键、悬空引用等均在创建输出前拒绝，`can_save=false` 且原因匹配；源文件不变。拒写范围不等于所有未来 KDBX 扩展。 |

## 当前缺口（按优先级）

1. **F2 与真实权限/故障验收**：App Sandbox、精确观察/提交时序及完整发布门槛仍归 A-04/G，不能用本表代替。
2. **独立来源广度**：XC 原生导入覆盖默认 profile 的四种凭据；另 18 组 KDF/cipher 由 SDK 创建后 XC 重存，empty-combo 不在这 18 组内。不宣称全部 24 组均由 XC 原生生成。
3. **组合与运行环境广度**：深树/标签/回收站/历史各有切片证据，不宣称同一复杂 fixture 已穷尽全部组合；大附件新测试限 AES-AES 四种凭据。完整 P0 GUI、VoiceOver、性能和安全审计仍归 G。

附件不再有独立 16 MiB 产品上限。当前 codec 的整库密文/认证载荷运行包络仍为 32 MiB，聚合二进制共享此载荷包络，Native 暂存附件共享 32 MiB 快照额度；模型/解析/转换/KDF 工作预算也须同时满足。超预算返回受限错误并保留原库，不能把这些运行约束写成 KDBX 的 HistoryMaxSize，也不承诺无限大小附件。

## 复跑命令

```bash
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_preservation.py
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_keepassxc_edit_preservation.py
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_deep_groups.py
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_keepassxc_recycle.py
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_unknown_preservation.py
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_large_attachments.py
```

完整 24 组矩阵与故障注入见 `verify_edited_preservation.py --local-product`、`verify_attachments.py` 和 `verify_history_compatibility.py`；运行时间明显更长，按阶段出口单独执行。
