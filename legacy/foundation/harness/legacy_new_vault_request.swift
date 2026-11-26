// Internal legacy creation compatibility harness; excluded from the product.
import Foundation
import KeepluneNative

// One-use cancellation identity, captured on the caller before queue dispatch.
// Does not hold a password, keyfile, model, descriptor, path or UI projection.
final class NativeNewVaultRequest: @unchecked Sendable {
    private let host: UInt64
    private let request: UInt64
    init(host: UInt64) throws {
        var request: UInt64 = 0
        let code = kl_local_new_begin(host, &request)
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        self.host = host; self.request = request
    }
    deinit { _ = kl_local_new_close(host, request) }
    func cancel() { _ = kl_local_new_cancel(host, request) }
    func create(name: String, title: String, password: Data?, keyfile: Data?, access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws {
        var p = password ?? Data(), k = keyfile ?? Data()
        defer { p.resetBytes(in: 0..<p.count); k.resetBytes(in: 0..<k.count) }
        let filename = Array(name.utf8), label = Array(title.utf8)
        let flags = (password == nil ? 0 : UInt32(KL_CREDENTIAL_PASSWORD)) | (keyfile == nil ? 0 : UInt32(KL_CREDENTIAL_KEY_FILE))
        let observer = try access.observeRevocation(capability) { [self] in cancel() }
        defer { access.removeRevocationObserver(observer) }
        let code: UInt32
        do {
            code = try access.withDirectory(capability) { lease in try withLocalDirectoryScope(lease) { scope in
                filename.withUnsafeBufferPointer { name in label.withUnsafeBufferPointer { title in p.withUnsafeBytes { password in k.withUnsafeBytes { key in
                    kl_local_new_create(host, request, scope, name.baseAddress, name.count, title.baseAddress, title.count,
                        flags & UInt32(KL_CREDENTIAL_PASSWORD) == 0 ? nil : password.bindMemory(to: UInt8.self).baseAddress, password.count,
                        flags & UInt32(KL_CREDENTIAL_KEY_FILE) == 0 ? nil : key.bindMemory(to: UInt8.self).baseAddress, key.count, flags)
                } } } }
            } }
        } catch {
            cancel()
            throw NativeCoreFailure(status: UInt32(KL_COMMIT_UNCERTAIN))
        }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }
}
