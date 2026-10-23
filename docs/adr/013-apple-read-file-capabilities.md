# ADR 013：Apple 只读文件能力与协调

日期：2026-10-21。状态：接受原生只读切片和合成 App Sandbox 验证；不放行产品保存或 F3。

## 分层和生命周期

Foundation bookmark、URL 与 scope start/stop 属于 Apple adapter，不能将授权对象降为跨平台路径字符串。`native/apple/FileAccess.swift` 仅管理文件能力与加密 I/O；Rust 仍是数据库、会话、dirty、冲突和恢复决策的状态源。此切片使用现有 ABI 接收加密字节，未新增文件写入 ABI 或 Swift 业务模型。

选取已授权 URL 后只生成 read-only security-scoped bookmark。恢复使用 `.withSecurityScope + .withoutUI`；stale 明确拒绝并要求重新选取，失败不退回无 scope 的普通路径读取。每次成功 start 对应一次 stop。关闭/撤销从能力表移除 grant，revokeAll/shutdown 更新 generation 并 cancel 已登记 coordinator；在途结果在交付前复查，不能在撤销后发布。解析 bookmark 本身也受 revokeAll/shutdown generation 约束。

每个 registry 最多 64 grants / 4 in-flight reads，bookmark 最多 1 MiB、加密 snapshot 最多 32 MiB。这仅限制原生文件资源，不宣称 Rust 常驻模型/KDF/全局排队预算已完成。未来接线必须由 Rust 一并管理文件能力撤销与 Core epoch；单独撤销 URL 能力不会自动锁定此前已发布给 Core 的数据库。

## 文件读取与协调

实际读取处于 `NSFileCoordinator` accessor 内，使用 accessor 提供的 URL。先检查 regular file，避免 Foundation 自己在 FIFO 上阻塞；闭包内用 `O_NOFOLLOW | O_NONBLOCK` 打开并再次确认 regular file，限量读取，对照前后 descriptor metadata、路径身份与完整加密摘要。Observation 只供 Rust 判断外部变更，不在 Swift 建立第二套编辑状态。

真实跨进程测试证明协调 writer 持有期间读者等待，释放后恢复；cancel 一个读者不会取消另一读者，撤销可结束实际协调等待。协调仅约束配合 Foundation 的参与者，不能据此宣称所有 KeePassXC/CLI 或恶意外部写入者会配合；也不能消除类型预检与 Foundation 打开之间的命名空间竞态。保存事务仍依 ADR 007 独立实现和验收。

## 实际证据

- 常规 Foundation 包含 Swift 6 `-warnings-as-errors`，真实 bookmark 解析、跨进程协调/取消、64/4 准入、尺寸、symlink/FIFO 拒绝、scope 成对释放、撤销竞争、相同加密字节的原子替换 observation 变化，以及加密快照经现有 Rust ABI 解锁/分页/锁定/关闭。
- 普通 harness 的权限拒绝与 stale 来自注入 backend，仅证明控制流。
- 另建 ad-hoc 签名 App Sandbox harness，只有 read-only user-selected / app-scope bookmark entitlements。首次启动授权前直接读取合成库失败，经系统 NSOpenPanel 选取后 security-scoped reader 与 Rust 解锁成功；退出后的第二次独立启动，直接读取仍失败，已保存 bookmark 恢复读取和 Rust 解锁成功。样本 SHA-256 未变。
- 证据与命令见 `docs/f2-native-file-access-evidence.json`；源文件只取脚本生成且 SHA-256 固定的合成库，不读取真实密码库。

仍需 Rust StorageProvider/事件接线、read-write 保存授权、真实 OS stale/权限移除、File Provider/网络卷、产品 dirty/恢复流程、资源和安全审计。ad-hoc sandbox 应用不是 F3 Credential Provider，不替代 Developer ID、App Group、Keychain 或签名扩展验收。

Apple API 依据：[scope 生命周期](https://developer.apple.com/documentation/foundation/url/startaccessingsecurityscopedresource())、[bookmark 创建](https://developer.apple.com/documentation/foundation/nsurl/bookmarkdata(options:includingresourcevaluesforkeys:relativeto:))，协调/取消细节同时核对当前 SDK 的 `NSFileCoordinator.h` 合同。

后续更新：只读 Rust StorageProvider 与显式 Native 授权撤销接线已在 ADR 014 的非沙盒合成 harness 中通过；本文实际沙盒证据保持原直接字节解锁范围。
