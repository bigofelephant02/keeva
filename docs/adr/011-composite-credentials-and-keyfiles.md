# ADR 011：组合凭据与 keyfile 读取

日期：2026-10-20。状态：接受 F2 只读认证切片；完整格式保真、文件保存和产品安全审计仍待验收。

## 决策

Application 定义只在调用期间借用的 `UnlockCredentials`，包含可选主密码和可选 keyfile 字节，没有 Debug/Serialize。`None` 与 `Some("")` 的主密码语义不同；允许 password-only、keyfile-only、组合凭据，全部缺失返回 InvalidArgument。CoreHost 通过同一 generation 发布路径处理全部凭据组合，不保留解锁凭据用于以后保存。

第三方类型仅在 `vault_kdbx` 内使用。依赖的 XML v2 keyfile 解析明确缺少 checksum 校验，因此适配器先完成解析/校验，再传入固定 64 字节十六进制格式。这避免第三方再次解释 XML，也避免恰好以 `<` 开头的原始密钥被重新识别为 XML。中间 key/data/canonical 缓冲区使用 Zeroizing；调用者仍需清理其持有的输入副本，不宣称全部依赖临时内存清零。

支持的 keyfile 形式为 32 字节二进制、64 字节十六进制、XML v1（1.0/1.00、Base64）、XML v2（2.0、hex + checksum），其他普通文件使用 SHA-256。XML v2 要求 32 字节解码密钥，Hash 为其 SHA-256 前 4 字节；格式依据 [KeePass 主密钥说明](https://keepass.info/help/base/keys.html) 与 [KeePassXC 2.7.12 FileKey 实现](https://github.com/keepassxreboot/keepassxc/blob/2.7.12/src/keys/FileKey.cpp)。这里只实现格式语义，没有复制客户端源代码。

| 边界 | 策略 |
|---|---|
| 总输入 | 最多 1 MiB；空文件为 InvalidKeyFile |
| 已识别 KeyFile XML | 最多 64 KiB、64 事件；只接受 KeyFile/Meta/Version/Key/Data 结构，拒绝重复或未知结构 |
| XML 内容 | UTF-8；Data 最多 4096 字节文本、Version 最多 32 字节；允许 ASCII 排版空白；DTD/实体引用/处理指令拒绝 |
| v2 checksum | Hash 必须存在、为 8 位 hex 且匹配，错误返回 InvalidKeyFile，不退回普通文件哈希 |
| 未知版本 | UnsupportedFormat，不默默当作 v1 解码 |
| 凭据不匹配 | 结构有效但密钥/组合错误返回 AuthenticationFailed，与 header 认证失败保持相同边界 |

预检仍先拒绝超预算 KDBX 头部；keyfile 正规化和认证在同一个 codec 解锁门内执行。文件大小与 KDF/解压/XML 预算不因组合认证而放宽。

## Native ABI v2

保留所有 v1 函数，`kl_abi_version()` 返回 2，新增 `kl_vault_unlock_with_keyfile`。`KL_CREDENTIAL_PASSWORD=1` 与 `KL_CREDENTIAL_KEY_FILE=2` 指定存在的组件，禁止空 flags/未知 bits。缺失组件必须 NULL+0；存在的空密码可 NULL+0 加 PASSWORD flag，keyfile-only 不设置 PASSWORD。

错误码新增 `KL_INVALID_KEY_FILE=12`，旧错误码不变。所有失败仍清零 out_token；借用内存、非复用句柄、跨宿主拒绝、epoch/generation 与 shutdown 合同不变。Rust、C header 与 Swift 静态/动态 harness 同时更新。

## 已执行证据与限制

- Rust 测试覆盖 AES-KDF/Argon2d/Argon2id 的三种主密码状态与 keyfile 认证、错误组合、摘要/结构/资源错误，以及 lock_all/shutdown 的在途撤销。
- Swift 静态/动态 harness 验证旧密码入口、v2 组合/keyfile-only、错误 keyfile/密码/摘要、空密码与缺失密码区别、失败 token 清零、锁定后的旧 epoch 拒绝。
- KeePassXC 2.7.12 实际创建 XML v2 keyfile 并修改合成库的组合密钥；Core 和独立客户端均通过 XML v1/v2、raw32、hex64、任意文件哈希的读取。两端均拒绝 v2 checksum 损坏；Core 拒绝有效但错误的 keyfile。

所有文件为临时合成库/合成 keyfile，不读取或改写用户真实库。完整 KeePass/KeePassXC 4.1 字段与附件历史保真、更多 KDF/加密组合的独立样本和故障恢复仍是 F2 未通过的关卡。此切片没有产品数据库写入入口。
