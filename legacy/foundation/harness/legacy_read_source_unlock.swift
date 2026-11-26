import Foundation
import KeepluneNative

// Internal compatibility verification only; product unlock uses typed FRB.
extension NativeReadSourceBinding {
    func unlock(password: Data?, keyfile: Data? = nil) throws -> KlSessionToken {
        let passwordBytes = password ?? Data(), keyfileBytes = keyfile ?? Data()
        let flags: UInt32 = (password == nil ? 0 : UInt32(KL_CREDENTIAL_PASSWORD)) |
                           (keyfile == nil ? 0 : UInt32(KL_CREDENTIAL_KEY_FILE))
        var token = KlSessionToken(handle: 0, epoch: 0)
        let status = passwordBytes.withUnsafeBytes { p in
            keyfileBytes.withUnsafeBytes { k in
                kl_source_unlock(host, source,
                    password == nil ? nil : p.bindMemory(to: UInt8.self).baseAddress, passwordBytes.count,
                    keyfile == nil ? nil : k.bindMemory(to: UInt8.self).baseAddress, keyfileBytes.count, flags, &token)
            }
        }
        guard status == KL_OK else { throw NativeCoreFailure(status: status) }
        return token
    }
}
