# 当前密码库设置：Core 切片与剩余链路

基线：Keelune_V1_SPEC.md §12，TASKS.md F-03m。完整设置页尚未完成；本记录只覆盖本轮实际实现，不是 V1 放行报告。

## 已实现的边界

- Domain 的 VaultSettings 保存库名称、原始 HistoryMaxItems / HistoryMaxSize、原始回收站启用值与 UUID 字符串；Domain/Application 不依赖 keepass-rs 或平台类型。未设置的历史参数仍为 None，不替换成新库的10项/6 MiB默认值。
- CoreHost.vault_settings 通过现有 query_document 返回 epoch/revision 绑定的投影；查询后仍核对同一模型与会话，锁定后不可读取。
- VaultMetadataEdit 仅包含名称、两个可选历史上限及明确修剪确认。None表示不修改，-1表示用户显式选择无限制；无法将无效负值、空名称、控制字符写入。回收站配置尚无 setter，主密码修改继续是独立凭据命令。
- EditMetadata 带 expected revision，使用现有 mutate_recoverable 的私有候选、资源预付、加密恢复接受和 publication fencing。失败不发布候选；修改历史上限前必须确认，在候选内按现有历史双上限规则修剪所有条目的最旧历史。只改库名不修剪或重设历史参数。
- 内部合成 example 使用固定 fixture 凭据、marker、限定输入文件及 create_new 输出；不会覆盖原文件，也不是产品入口。尚未向 Native MutationInput 或 FRB 增加这个变更的入口。

## 验证

```sh
cargo test --config config/cargo-china.toml --locked -p vault_kdbx --features local-write --lib metadata
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_vault_metadata.py
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_foundation.py
```

定向单测及完整 Foundation 的最终结果见 vault-settings-core-evidence.json。独立 KeePassXC 四项往返已验证：名称、条数、字节、无限制；全量合成 XML 语义比较保留既有 normalizer 的已知挥发字段排除，不代表所有未知 KDBX 特性均已放行。初版比较器清空 History 时保留了原 XML 缩进，导致空容器文本比较失败；修正的是预期合成 XML 的空容器文本，未增加忽略字段值的规则。

## 接续工作（F-03m 仍未完成）

1. 同一 HostRegistry 的类型化只读查询已由 F-03o 接通（见 vault-settings-frb-contract.md）；F-03p已将metadata暂存接入既有合格Native context并补header/Swift harness；仍需产品表单与完整端到端验收；保留 revision/epoch/operation 撤销。若增加 C ABI，必须同步 header、Swift harness、错误及生命周期合同。
2. 当前库/数据库菜单提供独立于 App Settings 的设置入口，名称、主密码重设、历史双上限、回收站配置均对照规格。历史大小显示不得将既有非整 MiB 值舍入后自动写回；未编辑参数不发送修改。
3. 历史修剪需要清楚的不可逆提醒、明确确认及实际保存前的高风险快照；确认未完成前不得调用修改。保存失败保留设置草稿，冲突不覆盖原文件。
4. 为回收站配置设计与验证实际行为。现有 ensure_bin 会把 disabled 重新设为 true，不能在加 setter 后继续默默覆盖用户的禁用选择；永久删除仍要独立确认，不能借开关暗中删除内容。
5. 完成真实合成 GUI/Sandbox/恢复、独立客户端双向、VoiceOver、焦点及视觉验收。Core 单测与适配器往返不能代替这些关卡。

固定顶层计数为37项；本切片不关闭F-03m或F-03，也不改变既有KDBX写入准入。
