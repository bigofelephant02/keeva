import Foundation
import KeepluneNative

// Owns only the platform directory selection generation. Rust owns the backup
// namespace, list/verification tickets, authentication and restore rules.
private final class NativeBackupReadScopeProvider: @unchecked Sendable {
    let locationGeneration: UInt64
    init(_ generation: UInt64) { locationGeneration = generation }
    func descriptor() -> KlBackupReadScopePort {
        KlBackupReadScopePort(abi_version: 1, reserved: 0,
            context: Unmanaged.passUnretained(self).toOpaque(),
            retain: { raw in _ = Unmanaged<NativeBackupReadScopeProvider>.fromOpaque(raw!).retain() },
            release: { raw in Unmanaged<NativeBackupReadScopeProvider>.fromOpaque(raw!).release() },
            with_scope: { raw, action, context in
                guard let raw, let action else { return UInt32(KL_INVALID_ARGUMENT) }
                let provider = Unmanaged<NativeBackupReadScopeProvider>.fromOpaque(raw).takeUnretainedValue()
                do {
                    return try NativeBackupDirectory.withSelectedDirectory(expectedGeneration: provider.locationGeneration) { access, capability in
                        try access.withDirectory(capability) { lease in
                            try withLocalDirectoryScope(lease) { scope in
                                _ = action(context, scope)
                                return UInt32(KL_OK)
                            }
                        }
                    }
                } catch { return UInt32(KL_STALE_EPOCH) }
            })
    }
}

final class NativeBackupReadScopeRegistration: @unchecked Sendable {
    let host: UInt64
    let source: UInt64
    let sourceEpoch: UInt64
    let registration: UInt64
    let locationGeneration: UInt64
    private let mutex = NSLock()
    private var closed = false
    init(host: UInt64, source: UInt64, session: KlSessionToken?, sourceID: Data) throws {
        guard sourceID.count == 32 else { throw NativeCoreFailure(status: UInt32(KL_INVALID_ARGUMENT)) }
        let generation = NativeBackupDirectory.currentGeneration
        let provider = NativeBackupReadScopeProvider(generation)
        var identity = KlBackupReadIdentity(registration: 0, source_epoch: 0)
        let code = sourceID.withUnsafeBytes { bytes in
            kl_backup_read_scope_register(host, source, session ?? KlSessionToken(handle: 0, epoch: 0),
                bytes.bindMemory(to: UInt8.self).baseAddress, provider.descriptor(), &identity)
        }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        self.host = host; self.source = source; self.sourceEpoch = identity.source_epoch
        self.registration = identity.registration; self.locationGeneration = generation
    }
    deinit { close() }
    func close() {
        mutex.lock()
        guard !closed else { mutex.unlock(); return }
        closed = true
        mutex.unlock()
        _ = kl_backup_read_scope_unregister(host, registration)
    }
    var transport: [String: Any] {
        ["host": host, "source": source, "sourceEpoch": sourceEpoch, "registration": registration]
    }
}
