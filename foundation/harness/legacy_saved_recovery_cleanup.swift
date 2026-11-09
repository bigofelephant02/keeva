import Foundation
import KeepluneNative

// Historical C ABI verification only. This file is never a Runner source.
// Product cleanup uses the typed Rust source-retirement ticket instead.
// Exact encrypted observation returned by Rust. Keep identity/fingerprint out of
// Dart and keep observation metadata in the harness.
struct NativeRecoveryObservation: Sendable {
    let disposition: UInt32
    fileprivate let fingerprint: Data
}

extension NativeLocalWriteBinding {
    static func inspectRecovery(sourceID: Data, observed: Data,
                                access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws -> NativeRecoveryObservation {
        guard sourceID.count == 32, observed.count <= NativeFileAccess.maxSnapshotBytes else {
            throw NativeCoreFailure(status: UInt32(KL_INVALID_ARGUMENT))
        }
        var info = KlLocalRecoveryInfo()
        let code = try access.withDirectory(capability) { lease in try withLocalDirectoryScope(lease) { scope in
            sourceID.withUnsafeBytes { identity in observed.withUnsafeBytes { original in
                kl_local_recovery_inspect(scope, identity.bindMemory(to: UInt8.self).baseAddress,
                    original.bindMemory(to: UInt8.self).baseAddress, original.count, &info)
            } }
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        guard info.disposition <= 3, info.reserved == 0 else { throw NativeCoreFailure(status: UInt32(KL_INTERNAL)) }
        let fingerprint = withUnsafeBytes(of: info.fingerprint) { Data($0) }
        return NativeRecoveryObservation(disposition: info.disposition, fingerprint: fingerprint)
    }
    static func savedRecoveryObservation(sourceID: Data, observed: Data,
                                         access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws -> NativeRecoveryRetirementObservation {
        let info = try inspectRecovery(sourceID: sourceID, observed: observed, access: access, capability: capability)
        guard info.disposition == 2 else { throw NativeCoreFailure(status: UInt32(KL_CONFLICT)) }
        let observation = try observeRecoveryForRetirement(sourceID: sourceID, access: access, capability: capability)
        let same = observation.withNativeArguments { _, fingerprint in Data(bytes: fingerprint!, count: 32) == info.fingerprint }
        guard same else { throw NativeCoreFailure(status: UInt32(KL_CONFLICT)) }
        return observation
    }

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
