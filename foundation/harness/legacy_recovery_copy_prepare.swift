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
