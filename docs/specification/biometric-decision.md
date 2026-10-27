# 生物识别快速解锁决策（F-04）

日期：2026-10-27。

## 结论

V1 **不启用** Touch ID / 生物识别解锁，只显示设备能力状态。该决定符合 F-04 的“仅在平台能力与安全门槛满足时接入”条件：

- 当前 V1 没有把主密钥包装进 Keychain/Secure Enclave 的已审计设计；
- 仅调用 `LAContext.evaluatePolicy` 只能证明“本机用户在场”，不能替代主密码保护 KDBX 密钥；
- 在缺少安全密钥存储、失败锁定策略、降级/撤销路径与独立安全评审时接入，会扩大攻击面而不是提高安全性。

## 当前产品行为

- 设置窗口“快速解锁”段显示此 Mac 是否支持生物识别；
- 明确说明 V1 仍要求主密码，生物识别解锁尚未启用；
- 不调用 `evaluatePolicy`，不产生 Touch ID 提示；
- 不存储任何生物识别密钥或主密钥包装。

## 启用前门槛

1. 设计并评审 Keychain/Secure Enclave 包装的主密钥生命周期；
2. 失败次数、锁定、降级到主密码、撤销与设备变更策略；
3. App Sandbox/Keychain access group 权限核对；
4. 真实 Touch ID 实机矩阵、误识别/取消/锁屏/重启；
5. 独立安全评审与发布说明披露。

## 证据

- `apps/desktop/macos/Runner/AppDelegate.swift` 的 `quickUnlockStatus`；
- 设置窗口截图 `target/settings-window3.png`；
- 当前 Release 无生物识别 entitlement/Keychain 使用。
