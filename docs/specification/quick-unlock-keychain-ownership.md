# 系统记录封装、读取验证与条件删除

2026-11-02，F-04b 的 Native Rust/窄 OS 接口合同，尚未接 C/FRB/Flutter 或真实钥匙串。

Rust `ProtectedKeychainProvider` 已实现 Core 的 persistent provider 方法：64 字节定位符绑定 source/record，32 字节所有权标签来自非秘密完整 intent 元数据；144 字节受保护 payload 绑定 magic、source、record、nonce、credential version 与 32 字节密钥等价材料。材料与 payload 仅在同步借用中存在，使用 Zeroizing；没有 Debug/serde/普通 DTO 或日志路径。

add-only 后必须受保护读取：只接受一次完整 callback、精确长度和 ctutils 0.4.7 的整包恒定时间相等检查。取消、结果不明、零/重复 callback、错误身份/版本/材料均不能变成 Verified；已存在的不匹配记录不覆盖。无 journal 的旧 record-only 方法不执行任何系统 IO。

删除调用一个包含 locator 和 ownership 的 OS 原子匹配查询，不做“先读后无条件删”。Swift 的 store/withMaterial 现均强制 32 字节 ownership（kSecAttrGeneric），删除只有 deleteOwned；已删除未使用的裸 delete 与可省略 owner 路径。Swift 只校验边界并传 OS 属性，不解析 payload、不比较材料、不决定配置状态。[Apple generic 属性](https://developer.apple.com/documentation/security/ksecattrgeneric)、[删除查询](https://developer.apple.com/documentation/security/secitemdelete(_:))。

Root 新增 Native 端口测试五组通过，含真实合成 KDBX 主密码材料→Core persistent request→受保护包 readback→journal receipt→lock/精确退休的组合；OS 与该组合中的 journal 是内存端口，不是实际系统 Keychain。另覆盖 nonce/版本不同的 foreign 不误删、损坏/重复读取、非法材料、旧接口不能触发 IO。Swift 6/macOS12 strict 合成 harness 与三个 verifier 测试通过；三个 Rust 锁文件在线审计通过，Native 只直接使用已有锁定 ctutils/sha2 版本，未升级包版本。

真实 Kernel 是否按该条件查询匹配、真实 ACL/取消、签名/profile、冷启动快速认证、C callback/context 生命周期与产品开关均未验证或接线；合成 receipt 明确标记 `real_keychain_ownership_matching_verified=false`。不可用时不得降低到无 owner 删除、普通存储或 UI bool 配置成功。原主 ABI26/FRB2 未改，新增 Rust helper 不是新 C ABI。

下一步还需配置 owner、改密撤销及实际 bridge。改密撤销应在原 `save/workflow.rs` 的 durable recovery 后、文档/revision 原子接纳处联动；持久禁用必须先于接纳，不能等 Swift 返回或原件保存成功才处理。恢复内容与原安全保存继续复用，不新建第二套改密事务。journal credential version 只能为随机/计数，绝不能保存预 KDF 秘密校验码。外部认证失败不能断言一定是外部改密（也可能是篡改），资源不足/取消不应冒充凭据版本变化。

正式应用未覆盖；F-04b 开放，固定30/37完成、7项未完成。
