# Keelune V1 跨客户端 KDBX 互操作矩阵

本文件逐项记录 Rust 写入路径在独立客户端合成 fixture 上的覆盖范围与缺口。它是 [TASKS.md](TASKS.md) 中 A-03 的工作底稿，不是 V1 放行证明；任何结果只使用临时合成库和固定合成凭据。每个探针的报告只输出结构、哈希和通过/拒绝状态，不输出字段值、解密 XML 或凭据。

## 读取方式

- “修改”指通过 Rust 产品编辑命令改变当前条目字段或组织结构，再加密写出新文件；仅重新序列化不算修改。
- “独立重开”指用 KeePassXC CLI 或未修改的官方 KeePass 引擎重新认证并导出/比较；不是用 Rust 自己再读一次。
- “拒写”指 Rust 在创建输出文件前返回受限状态；源文件字节必须保持不变。
- 表中“已覆盖”不自动等于 V1 验收。F2 打包客户端、故障恢复、真实路径授权和性能门槛仍按 A-04/G 阶段单独判定。

## 覆盖矩阵

| 类别 | 独立来源 | Rust 读取 | 修改 | 加密写入 | 独立重开 | 结论 | 证据与缺口 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 深层分组（80 层） | KeePassXC 独立导入合成 4.1 | 通过 | 未覆盖 80 层修改 | 有界重写通过 | KeePassXC 逐层重开 | **原样保留**（读取/重写） | `verify_deep_groups.py`：树、标签、零条目与源文件字节一致。80 层重命名/移动仍未验证；浅层分组重命名/移动另见 `verify_movement.py`。 |
| Protected 字段 | KeePass 官方引擎与 KeePassXC 合成 4.1 | 通过 | 六个字段 staged edit 通过 | 有界写盘 + 备份通过 | KeePass 精确比较、KeePassXC 重开 | **原样保留 + 修改成功** | `verify_keepass_preservation.py`、`verify_edited_preservation.py --staged-fields`、`verify_keepassxc_edit_preservation.py`：自定义 Protected 值、`ProtectInMemory` 与密码保护位保持。 |
| 附件（当前与历史引用） | KeePass 官方引擎创建，KeePassXC 核对当前字节 | 通过 | 添加/删除/恢复通过 | 通过 | KeePass 精确比较、KeePassXC 导出字节 | **原样保留 + 修改成功** | `verify_attachments.py`、`verify_keepassxc_edit_preservation.py`：历史专用附件字节由 KeePass 比较，KeePassXC CLI 只导出当前附件。 |
| 历史 | KeePass 官方引擎；KeePassXC 创建双上限 | 通过 | 字段编辑追加历史、上限裁剪通过 | 通过 | KeePass 顺序比较、KeePassXC 重开 | **原样保留 + 修改成功** | `verify_history_compatibility.py`、`verify_edited_preservation.py`、`verify_keepassxc_edit_preservation.py`。 |
| TOTP URI | KeePassXC 导入含 `otp` 的合成 4.1 | 通过 | 编辑同一条目其他字段后仍保留 URI | 通过 | KeePassXC 重开并比较完整语义 | **原样保留（存储）** | `verify_preservation.py`、`verify_keepassxc_edit_preservation.py`。只证明 URI 存储；验证码计算、6/8 位算法、锁定撤销仍是 F-02。 |
| 回收站 | KeePassXC `rm` 产生真实回收站 | 通过 | 回收/恢复/永久删除由 Native 探针覆盖 | 通过 | KeePassXC 重开、KeePass 比较 | **原样保留 + 修改成功** | `verify_keepassxc_recycle.py` 证明独立来源 UUID/`PreviousParentGroup`；`verify_recycle.py` 覆盖产品操作。两者不是同一个 fixture，未合并证明“独立来源 + 产品操作”同时发生。 |
| 标签（条目/分组） | KeePassXC 导入合成 4.1 | 通过 | 编辑同一条目字段后条目/分组标签保持 | 通过 | KeePassXC 重开并比较完整语义 | **原样保留** | `verify_keepassxc_edit_preservation.py`、`verify_deep_groups.py`。**缺口**：产品 UI 的标签增删/筛选（D-03）尚未实现或验证；未验证 KDBX 4.1 分组标签继承语义在保存后不被扁平化。 |
| 未知扩展/歧义键 | KeePass 官方引擎认证的 17 类合成变体 | 只读打开通过 | 不适用 | **明确拒写** | KeePass/KeePassXC 读取状态逐项记录 | **安全拒写** | `verify_unknown_preservation.py`：元素、属性、注释、重复键、悬空引用等均在创建输出前拒绝，`can_save=false` 且原因匹配；源文件不变。拒写范围不等于所有未来 KDBX 扩展。 |

## 当前缺口（按优先级）

1. **80 层分组修改**：只有读取/重写证据；深树重命名、移动、删除仍缺跨客户端验证。
2. **产品标签编辑与继承语义**：条目/分组标签可原样保留，但 UI 增删、筛选和 4.1 分组标签继承尚未验证；属于 D-03。
3. **TOTP 计算与 UI**：当前只证明 URI 存储，RFC 向量、位数/算法、锁定撤销属于 F-02。
4. **独立来源与产品操作同一 fixture**：回收站分别验证了“KeePassXC 来源重写”和“产品操作”，但没有在同一 80 层/富内容库上同时执行。
5. **完整矩阵广度**：新的 `verify_keepassxc_edit_preservation.py` 只跑 AES-AES + 密码一种配置；24 组 KDF/密文/凭据矩阵仍由 KeePass 来源的编辑探针覆盖，KeePassXC 来源尚未扩展到全部组合。
6. **F2 故障恢复**：掉电/崩溃/权限撤销下的写入门槛仍按 A-04 单列，不能由本矩阵替代。

## 复跑命令

```bash
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_preservation.py
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_keepassxc_edit_preservation.py
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_deep_groups.py
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_keepassxc_recycle.py
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_unknown_preservation.py
```

完整 24 组矩阵与故障注入见 `verify_edited_preservation.py --local-product`、`verify_attachments.py` 和 `verify_history_compatibility.py`；运行时间明显更长，按阶段出口单独执行。
