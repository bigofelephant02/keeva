import Foundation
import KeepluneNative

// Historical C-ABI checks only. Never compiled into Runner.
extension NativeLocalWriteBinding {
    func reconcile(using access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws {
        let identity = transportIdentity
        let code = try access.withDirectory(capability) { lease in try withLocalDirectoryScope(lease) { scope in
            kl_local_reconcile(identity.host, identity.writer, scope)
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }
    func reauthorized(vaultAccess: NativeWriteDirectoryAccess, vault: WriteDirectoryCapability,
                      recoveryAccess: NativeWriteDirectoryAccess, recovery: WriteDirectoryCapability) throws -> NativeLocalWriteBinding {
        let identity = transportIdentity
        let revoked = kl_local_revoke(identity.host, identity.writer, try state().authority)
        guard revoked == KL_OK else { throw NativeCoreFailure(status: revoked) }
        try reconcile(using: vaultAccess, capability: vault)
        var authority: UInt64 = 0
        let code = try vaultAccess.withDirectory(vault) { lease in try withLocalDirectoryScope(lease) { scope in
            kl_local_reauthorize(identity.host, identity.writer, scope, &authority)
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        return try Self.adoptEditing(host: identity.host, token: KlSessionToken(handle: identity.handle, epoch: identity.epoch),
            context: identity.writer, authority: authority, previous: self,
            vaultAccess: vaultAccess, vault: vault, recoveryAccess: recoveryAccess, recovery: recovery)
    }
}
