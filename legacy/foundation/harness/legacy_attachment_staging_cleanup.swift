// Internal C lifecycle coverage only; not compiled into the user application.
import Foundation
import KeepluneNative

extension NativeLocalWriteBinding {
    func discardStagedAttachments() throws {
        let identity = try prepareSaveScopePort().scopeIdentity
        let status = kl_local_discard_all_staged_attachments(identity.host, identity.writer,
            identity.handle, identity.epoch, identity.registration)
        guard status == KL_OK else { throw NativeCoreFailure(status: status) }
    }
}
