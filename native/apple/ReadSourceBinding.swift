import Foundation
import KeepluneNative

// Safe, numeric Core errors only; never attach credentials, URLs or projections.
struct NativeCoreFailure: Error, Equatable { let status: UInt32 }

// This object binds a platform IO capability to a Rust-owned source. It owns no
// vault/session model. Drop revokes the source; the host must outlive active calls.
final class NativeReadSourceBinding: @unchecked Sendable {
    let host: UInt64
    let source: UInt64
    private let access: NativeFileAccess
    private let capability: FileCapability
    private let observer: UUID

    init(host: UInt64, access: NativeFileAccess, capability: FileCapability) throws {
        var source: UInt64 = 0
        let status = kl_source_create(host, &source)
        guard status == KL_OK else { throw NativeCoreFailure(status: status) }
        let sourceHandle = source
        do {
            let observer = try access.observeRevocation(capability) { _ = kl_source_revoke(host, sourceHandle) }
            self.host = host; self.source = source; self.access = access
            self.capability = capability; self.observer = observer
        } catch {
            _ = kl_source_revoke(host, source)
            throw error
        }
    }

    deinit {
        access.removeRevocationObserver(observer)
        _ = kl_source_revoke(host, source)
    }

    @discardableResult
    func refresh() throws -> UInt64 {
        var ticket = KlSourceReadTicket(source: 0, request: 0)
        let status = kl_source_read_begin(host, source, &ticket)
        guard status == KL_OK else { throw NativeCoreFailure(status: status) }
        defer { _ = kl_source_read_cancel(host, ticket) }
        let snapshot = try access.read(capability)
        var version: UInt64 = 0
        let published = snapshot.bytes.withUnsafeBytes {
            kl_source_read_publish(host, ticket, $0.bindMemory(to: UInt8.self).baseAddress, snapshot.bytes.count, &version)
        }
        guard published == KL_OK else { throw NativeCoreFailure(status: published) }
        return version
    }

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
