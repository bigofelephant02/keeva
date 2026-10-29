# 密码短语固定词表

- 来源：EFF 2016 大词表，<https://www.eff.org/files/2016/07/18/eff_large_wordlist.txt>；仓库副本：`crates/vault_application/resources/eff_large_wordlist_2016.txt`。
- 固定 SHA-256：`addd35536511597a02fa0a9ff1e5284677b8883b83e986e43f15a3db996b903e`。词表为 7,776 行，五位 1–6 骰子码覆盖 `11111` 至 `66666`，词唯一，最长 9 个 ASCII 字符。构建时内嵌，运行时不下载或更新。
- Rust 使用系统 CSPRNG，每词独立采样两个字节；拒绝 `sample >= 62208` 后以 `sample % 7776` 映射。每词可选空间相等，6 词约 77.5 bit 理想随机熵。此数值是假设独立均匀选择的估计，不声称抵抗所有攻击，也不把用户修改后的短语纳入估计。
- 允许 6–12 词，默认 6 词，用空格连接。无效数量在读取熵前拒绝；熵失败、会话撤销和输出不足均不返回部分短语。词表结构、唯一性与采样映射由 Rust 测试验证；主 ABI 和 Swift harness 覆盖真实产品入口。
