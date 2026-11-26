# Apple 平台能力

本目录实现依赖 Apple 操作系统的原子能力，业务职责遵循 [第一原则](../../../docs/dev/architecture.md)。Flutter 承载产品内容与交互，Rust 决定业务规则、状态与保存结果。Swift 适配器持有系统句柄、访问凭据和资源生命周期，通过类型化能力与回执交接。

## 模块定位

| 文件 | 平台能力 |
| --- | --- |
| [FileAccess.swift](FileAccess.swift)、[WriteDirectoryAccess.swift](WriteDirectoryAccess.swift) | 文件访问引用、安全作用域、文件协调和读写资源借用 |
| [ReadSourceBinding.swift](ReadSourceBinding.swift)、[LocalWriteBinding.swift](LocalWriteBinding.swift) | Rust 与原生文件能力的桥接 |
| [NativeDestinationPanel.swift](NativeDestinationPanel.swift)、[NewVaultBinding.swift](NewVaultBinding.swift) | 系统目标选择和新建目标能力交接 |
| [RecoveryWorkspace.swift](RecoveryWorkspace.swift)、[RecoveryReadScopeBinding.swift](RecoveryReadScopeBinding.swift)、[RestoreScopeBinding.swift](RestoreScopeBinding.swift) | 恢复工作区与对应文件作用域 |
| [OutputScopeBinding.swift](OutputScopeBinding.swift) | 输出目标的文件作用域 |
| [ProtectedClipboard.swift](ProtectedClipboard.swift) | 系统剪贴板读写、所有权检查与清理执行 |
| [SystemLockEvents.swift](SystemLockEvents.swift)、[SecureInputLifecycle.swift](SecureInputLifecycle.swift) | 系统事件及安全输入资源生命周期 |
| [BiometricKeyStore.swift](BiometricKeyStore.swift)、[BiometricKeyStoreBridge.swift](BiometricKeyStoreBridge.swift) | 系统生物识别与安全凭据存取 |
| [NativeQuickPlatformBinding.swift](NativeQuickPlatformBinding.swift) | 受保护钥匙串存取 |
| [AppPreferences.swift](AppPreferences.swift)、[EntryMetadataStore.swift](EntryMetadataStore.swift) | 向原生层传递外观等偏好，读取待迁入 Rust 的旧偏好 |
| [WebsiteLink.swift](WebsiteLink.swift) | 用系统浏览器打开网址 |

产品实际装配还涉及 [macOS Runner](../../apps/desktop/macos/Runner) 和 [Flutter 平台装配](../../apps/desktop/lib/platform/composition.dart)。文件存在不代表已经进入产品调用链；旧实现也不能成为新功能复制业务规则的依据。

## 接入约束

- 业务准入、写入规则、事务、恢复和结果解释由 Rust 决定，平台不能建立业务状态副本或安排另一套产品流程。
- 借用资源按作用域释放。锁定、关闭或换源后，在途操作继续遵守 Rust 的 epoch/generation 撤销；不能发布迟到成功。
- 平台返回观察、能力或执行结果。真实文件发布与私有缓存写入必须区分，不能把写入缓存视为密码库保存成功。
- 不把系统文件授权问题扩展为反复要求用户选目录的流程；缺失能力明确失败，不伪造成功或绕过授权。
- 日志不记录密码、字段值、明文模型、书签原文或访问令牌。

平台实现按 Rust 应用层定义的能力接口提供系统原子操作。具体接口以当前源码为准，用户可见行为见 [产品清单](../../../docs/dev/product.md)，跨层职责见 [第一原则](../../../docs/dev/architecture.md)。

## 验证范围

原生 harness、合成库和独立客户端报告分别证明其覆盖的条件。系统沙盒、文件提供方、真实锁屏/休眠及签名配置需要对应证据，不能由构建或注入故障测试推断通过。运行验证遵循 [AGENTS.md](../../../AGENTS.md) 与用户当前授权；本说明不维护构建号、完成比例或迁移进度。
