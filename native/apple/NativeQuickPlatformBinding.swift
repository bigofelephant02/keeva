import Foundation
import KeepluneNative

protocol NativeQuickUnlockPlatformAccess: Sendable {
    func biometricAuthenticationAvailable() -> Bool
    func attach(host: UInt64, source: UInt64, identity: Data, workspace: NativeRecoveryWorkspace) throws
}

// Platform capabilities only, before primary authentication. Rust owns source
// configuration, credential provenance, enrollment and all lifecycle rules.
struct NativeQuickPlatformBinding: NativeQuickUnlockPlatformAccess {
    func biometricAuthenticationAvailable() -> Bool { NativeBiometricCapability.available() }

    func attach(host: UInt64, source: UInt64, identity: Data,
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
            // Explicit noncapturing adapters avoid duplicate @_cdecl thunks in Debug.
            var callbacks = KlProtectedKeychainCallbacks(version: 1, reserved: 0, context: context,
                retain: { klSwiftBiometricProviderRetain($0) }, release: { klSwiftBiometricProviderRelease($0) },
                operation_create: { klSwiftBiometricOperationCreate($0) },
                operation_cancel: { klSwiftBiometricOperationCancel($0, $1) },
                operation_release: { klSwiftBiometricOperationRelease($0, $1) },
                add: { klSwiftBiometricAdd($0, $1, $2, $3, $4, $5, $6, $7) }, read: { klSwiftBiometricRead($0, $1, $2, $3, $4, $5, $6, $7) },
                delete_owned: { klSwiftBiometricDelete($0, $1, $2, $3, $4) })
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
