// Legacy C authentication compatibility only; never part of the user application.
import Foundation
import KeepluneNative

extension NativeRecoverySaveAsRequest {
    static func prepare(host: UInt64, source: UInt64?, observation: NativeRecoveryRetirementObservation,
                        password: Data?, keyfile: Data?, recoveryAccess: NativeWriteDirectoryAccess,
                        recovery: WriteDirectoryCapability) throws -> NativeRecoverySaveAsRequest {
        var p = password ?? Data(), k = keyfile ?? Data(), context: UInt64 = 0
        defer { p.resetBytes(in: 0..<p.count); k.resetBytes(in: 0..<k.count) }
        let flags: UInt32 = (password == nil ? 0 : 1) | (keyfile == nil ? 0 : 2)
        let code: UInt32
        do {
            code = try recoveryAccess.withDirectory(recovery) { lease in try withLocalDirectoryScope(lease) { scope in
                observation.withNativeArguments { id, hash in p.withUnsafeBytes { p in k.withUnsafeBytes { k in
                    let passwordBytes = password == nil ? nil : p.bindMemory(to: UInt8.self).baseAddress
                    let keyBytes = keyfile == nil ? nil : k.bindMemory(to: UInt8.self).baseAddress
                    if let source {
                        return kl_save_as_prepare_recovery(host, source, scope, id, hash,
                            passwordBytes, p.count, keyBytes, k.count, flags, &context)
                    }
                    return kl_save_as_prepare_detached_recovery(host, scope, id, hash,
                        passwordBytes, p.count, keyBytes, k.count, flags, &context)
                } } }
            } }
        } catch { if context != 0 { _ = kl_save_as_close(host, context) }; throw error }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        return try adoptOpaque(host: host, context: context)
    }
}

// Legacy C transaction compatibility; excluded from the product target.
extension NativeSaveAsBinding {
    func state() throws -> UInt32 {
        var phase: UInt32 = 0
        let code = kl_save_as_state(owner.host, owner.context, &phase)
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        return phase
    }
    private func operate(access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability, reconcile: Bool) throws {
        let code: UInt32
        do {
            code = try access.withDirectory(capability) { lease in try withLocalDirectoryScope(lease) { scope in
                if reconcile { return kl_save_as_reconcile(owner.host, owner.context, scope) }
                return kl_save_as_create(owner.host, owner.context, scope)
            } }
        } catch {
            owner.scopeFailed()
            // The outer accessor can fail after publication; preserve an
            // uncertain result instead of exposing its inner Created status.
            throw NativeCoreFailure(status: UInt32(KL_COMMIT_UNCERTAIN))
        }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }
    func finish(recoveryAccess: NativeWriteDirectoryAccess, recovery: WriteDirectoryCapability) throws {
        let code: UInt32
        do {
            code = try recoveryAccess.withDirectory(recovery) { lease in try withLocalDirectoryScope(lease) { scope in
                kl_save_as_finish(owner.host, owner.context, scope)
            } }
        } catch {
            // The copy is already verified. Keep this request for retry of its
            // exact archive; do not revoke the destination or assume rollback.
            throw NativeCoreFailure(status: UInt32(KL_COMMIT_UNCERTAIN))
        }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }
    func create() throws { try operate(access: access, capability: capability, reconcile: false) }
    func reauthorized(access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws -> NativeSaveAsBinding {
        owner.scopeFailed()
        try operate(access: access, capability: capability, reconcile: true)
        let replacement = try Self(owner: owner, access: access, capability: capability)
        // A retained old wrapper must not let its retired grant downgrade a
        // result already checked under the replacement grant.
        self.access.removeRevocationObserver(observer)
        return replacement
    }
}

extension NativeRecoverySaveAsRequest {
    func destination(access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability, name: String) throws -> NativeSaveAsBinding {
        let bytes = Array(name.utf8)
        do {
            let code = try access.withDirectory(capability) { lease in try withLocalDirectoryScope(lease) { scope in
                bytes.withUnsafeBufferPointer { kl_save_as_set_destination(owner.host, owner.context, scope, $0.baseAddress, $0.count) }
            } }
            guard code == KL_OK else { throw NativeCoreFailure(status: code) }
            return try NativeSaveAsBinding(owner: owner, access: access, capability: capability)
        } catch { cancel(); throw error }
    }
}
