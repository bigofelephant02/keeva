import Foundation
import KeepluneNative

private enum EpochFailure: Error { case failed }
// The callback stays on the calling thread. A separate lifecycle actor only
// changes Core after the callback signals that authenticated restore is in flight.
private final class EpochActor: @unchecked Sendable {
    let inner: KlLocalScope
    let host: UInt64, context: UInt64, authority: UInt64
    let action: String
    private let entered = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
    private let finished = DispatchGroup(), mutex = NSLock()
    private var paused = false, timedOut = false, status = UInt32(KL_INVALID_ARGUMENT)
    init(inner: KlLocalScope, host: UInt64, context: UInt64, authority: UInt64, action: String) {
        self.inner = inner; self.host = host; self.context = context; self.authority = authority; self.action = action
    }
    func start() {
        finished.enter()
        DispatchQueue.global().async { [self] in
            defer { finished.leave() }
            guard entered.wait(timeout: .now() + 10) == .success else { return }
            let code: UInt32
            switch action {
            case "inflight-lock": code = kl_host_lock_sessions(host)
            case "inflight-shutdown": code = kl_host_destroy(host)
            default: code = kl_local_revoke(host, context, authority)
            }
            mutex.lock(); status = code; mutex.unlock()
            resume.signal()
        }
    }
    func check() -> UInt32 {
        mutex.lock(); let first = !paused; paused = true; mutex.unlock()
        if first {
            entered.signal()
            if resume.wait(timeout: .now() + 10) != .success {
                mutex.lock(); timedOut = true; mutex.unlock()
                return UInt32(KL_STALE_EPOCH)
            }
        }
        return inner.callbacks.check?(inner.callbacks.context) ?? UInt32(KL_INVALID_ARGUMENT)
    }
    func finish() throws {
        guard finished.wait(timeout: .now() + 10) == .success else { throw EpochFailure.failed }
        mutex.lock(); defer { mutex.unlock() }
        guard paused, !timedOut, status == KL_OK else { throw EpochFailure.failed }
    }
    var scope: KlLocalScope {
        KlLocalScope(descriptor: inner.descriptor, reserved: 0, callbacks: KlLocalCallbacks(
            context: Unmanaged.passUnretained(self).toOpaque(), check: { raw in
                Unmanaged<EpochActor>.fromOpaque(raw!).takeUnretainedValue().check()
            }, publish: { raw, action, context in
                let owner = Unmanaged<EpochActor>.fromOpaque(raw!).takeUnretainedValue()
                return owner.inner.callbacks.publish?(owner.inner.callbacks.context, action, context) ?? UInt32(KL_INVALID_ARGUMENT)
            }, io_denied: { raw in
                let owner = Unmanaged<EpochActor>.fromOpaque(raw!).takeUnretainedValue()
                owner.inner.callbacks.io_denied?(owner.inner.callbacks.context)
            }))
    }
}

func restoreEpochProbe(host: UInt64, token: KlSessionToken, sourceID: Data,
    vaultAccess: NativeWriteDirectoryAccess, vault: WriteDirectoryCapability,
    recoveryAccess: NativeWriteDirectoryAccess, recovery: WriteDirectoryCapability,
    backupAccess: NativeWriteDirectoryAccess, backup: WriteDirectoryCapability,
    root: String, vaultID: String, name: String, password: Data, action: String, scoped: Bool) throws -> UInt32 {
    var context: UInt64 = 0, authority: UInt64 = 0
    let filename = Array("rust.kdbx".utf8)
    let bind = try vaultAccess.withDirectory(vault) { v in try recoveryAccess.withDirectory(recovery) { r in
        try withLocalDirectoryScope(v) { vs in try withLocalDirectoryScope(r) { rs in
            filename.withUnsafeBufferPointer { filename in sourceID.withUnsafeBytes { identity in
                kl_local_bind(host, token, vs, rs, filename.baseAddress, filename.count,
                    identity.bindMemory(to: UInt8.self).baseAddress, &context, &authority)
            } }
        } }
    } }
    guard bind == KL_OK else { throw EpochFailure.failed }
    defer { _ = kl_local_close(host, context) }
    let rootBytes = Array(root.utf8), vaultBytes = Array(vaultID.utf8), nameBytes = Array(name.utf8)
    func invoke(_ scope: KlLocalScope, _ backups: KlLocalScope, _ recovery: KlLocalScope) throws -> UInt32 {
        let legacy = rootBytes.withUnsafeBufferPointer { path in vaultBytes.withUnsafeBufferPointer { id in
            nameBytes.withUnsafeBufferPointer { name in password.withUnsafeBytes { secret in
                kl_local_restore_backup(host, context, scope, path.baseAddress, path.count,
                    id.baseAddress, id.count, 12, name.baseAddress, name.count,
                    secret.bindMemory(to: UInt8.self).baseAddress, secret.count)
            } }
        } }
        let legacyScoped = vaultBytes.withUnsafeBufferPointer { id in nameBytes.withUnsafeBufferPointer { name in
            password.withUnsafeBytes { secret in
                kl_local_restore_backup_scope(host, context, scope, backups,
                    id.baseAddress, id.count, 12, name.baseAddress, name.count,
                    secret.bindMemory(to: UInt8.self).baseAddress, secret.count)
            }
        } }
        guard legacy == KL_RECOVERY_REQUIRED, legacyScoped == KL_RECOVERY_REQUIRED else { throw EpochFailure.failed }
        let actor = EpochActor(inner: scope, host: host, context: context, authority: authority, action: action)
        actor.start()
        defer { withExtendedLifetime(actor) {} }
        let code = rootBytes.withUnsafeBufferPointer { _ in vaultBytes.withUnsafeBufferPointer { identity in
            nameBytes.withUnsafeBufferPointer { entry in password.withUnsafeBytes { secret in
                return kl_local_restore_backup_recovery(host, context, actor.scope, backups, recovery,
                    identity.baseAddress, identity.count, 12, entry.baseAddress, entry.count,
                    secret.bindMemory(to: UInt8.self).baseAddress, secret.count)
            } }
        } }
        try actor.finish()
        return code
    }
    // Both transports now require the recovery grant. Their difference is the
    // private root convenience wrapper versus an explicitly selected grant.
    let _ = scoped
    return try vaultAccess.withDirectory(vault) { v in try withLocalDirectoryScope(v) { vs in
        try backupAccess.withDirectory(backup) { b in try withLocalDirectoryScope(b) { bs in
            try recoveryAccess.withDirectory(recovery) { r in try withLocalDirectoryScope(r) { rs in
                try invoke(vs, bs, rs)
            } }
        } }
    } }
}
