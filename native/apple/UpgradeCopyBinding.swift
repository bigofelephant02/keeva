import Foundation
import KeepluneNative

private final class UpgradeCopyHandle: @unchecked Sendable {
    let host: UInt64
    let context: UInt64
    init(host: UInt64, context: UInt64) { self.host = host; self.context = context }
    deinit { _ = kl_copy_close(host, context) }
    func scopeFailed() { _ = kl_copy_scope_failed(host, context) }
}

// Native capabilities only. Rust owns candidate, destination binding, lifecycle
// and result state. No plaintext projection or credentials are retained here.
final class NativeUpgradeCopyBinding: @unchecked Sendable {
    private let owner: UpgradeCopyHandle
    private let access: NativeWriteDirectoryAccess
    private let capability: WriteDirectoryCapability
    private let observer: UUID

    private init(owner: UpgradeCopyHandle, access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws {
        self.observer = try access.observeRevocation(capability) { owner.scopeFailed() }
        self.owner = owner; self.access = access; self.capability = capability
    }
    deinit { access.removeRevocationObserver(observer) }

    static func prepare(host: UInt64, source: UInt64, name: String, password: Data?, keyfile: Data?,
                        access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws -> NativeUpgradeCopyBinding {
        guard kl_copy_abi_version() == 1 else { throw NativeCoreFailure(status: UInt32(KL_UNSUPPORTED_FORMAT)) }
        var p = password ?? Data(), k = keyfile ?? Data(), context: UInt64 = 0
        defer { p.resetBytes(in: 0..<p.count); k.resetBytes(in: 0..<k.count) }
        let flags = (password == nil ? 0 : UInt32(KL_CREDENTIAL_PASSWORD)) | (keyfile == nil ? 0 : UInt32(KL_CREDENTIAL_KEY_FILE))
        let nameBytes = Array(name.utf8)
        do {
            let code = try access.withDirectory(capability) { lease in try withLocalDirectoryScope(lease) { scope in
                nameBytes.withUnsafeBufferPointer { name in p.withUnsafeBytes { passwordBytes in k.withUnsafeBytes { keyBytes in
                    kl_copy_prepare(host, source, scope, name.baseAddress, name.count,
                        password == nil ? nil : passwordBytes.bindMemory(to: UInt8.self).baseAddress, passwordBytes.count,
                        keyfile == nil ? nil : keyBytes.bindMemory(to: UInt8.self).baseAddress, keyBytes.count, flags, &context)
                } } }
            } }
            guard code == KL_OK else { throw NativeCoreFailure(status: code) }
            return try Self(owner: UpgradeCopyHandle(host: host, context: context), access: access, capability: capability)
        } catch {
            if context != 0 { _ = kl_copy_close(host, context) }
            throw error
        }
    }
    func state() throws -> UInt32 {
        var phase: UInt32 = 0
        let code = kl_copy_state(owner.host, owner.context, &phase)
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        return phase
    }
    private func operate(access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability, reconcile: Bool) throws {
        let code: UInt32
        do {
            code = try access.withDirectory(capability) { lease in try withLocalDirectoryScope(lease) { scope in
                if reconcile { return kl_copy_reconcile(owner.host, owner.context, scope) }
                return kl_copy_create(owner.host, owner.context, scope)
            } }
        } catch {
            owner.scopeFailed()
            // The outer accessor can fail after publication; preserve an
            // uncertain result instead of exposing its inner Created status.
            throw NativeCoreFailure(status: UInt32(KL_COMMIT_UNCERTAIN))
        }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }
    func create() throws { try operate(access: access, capability: capability, reconcile: false) }
    func reauthorized(access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws -> NativeUpgradeCopyBinding {
        owner.scopeFailed()
        try operate(access: access, capability: capability, reconcile: true)
        return try Self(owner: owner, access: access, capability: capability)
    }
}
