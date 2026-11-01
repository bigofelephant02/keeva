> 2026-11-02 接续：持久登记日志、真实macOS文件适配及强制owner系统协议已补有限验证，见 [持久日志](quick-unlock-durable-journal.md)、[文件后端](quick-unlock-journal-storage.md)、[系统所有权](quick-unlock-keychain-ownership.md)。下文是原切片证据；旧“无跨进程日志”及“裸delete”缺口已由新切片替代，持久配置owner/改密撤销、C/FRB与真实Keychain仍未完成。

# 快速解锁：macOS 安全存储能力

2026-11-02，F-04b 的系统适配切片，尚未接产品。Rust 登记/撤销状态、来源绑定和 Flutter 授权流程不在本适配器中重建。

## 实现

`native/apple/BiometricKeyStore.swift` 只提供三个系统操作：新增精确 opaque record、经过系统授权后同步借用材料、删除精确 record。固定 service，非秘密记录 ID 转为账号；材料始终为原始字节，不转 String/Swift Data、不经过 Dart/普通偏好或日志。读取临时借用 Security-owned CFData，离开 closure 后不得保留指针。

所有查询明确使用 Data Protection Keychain，禁止同步；访问控制仅 `biometryCurrentSet` 与 `WhenPasscodeSetThisDeviceOnly`。读取使用新 LAContext、零复用时间、隐藏设备密码 fallback，不调用 evaluatePolicy 布尔值代替钥匙串访问控制。取消、不可用、认证失败、缺项、重复项及原 OSStatus 返回上层；不降级到旧 file keychain、userPresence 或普通存储。[Apple macOS Keychain 合同](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains)、[生物识别访问控制](https://developer.apple.com/documentation/localauthentication/accessing-keychain-items-with-face-id-or-touch-id)。

store 是非交互 add-only；重复不覆盖、不执行 update。成功仅表示系统接受存储，**不代表快速解锁配置完成**。后续 Rust 必须控制交互读取、材料校验及来源/生命周期复核，失败或迟到写入仍需精确清理。delete 也只删除本 service 的完整账号，不做 broad wipe。

## 已验证

```sh
python3 scripts/verify_biometric_key_store.py
python3 -m unittest discover -s scripts/tests -p test_biometric_key_store_verifier.py -v
```

真实 swiftc、Swift 6、warnings-as-errors、macOS 12 编译目标通过；运行的是注入内存 backend 的合成 harness。核验 ACL 参数、非同步属性、借用字节、精确隔离、duplicate 不覆盖、取消/故障、上下文失效及 store 不自行认定登记完成。三个 verifier 测试还检查编译失败先撤销旧成功 receipt、错误输出不得颁发通过，以及成功范围必须标为有限合成验证。证据在 `evidence/quick-unlock-provider-2026-11-02/`。

## 未验证与后续

未执行真实 SecItem 读/写/删、生物识别或签名/profile 修改；未接 Xcode 产品、C ABI、MethodChannel 或 Flutter 开关。Security 返回的 immutable CFData 物理擦除未经证明；Swift 指针借用依赖调用方遵约，不等于 Rust 生命周期证明。

只读本机签名预检发现已有 Apple Development identity，但两个标准 provisioning profile 目录均无 profile；未打印身份标识或证书内容。Apple 明确现代 Keychain access-group entitlement 需 profile 授权，后续须核对实际签名应用和系统授权，不能据此声称所有 Keychain API 均不可用或要求另购账号。此预检仅覆盖所检查目录，不证明不存在其他位置的 profile。[Apple TN3137](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains)。

Rust 材料基础见 [quick-unlock-authentication.md](quick-unlock-authentication.md)；仍需 source/session/epoch/generation 与 credential-generation 登记/撤销合同，typed 用户授权/主密码回退，以及真实签名合成库的开启、冷开、取消、锁定、改密、禁用、更新身份和辅助功能验收。F-04b 与 G-02 保持开放；正式应用未更新，顶层 30/37 已完成、7 项未完成。
