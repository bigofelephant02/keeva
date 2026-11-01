import Foundation
import KeepluneNative

// Platform capabilities only, before primary authentication. Rust owns source
// configuration, credential provenance, enrollment and all lifecycle rules.
enum NativeQuickPlatformBinding {
    static func attach(host: UInt64, source: UInt64, identity: Data,
                       workspace: NativeRecoveryWorkspace) throws {
        guard identity.count == 32 else { throw FileAccessFailure.invalidGrant }
        do {
            try workspace.withQuickUnlockDirectories { journal, configuration in
                let status = identity.withUnsafeBytes { bytes in
                    kl_quick_source_attach(host, source, bytes.bindMemory(to: UInt8.self).baseAddress,
                                           journal, configuration)
                }
                guard status == KL_OK else { throw NativeCoreFailure(status: status) }
            }
            let context = klSwiftBiometricProviderCreate()
            // Register takes its own +1; no OS item operation occurs here.
            defer { klSwiftBiometricProviderRelease(context) }
            var callbacks = KlProtectedKeychainCallbacks(version: 1, reserved: 0, context: context,
                retain: klSwiftBiometricProviderRetain, release: klSwiftBiometricProviderRelease,
                operation_create: klSwiftBiometricOperationCreate,
                operation_cancel: klSwiftBiometricOperationCancel,
                operation_release: klSwiftBiometricOperationRelease,
                add: klSwiftBiometricAdd, read: klSwiftBiometricRead,
                delete_owned: klSwiftBiometricDelete)
            let status = kl_quick_platform_register(host, source, &callbacks)
            guard status == KL_OK else { throw NativeCoreFailure(status: status) }
        } catch {
            // Only drop any platform registration; never alter persistent
            // configuration or infer whether enrollment succeeded. The source
            // owns its Core attachment until normal source reset/revocation.
            _ = kl_quick_platform_unregister(host, source)
            throw error
        }
    }
}
