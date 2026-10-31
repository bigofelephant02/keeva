# 类型化 TOTP 合同（限定迁移验收通过）

归入 A-05/F-02，非完整 V1、F2、全部视觉或安全审计通过。Rust 为同一 HostRegistry 状态源，Flutter 仅保留短期展示与交互，Swift 仅提供剪贴板有效期能力。

## 读取与验证

`validate_totp_uri` 入口立即零化守卫接管 URI，只返回有界算法/位数/周期，非法配置为 None、超长请求明确资源限制。`query_entry_totp` 显式 host/session/epoch/id/所见 revision；None 时间由 Rust 采样，Some(0) 真正表示 Unix 零。输出只有验证码、revision、采样时间和绝对 valid_until，不输出 URI/密钥/issuer。无/空/非法 stored otp 为可选 None，身份/锁定/条目/冲突错误仍分别拒绝。

Core EntryTotp 在销毁时清码，Native 在 deadline 溢出或读后 host/epoch/revision 撤销时持零化守卫。成功 FRB 传输与 Dart 不可变字符串仍按托管运行时处理，不宣称物理内存清零审计通过。没有 C ABI 布局变更或旧产品通道回退；CoreBridge totp/totpValidate 和 JSON helper 删除，内部 C 兼容性接口保留。

## 时间和复制

Flutter 校验 epoch/revision、6/8 位十进制码、周期范围、expires 与采样/周期边界关系；按绝对时间重算倒计时。过期立即撤下旧码并刷新，复制前重新查询，同一所见 revision 和会话仍有效才使用结果。验证码用可访问 Text 与唯一复制按钮，避免选区复制旁路。

现有唯一 ClipboardRelay/copyText 额外携带可选通用 `[notBeforeUnixSeconds,notAfterUnixSeconds)` 窗口，不新增验证码剪贴板或业务状态源。Native 拒绝缺半边、负数、布尔/小数/字符串及无效顺序；主线程最终写入前重查时钟和原隐私上下文，窗口外不写，已有内容保持。清除计时取用户 TTL 和窗口剩余时间较小值；普通复制不带窗口，原行为保持。锁定/选中变化/版本变化的迟到查询和反馈撤销。

## 验证

- Core118/Native78，默认与all-features严格Clippy，真实FRB生成，Swift6四凭据归档harness通过。首轮stored URI UnsupportedFormat遗漏和无效UUID测试期望已修正，失败日志保留，不输出验证码/URI。
- Flutter全套637项；此后周期窗口防畸形回包补强由53项定向与analyze覆盖，不冒称重跑全套。
- 私有NSPasteboard真实harness验证过期/未来窗口拒写保留内容、实际短窗口自动清除、原TTL/ownership/common-mode/modal-loop清除；用户剪贴板未用于该harness。
- Release32合成GUI当前码与独立公开RFC6238参考计算逐布尔比对通过，后续周期码变化并再次匹配，倒计时接近墙钟；显式复制反馈成功但未读取用户剪贴板物理字节。锁定撤销与冷重开当前码匹配通过，原只读库密文不变。
- 另一份合成副本仅改标题，触发既有URI真实typed验证并保存，没有输入/改变凭据或URI；官方KeePass完整Canonical、重存再比较与XC附件字节通过，Protected otp及全部其余数据保持。授权初次选错对象被正确拒绝，明确选择验证副本及其目录后通过，未绕过scope检查。

证据 `evidence/typed-totp-2026-10-31/`。正式Release32已安装（来源ee0158b），旧31、隔离32和构建32正常退出后注销移入废纸篓；身份见current-application-installation.json。
