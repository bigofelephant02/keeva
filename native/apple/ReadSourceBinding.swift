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
        try publish { try access.read(capability) }
    }

    @discardableResult
    func publishInitialSnapshot(_ snapshot: EncryptedFileRead) throws -> UInt64 {
        try publish { snapshot }
    }

    private final class EncryptedRead {
        let read: () throws -> EncryptedFileRead
        var owner: NSData?
        var failure: Error?
        init(_ read: @escaping () throws -> EncryptedFileRead) { self.read = read }
    }

    private func publish(_ read: () throws -> EncryptedFileRead) throws -> UInt64 {
        try withoutActuallyEscaping(read) { read in
            let callback = EncryptedRead(read)
            var version: UInt64 = 0
            let status = withExtendedLifetime(callback) {
                kl_source_refresh(host, source, { context, bytes, length in
                    guard let context, let bytes, let length else { return false }
                    let callback = Unmanaged<EncryptedRead>.fromOpaque(context).takeUnretainedValue()
                    do {
                        let encrypted = try callback.read().bytes as NSData
                        callback.owner = encrypted
                        bytes.pointee = encrypted.bytes.assumingMemoryBound(to: UInt8.self)
                        length.pointee = encrypted.length
                        return true
                    } catch {
                        callback.failure = error
                        return false
                    }
                }, Unmanaged.passUnretained(callback).toOpaque(), &version)
            }
            if let failure = callback.failure { throw failure }
            guard status == KL_OK else { throw NativeCoreFailure(status: status) }
            return version
        }
    }

}

// Rust owns every pending ordinary-unlock token, including read-only/no-grant
// results. Closing this opaque attempt also handles a lost FRB response.
final class NativeUnlockAttemptRegistration: @unchecked Sendable {
    let host: UInt64
    let source: UInt64
    let registration: UInt64
    private let mutex = NSLock()
    private var closed = false
    init(host: UInt64, source: UInt64) throws {
        var registration: UInt64 = 0
        let code = kl_unlock_attempt_register(host, source, &registration)
        guard code == KL_OK, registration != 0 else {
            throw NativeCoreFailure(status: code == KL_OK ? UInt32(KL_INTERNAL) : code)
        }
        self.host = host; self.source = source; self.registration = registration
    }
    func claim(token: KlSessionToken) throws {
        mutex.lock(); let available = !closed; mutex.unlock()
        guard available else { throw FileAccessFailure.revoked }
        let code = kl_unlock_attempt_claim(host, source, registration, token)
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }
    deinit { close() }
    @discardableResult
    func close() -> UInt32 {
        mutex.lock(); defer { mutex.unlock() }
        guard !closed else { return UInt32(KL_INVALID_HANDLE) }
        let status = kl_unlock_attempt_close(host, source, registration)
        closed = kl_scoped_release_status(status) == KL_OK
        return status
    }
}
