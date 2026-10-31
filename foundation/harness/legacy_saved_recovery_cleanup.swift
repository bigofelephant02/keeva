import Foundation
import KeepluneNative

// Historical C ABI verification only. This file is never a Runner source.
// Product cleanup uses the typed Rust source-retirement ticket instead.
extension NativeLocalWriteBinding {
    static func retireSavedRecovery(_ observation: NativeRecoveryRetirementObservation, expectedHash: Data,
                                    name: String, reads: NativeFileAccess, read: FileCapability,
                                    writes: NativeWriteDirectoryAccess, vault: WriteDirectoryCapability,
                                    recoveryAccess: NativeWriteDirectoryAccess, recovery: WriteDirectoryCapability) throws {
        let before = try reads.read(read)
        guard before.observation.sha256 == expectedHash else { throw NativeCoreFailure(status: UInt32(KL_CONFLICT)) }
        let (sourceID, fingerprint) = observation.withNativeArguments { id, hash in
            (Data(bytes: id!, count: 32), Data(bytes: hash!, count: 32))
        }
        let current = try savedRecoveryObservation(sourceID: sourceID, observed: before.bytes,
            access: recoveryAccess, capability: recovery)
        let matches = current.withNativeArguments { _, hash in Data(bytes: hash!, count: 32) == fingerprint }
        guard matches else { throw NativeCoreFailure(status: UInt32(KL_CONFLICT)) }
        let code = try writes.withDirectory(vault) { lease in try withLocalDirectoryScope(lease) { scope in
            let bytes = Array(name.utf8)
            return bytes.withUnsafeBufferPointer { kl_local_file_recover(scope, $0.baseAddress, $0.count) }
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        guard try reads.read(read).bytes == before.bytes else { throw NativeCoreFailure(status: UInt32(KL_CONFLICT)) }
        try retireRecovery(observation, access: recoveryAccess, capability: recovery)
        guard try reads.read(read).bytes == before.bytes else { throw NativeCoreFailure(status: UInt32(KL_CONFLICT)) }
    }
}
