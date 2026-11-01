# 新摘要路径的独立客户端互操作

2026-11-02，F-04b 的密码因子/KDBX 4.1 有限验证，不是系统生物识别或完整产品验收。

```sh
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_quick_unlock_interop.py
```

独立 KeePassLib 2.61.1 生成六份富结构合成输入，覆盖 AES-KDF/Argon2d/Argon2id × AES/ChaCha。开发探针先用固定合成主密码读取为只读文档，取得一次性材料，再经新的 `unlock_with_password_digest` 认证路径打开可编辑文档并编码；不设置/修改文件 KDF 或加密参数。额外拒绝错误摘要、再次登记、无标记工作区及覆盖已有输出。

KeePass 独立比较原件与 Rust 输出的 canonical 语义/历史附件字节，并独立重存后再完整比较；KeePassXC 2.7.12 分别导出两侧语义和当前附件字节，比较一致。参数头检查、原输入和已有输出的加密字节不变均通过。比较器继续使用既有、已文档化的 Generator/HeaderHash/保留字段及池 ID 等规范化排除，不宣称原密文字节与重新编码结果相同。

六组均通过，原始 JSON 保留 profile 与密文 SHA-256，不记录主密码、材料、解密 XML/字段或完整投影；秘密只在内部进程内比较。独立 KeePass 源码和 SDK 归档指纹由既有 bootstrap 检查，未修改独立引擎实现。

探针只在 `dev-fixtures` + `local-write` 两特性下编译，不进入产品；固定合成凭据和显式工作区标记，不提供任意凭据或覆盖入口。合成 KDF 为原开发 fixture 的低成本参数，产品仍读取真实文件参数。此验证不覆盖 KDBX 4.0、组合/keyfile 快速认证、持久钥匙串、登记撤销、冷开、真实硬件和 GUI；不能关闭 F-04b/F2/G 关卡。

既有普通密码 24 组互操作的最新回归及 Foundation 结果见 progress.md；新增路径六组证据单独保存，不能混为 30 组相同路径。正式应用未更新；顶层 30/37 已完成、7 项未完成。
