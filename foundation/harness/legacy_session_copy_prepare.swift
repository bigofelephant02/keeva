// Internal compatibility coverage only; not compiled into the user application.
import Foundation
import KeepluneNative

extension NativeSaveAsBinding {
    static func prepare(host: UInt64, token: KlSessionToken, revision: UInt64,
                        access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability, name: String) throws -> NativeSaveAsBinding {
        let name = Array(name.utf8); var context: UInt64 = 0
        let code: UInt32
        do {
            code = try access.withDirectory(capability) { lease in try withLocalDirectoryScope(lease) { scope in
            name.withUnsafeBufferPointer { name in
                return kl_save_as_prepare(host, token, revision, scope, name.baseAddress, name.count, &context)
            }
        } }
        } catch {
            if context != 0 { _ = kl_save_as_close(host, context) }
            throw error
        }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        return try adoptOpaque(host: host, context: context, access: access, capability: capability)
    }

}
