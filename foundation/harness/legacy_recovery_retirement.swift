import Foundation
import KeepluneNative

// Internal compatibility harness only. Product recovery observations and
// confirmed retirement use the typed Rust discard contract.
struct NativeRecoveryRetirementObservation: Sendable {
    let sourceID: Data
    let fingerprint: Data
    func withNativeArguments<T>(_ action: (UnsafePointer<UInt8>?, UnsafePointer<UInt8>?) throws -> T) rethrows -> T {
        try sourceID.withUnsafeBytes { id in try fingerprint.withUnsafeBytes { hash in
            try action(id.bindMemory(to: UInt8.self).baseAddress, hash.bindMemory(to: UInt8.self).baseAddress)
        } }
    }
}

extension NativeLocalWriteBinding {
    static func observeRecoveryForRetirement(sourceID: Data, access: NativeWriteDirectoryAccess,
                                              capability: WriteDirectoryCapability) throws -> NativeRecoveryRetirementObservation {
        guard sourceID.count == 32 else { throw NativeCoreFailure(status: UInt32(KL_INVALID_ARGUMENT)) }
        var fingerprint = [UInt8](repeating: 0, count: 32)
        let code = try access.withDirectory(capability) { lease in try withLocalDirectoryScope(lease) { scope in
            sourceID.withUnsafeBytes { id in fingerprint.withUnsafeMutableBufferPointer { out in
                kl_local_recovery_observe(scope, id.bindMemory(to: UInt8.self).baseAddress, out.baseAddress)
            } }
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        return NativeRecoveryRetirementObservation(sourceID: sourceID, fingerprint: Data(fingerprint))
    }
    // UI must first revoke/lock its editing session and require an explicit
    // discard choice. Encrypted archives are retained, never permanently purged.
    static func retireRecovery(_ observation: NativeRecoveryRetirementObservation,
                               access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws {
        var attempted = false, code = UInt32(KL_STORAGE_UNAVAILABLE)
        do {
            try access.withDirectory(capability) { lease in try withLocalDirectoryScope(lease) { scope in
                attempted = true
                code = observation.sourceID.withUnsafeBytes { id in observation.fingerprint.withUnsafeBytes { hash in
                    kl_local_recovery_retire(scope, id.bindMemory(to: UInt8.self).baseAddress, hash.bindMemory(to: UInt8.self).baseAddress)
                } }
            } }
            guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        } catch {
            if attempted && (code == KL_OK || code == KL_COMMIT_UNCERTAIN) {
                throw NativeCoreFailure(status: UInt32(KL_COMMIT_UNCERTAIN))
            }
            throw error
        }
    }
}
