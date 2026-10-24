import Foundation
import KeepluneNative

private final class SaveAsHandle: @unchecked Sendable {
    let host: UInt64
    let context: UInt64
    init(host: UInt64, context: UInt64) { self.host = host; self.context = context }
    deinit { _ = kl_save_as_close(host, context) }
    func scopeFailed() { _ = kl_save_as_scope_failed(host, context) }
}

// Native capabilities only. Rust owns candidate, destination binding, lifecycle
// and result state. No plaintext projection or credentials are retained here.
final class NativeSaveAsBinding: @unchecked Sendable {
    private let owner: SaveAsHandle
    private let access: NativeWriteDirectoryAccess
    private let capability: WriteDirectoryCapability
    private let observer: UUID

    private init(owner: SaveAsHandle, access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws {
        self.observer = try access.observeRevocation(capability) { owner.scopeFailed() }
        self.owner = owner; self.access = access; self.capability = capability
    }
    deinit { access.removeRevocationObserver(observer) }

    static func prepare(host: UInt64, token: KlSessionToken, revision: UInt64,
                        access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability, name: String) throws -> NativeSaveAsBinding {
        let name = Array(name.utf8); var context: UInt64 = 0
        let code: UInt32
        do {
            code = try access.withDirectory(capability) { lease in try withLocalDirectoryScope(lease) { scope in
            name.withUnsafeBufferPointer { name in kl_save_as_prepare(host, token, revision, scope, name.baseAddress, name.count, &context) }
        } }
        } catch {
            if context != 0 { _ = kl_save_as_close(host, context) }
            throw error
        }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        return try Self(owner: SaveAsHandle(host: host, context: context), access: access, capability: capability)
    }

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
    func cancel() { _ = kl_save_as_close(owner.host, owner.context) }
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
