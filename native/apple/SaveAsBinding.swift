import Foundation
import KeepluneNative

final class SaveAsHandle: @unchecked Sendable {
    let host: UInt64
    let context: UInt64
    init(host: UInt64, context: UInt64) { self.host = host; self.context = context }
    deinit { _ = kl_save_as_close(host, context) }
    func scopeFailed() { _ = kl_save_as_scope_failed(host, context) }
}

// Native capabilities only. Rust owns candidate, destination binding, lifecycle
// and result state. No plaintext projection or credentials are retained here.
final class NativeSaveAsBinding: @unchecked Sendable {
    let owner: SaveAsHandle
    let access: NativeWriteDirectoryAccess
    let capability: WriteDirectoryCapability
    let observer: UUID

    init(owner: SaveAsHandle, access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws {
        self.observer = try access.observeRevocation(capability) { owner.scopeFailed() }
        self.owner = owner; self.access = access; self.capability = capability
    }
    deinit { access.removeRevocationObserver(observer) }

    // Opaque resource adoption only; typed Rust prepares and confirms the plan.
    static func adoptOpaque(host: UInt64, context: UInt64, access: NativeWriteDirectoryAccess,
                            capability: WriteDirectoryCapability) throws -> NativeSaveAsBinding {
        guard host != 0, context != 0 else { throw NativeCoreFailure(status: UInt32(KL_INVALID_ARGUMENT)) }
        return try Self(owner: SaveAsHandle(host: host, context: context), access: access, capability: capability)
    }
    var opaqueContext: UInt64 { owner.context }
    func replacingPlatformGrant(access: NativeWriteDirectoryAccess,
                                capability: WriteDirectoryCapability) throws -> NativeSaveAsBinding {
        let replacement = try Self(owner: owner, access: access, capability: capability)
        self.access.removeRevocationObserver(observer)
        return replacement
    }

    func cancel() { _ = kl_save_as_close(owner.host, owner.context) }

}

// Authentication ends before the destination chooser. Only Rust ciphertext and
// lifecycle authority remain; no decrypted session, credentials or file locator.
final class NativeRecoverySaveAsRequest: @unchecked Sendable {
    let owner: SaveAsHandle
    private init(owner: SaveAsHandle) { self.owner = owner }
    static func adoptOpaque(host: UInt64, context: UInt64) throws -> NativeRecoverySaveAsRequest {
        guard host != 0, context != 0 else { throw NativeCoreFailure(status: UInt32(KL_INVALID_ARGUMENT)) }
        return Self(owner: SaveAsHandle(host: host, context: context))
    }
    var opaqueContext: UInt64 { owner.context }
    func cancel() { _ = kl_save_as_close(owner.host, owner.context) }
    func adoptingPlatformGrant(access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws -> NativeSaveAsBinding {
        try NativeSaveAsBinding(owner: owner, access: access, capability: capability)
    }

}
