# 密码生成器安全验收（F-01）

日期：2026-10-27。只使用合成数据；不记录生成结果。

## 范围与结论

V1 生成器为 **会话绑定、只读模型、失败关闭** 的实现：

- 生产熵源：`crates/vault_native/src/password.rs` 的 `SystemEntropy` 直接调用 `getrandom::fill`，不使用时间、计数器或 Flutter 随机数。
- 策略与采样：`crates/vault_application/src/password.rs`。
- Native 边界：`kl_password_generate` 只返回 `{epoch,revision,value}` 的 JSON，长度 ≤1024 字节；坏句柄/epoch/策略失败时输出长度为零。
- Flutter 只把结果填入当前草稿的受保护密码输入框，不调用 `edit`/`mutate`/`save`，不写入 KDBX。

结论：F-01 的实现与草稿插入验收通过。剩余限制是未做形式化统计/第三方熵认证；安全性依赖操作系统 CSPRNG。

## 关键性质

1. **均匀映射**：`index()` 丢弃 `byte >= 256 - 256 % count` 的尾部字节，避免取模偏差；对每种实际字母表大小有测试。
2. **全候选拒绝**：先生成完整候选，再要求所有选中的字符类出现；不通过则重试，最多 128 次，避免强制位置偏差。
3. **有界输入/输出**：长度 8–128、classes 仅 bit 0..3、excludeSimilar 0/1；非法策略在读取熵前拒绝。
4. **失败关闭**：熵源错误/耗尽返回内部错误，不返回部分或空密码；输出缓冲在失败时清零长度。
5. **无持久化副作用**：生成路径只读当前模型并返回字段值；不改变 revision、dirty、history 或文件。
6. **锁定竞态**：生成在会话查询路径内，锁定/关闭后不能在途返回生成值（应用测试覆盖）。

## 验证命令与结果

```bash
cargo test -p vault_application --locked password
```

4/4 通过：

- `every_byte_rejection_mapping_is_uniform_for_every_supported_alphabet_size`
- `all_policies_respect_length_allowed_characters_and_each_requested_class`
- `generation_cannot_block_lock_shutdown_or_deliver_a_revoked_secret`
- `invalid_policy_never_reads_entropy_and_rejection_and_entropy_failure_are_bounded`

```bash
cd apps/desktop
fvm flutter test --no-pub test/editing_test.dart --plain-name "generator"
```

4/4 通过：

- 新条目生成只填 concealed 草稿，不应用/保存；
- 策略控件禁止空字符类并传递请求参数；
- 生成失败保留原密码并可重试；
- 最小窗口尺寸可用。

## 代码证据

- `crates/vault_native/src/password.rs`：生产 `getrandom` 熵源与 ABI。
- `crates/vault_application/src/password.rs`：策略、拒绝采样、全候选拒绝、测试。
- `apps/desktop/lib/main.dart` 的 `generatePassword`：只接收 ABI JSON，不落盘。
- `apps/desktop/lib/entry_workspace.dart`：生成结果填入草稿字段。
- `apps/desktop/lib/main.dart` 的 `new-entry generator...` 测试：生成后未调用 apply/save。

## 未覆盖 / 风险

- 未做 FIPS 140 或统计套件认证；`getrandom` 的 OS 质量是信任边界。
- 未在真实 GUI 最小窗口截图矩阵中重复 F-01（生成器 UI 已有 Widget 尺寸测试）。
- 密码生成器设置本身不持久化（每次打开默认值）；不影响本次安全验收。
