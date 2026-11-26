import Foundation
import Darwin
import CryptoKit

// Native file capabilities only. No vault/session/editing state lives here.
enum FileAccessFailure: Error, Equatable {
    case invalidGrant, staleBookmark, permissionDenied, revoked, resourceLimit
    case notFound, conflict, unavailable

    // Classify only known Foundation/POSIX failures; never retain/log userInfo.
    // Bound traversal because underlying NSError chains need not be acyclic.
    static func coordination(_ error: NSError) -> Self {
        var current = error
        for _ in 0..<8 {
            if current.domain == NSPOSIXErrorDomain {
                if current.code == Int(EACCES) || current.code == Int(EPERM) || current.code == Int(EROFS) {
                    return .permissionDenied
                }
            }
            if current.domain == NSCocoaErrorDomain &&
                (current.code == NSFileReadNoPermissionError || current.code == NSFileWriteNoPermissionError) {
                return .permissionDenied
            }
            guard let next = current.userInfo[NSUnderlyingErrorKey] as? NSError else { break }
            current = next
        }
        return .unavailable
    }
}

struct FileCapability: Hashable, Sendable {
    fileprivate let id: UUID
    fileprivate let generation: UInt64
}

struct FileObservation: Equatable, Sendable {
    let device: UInt64
    let inode: UInt64
    let size: Int64
    let modifiedSeconds: Int64
    let modifiedNanos: Int64
    let changedSeconds: Int64
    let changedNanos: Int64
    let sha256: Data

    // On macOS, obtaining an O_RDWR descriptor can itself change ctime.
    // The writable descriptor still needs to identify the same data and inode.
    func matchesWritableObservation(_ other: Self) -> Bool {
        device == other.device && inode == other.inode && size == other.size
            && modifiedSeconds == other.modifiedSeconds && modifiedNanos == other.modifiedNanos
            && sha256 == other.sha256
    }
}

struct EncryptedFileRead: Sendable {
    let bytes: Data
    let observation: FileObservation
}

protocol BookmarkScopeBackend: Sendable {
    func resolve(_ bookmark: Data) throws -> (url: URL, stale: Bool)
    func start(_ url: URL) -> Bool
    func stop(_ url: URL)
}

enum FileBookmarkPermission {
    case readOnly
    case readWrite
}

protocol NativeFileBookmarkAccess: BookmarkScopeBackend {
    func issueBookmark(for url: URL, permission: FileBookmarkPermission) throws -> Data
}

struct SecurityScopedBookmarks: NativeFileBookmarkAccess {
    func issueBookmark(for url: URL, permission: FileBookmarkPermission) throws -> Data {
        guard url.isFileURL else { throw FileAccessFailure.invalidGrant }
        var options: URL.BookmarkCreationOptions = [.withSecurityScope]
        if permission == .readOnly { options.insert(.securityScopeAllowOnlyReadAccess) }
        do {
            return try url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
        } catch { throw FileAccessFailure.permissionDenied }
    }

    func resolve(_ bookmark: Data) throws -> (url: URL, stale: Bool) {
        var stale = false
        do {
            let url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                              relativeTo: nil, bookmarkDataIsStale: &stale)
            guard url.isFileURL else { throw FileAccessFailure.invalidGrant }
            return (url, stale)
        } catch { throw FileAccessFailure.invalidGrant }
    }
    func start(_ url: URL) -> Bool { url.startAccessingSecurityScopedResource() }
    func stop(_ url: URL) { url.stopAccessingSecurityScopedResource() }


}

// NSLock protects the grant table and in-flight admission. Coordinators are touched
// outside that lock; their synchronous accessors never call caller code under it.
final class NativeFileAccess: @unchecked Sendable {
    static let maxSnapshotBytes = 32 * 1024 * 1024
    static let maxBookmarkBytes = 1024 * 1024
    static let maxGrants = 64
    static let maxInFlight = 4

    private struct Grant { let url: URL; let generation: UInt64 }
    private struct Pending { let capability: FileCapability; let coordinator: NSFileCoordinator }
    private let mutex = NSLock()
    private let revocationMutex = NSLock()
    private let backend: any BookmarkScopeBackend
    private let afterRead: @Sendable () -> Void
    private var generation: UInt64 = 1
    private var closed = false
    private var grants: [UUID: Grant] = [:]
    private var pending: [UUID: Pending] = [:]
    private struct Observer { let capability: FileCapability; let revoke: @Sendable () -> Void }
    private var observers: [UUID: Observer] = [:]

    // Register atomically with grant validation. Callbacks run outside the grant
    // mutex and complete before revoke returns. They must not call back into IO.
    func observeRevocation(_ capability: FileCapability, _ callback: @escaping @Sendable () -> Void) throws -> UUID {
        mutex.lock()
        guard !closed, grants[capability.id]?.generation == capability.generation else {
            mutex.unlock(); callback(); throw FileAccessFailure.revoked
        }
        let id = UUID()
        observers[id] = Observer(capability: capability, revoke: callback)
        mutex.unlock()
        return id
    }

    func removeRevocationObserver(_ id: UUID) {
        mutex.lock(); observers.removeValue(forKey: id); mutex.unlock()
    }

    init(backend: any BookmarkScopeBackend = SecurityScopedBookmarks(),
         afterRead: @escaping @Sendable () -> Void = {}) {
        self.backend = backend
        self.afterRead = afterRead
    }

    func openBookmark(_ data: Data) throws -> FileCapability {
        guard !data.isEmpty else { throw FileAccessFailure.invalidGrant }
        guard data.count <= Self.maxBookmarkBytes else { throw FileAccessFailure.resourceLimit }
        // Revocation during resolution also cancels publication of this new grant.
        mutex.lock()
        let startedGeneration = generation
        let wasClosed = closed
        mutex.unlock()
        guard !wasClosed else { throw FileAccessFailure.revoked }
        let resolved: (url: URL, stale: Bool)
        do { resolved = try backend.resolve(data) }
        catch let error as FileAccessFailure { throw error }
        catch { throw FileAccessFailure.invalidGrant }
        guard !resolved.stale else { throw FileAccessFailure.staleBookmark }
        guard resolved.url.isFileURL else { throw FileAccessFailure.invalidGrant }
        mutex.lock()
        defer { mutex.unlock() }
        guard !closed, startedGeneration == generation else { throw FileAccessFailure.revoked }
        guard grants.count < Self.maxGrants else { throw FileAccessFailure.resourceLimit }
        let id = UUID()
        grants[id] = Grant(url: resolved.url, generation: generation)
        return FileCapability(id: id, generation: generation)
    }

    func revoke(_ capability: FileCapability) {
        revocationMutex.lock(); defer { revocationMutex.unlock() }
        mutex.lock()
        if grants[capability.id]?.generation == capability.generation { grants.removeValue(forKey: capability.id) }
        let coordinators = pending.values.filter { $0.capability == capability }.map(\.coordinator)
        let removed = observers.filter { $0.value.capability == capability }
        for id in removed.keys { observers.removeValue(forKey: id) }
        mutex.unlock()
        for observer in removed.values { observer.revoke() }
        for coordinator in coordinators { coordinator.cancel() }
    }

    func revokeAll() { invalidate(shutdown: false) }
    func shutdown() { invalidate(shutdown: true) }

    private func invalidate(shutdown: Bool) {
        revocationMutex.lock(); defer { revocationMutex.unlock() }
        mutex.lock()
        let next = generation.addingReportingOverflow(1)
        closed = closed || shutdown || next.overflow
        if !next.overflow { generation = next.partialValue }
        grants.removeAll()
        let coordinators = pending.values.map(\.coordinator)
        let removed = Array(observers.values)
        observers.removeAll()
        mutex.unlock()
        for observer in removed { observer.revoke() }
        for coordinator in coordinators { coordinator.cancel() }
    }

    func read(_ capability: FileCapability) throws -> EncryptedFileRead {
        do { return try readAuthorized(capability) }
        catch FileAccessFailure.permissionDenied {
            // IO, scope and pending cleanup have finished before notifying Core.
            // Retain the initiating error; all later uses see revoked authority.
            revoke(capability)
            throw FileAccessFailure.permissionDenied
        }
    }

    func checkCurrent(_ capability: FileCapability) throws {
        try publish(capability) {}
    }

    func withScopedURL<T>(_ capability: FileCapability, _ body: (URL) throws -> T) throws -> T {
        mutex.lock()
        let grant = !closed && grants[capability.id]?.generation == capability.generation
            ? grants[capability.id] : nil
        mutex.unlock()
        guard let grant else { throw FileAccessFailure.revoked }
        guard backend.start(grant.url) else { throw FileAccessFailure.permissionDenied }
        defer { backend.stop(grant.url) }
        try checkCurrent(capability)
        return try body(grant.url)
    }

    func publish<T>(_ capability: FileCapability, _ body: () throws -> T) throws -> T {
        mutex.lock()
        defer { mutex.unlock() }
        guard !closed, grants[capability.id]?.generation == capability.generation else {
            throw FileAccessFailure.revoked
        }
        return try body()
    }

    /// Check the effective OS access to the same file that was read. The
    /// descriptor is closed without modifying or truncating the file.
    func canOpenForWriting(_ capability: FileCapability, matching expected: FileObservation) -> Bool {
        func currentGrant() -> Grant? {
            mutex.lock(); defer { mutex.unlock() }
            guard !closed, let grant = grants[capability.id],
                  grant.generation == capability.generation else { return nil }
            return grant
        }
        guard let grant = currentGrant(), backend.start(grant.url) else { return false }
        defer { backend.stop(grant.url) }
        return Self.canOpenForWriting(grant.url, matching: expected) && currentGrant() != nil
    }

    static func canOpenForWriting(_ url: URL, matching expected: FileObservation) -> Bool {
        guard (try? requireRegularFile(url)) != nil else { return false }
        let descriptor = url.withUnsafeFileSystemRepresentation { path in
            path.map { Darwin.open($0, O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK) } ?? -1
        }
        guard descriptor >= 0 else { return false }
        defer { Darwin.close(descriptor) }
        var attributes = stat()
        guard fstat(descriptor, &attributes) == 0,
              attributes.st_mode & S_IFMT == S_IFREG else { return false }
        let observation = Self.stamp(attributes, digest: expected.sha256)
        return expected.matchesWritableObservation(observation)
    }

    func withReadableDescriptor<T>(_ capability: FileCapability, _ action: (Int32, () -> Bool) throws -> T) throws -> T {
        do {
            return try withCoordinatedRead(capability) { url in
                try Self.withFileDescriptor(url, writable: false) { descriptor in
                    try action(descriptor) {
                        (try? self.checkCurrent(capability)) != nil && Self.matchesNamedFile(descriptor, at: url)
                    }
                }
            }
        } catch FileAccessFailure.permissionDenied {
            revoke(capability)
            throw FileAccessFailure.permissionDenied
        }
    }

    private func readAuthorized(_ capability: FileCapability) throws -> EncryptedFileRead {
        try withCoordinatedRead(capability) { try Self.readBounded($0) }
    }

    private func withCoordinatedRead<T>(_ capability: FileCapability, _ action: (URL) throws -> T) throws -> T {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        let operation = UUID()
        mutex.lock()
        guard !closed, let grant = grants[capability.id], grant.generation == capability.generation else {
            mutex.unlock(); throw FileAccessFailure.revoked
        }
        guard pending.count < Self.maxInFlight else {
            mutex.unlock(); throw FileAccessFailure.resourceLimit
        }
        pending[operation] = Pending(capability: capability, coordinator: coordinator)
        mutex.unlock()
        defer {
            mutex.lock(); pending.removeValue(forKey: operation); mutex.unlock()
        }
        guard backend.start(grant.url) else { throw FileAccessFailure.permissionDenied }
        defer { backend.stop(grant.url) }
        // Foundation may open a path internally before invoking its accessor. Refuse
        // special files here as well as inside the accessor, so an existing FIFO
        // cannot block NSFileCoordinator before our nonblocking open runs.
        try Self.requireRegularFile(grant.url)
        var coordinatedError: NSError?
        var result: Result<T, Error>?
        withoutActuallyEscaping(action) { action in
            coordinator.coordinate(readingItemAt: grant.url, options: [], error: &coordinatedError) { url in
                result = Result { try self.checkCurrent(capability); return try action(url) }
            }
        }
        afterRead()
        // The URL may remain scoped until this operation exits. It does not grant
        // permission to publish an encrypted snapshot after revoke/shutdown.
        mutex.lock()
        let valid = !closed && grants[capability.id]?.generation == capability.generation
        mutex.unlock()
        guard valid else { throw FileAccessFailure.revoked }
        if let coordinatedError { throw FileAccessFailure.coordination(coordinatedError) }
        guard let result else { throw FileAccessFailure.unavailable }
        return try result.get()
    }

    private static func failure(_ code: Int32) -> FileAccessFailure {
        switch code {
        case EACCES, EPERM: return .permissionDenied
        case ENOENT: return .notFound
        case ELOOP: return .invalidGrant
        default: return .unavailable
        }
    }

    private static func stamp(_ value: stat, digest: Data) -> FileObservation {
        FileObservation(device: UInt64(UInt32(bitPattern: value.st_dev)), inode: UInt64(value.st_ino),
                        size: value.st_size, modifiedSeconds: Int64(value.st_mtimespec.tv_sec),
                        modifiedNanos: Int64(value.st_mtimespec.tv_nsec), changedSeconds: Int64(value.st_ctimespec.tv_sec),
                        changedNanos: Int64(value.st_ctimespec.tv_nsec), sha256: digest)
    }

    static func requireRegularFile(_ url: URL) throws {
        var attributes = stat()
        let status = url.withUnsafeFileSystemRepresentation { path in
            path.map { lstat($0, &attributes) } ?? -1
        }
        guard status == 0 else { throw failure(errno) }
        guard attributes.st_mode & S_IFMT == S_IFREG else { throw FileAccessFailure.invalidGrant }
    }

    private static func matchesNamedFile(_ descriptor: Int32, at url: URL) -> Bool {
        var opened = stat(), named = stat()
        guard fstat(descriptor, &opened) == 0, opened.st_mode & S_IFMT == S_IFREG else { return false }
        let status = url.withUnsafeFileSystemRepresentation { path in
            path.map { lstat($0, &named) } ?? -1
        }
        guard status == 0, named.st_mode & S_IFMT == S_IFREG else { return false }
        let noDigest = Data()
        return stamp(opened, digest: noDigest) == stamp(named, digest: noDigest)
    }

    private static func withFileDescriptor<T>(_ url: URL, writable: Bool, _ action: (Int32) throws -> T) throws -> T {
        guard url.isFileURL else { throw FileAccessFailure.invalidGrant }
        let flags = (writable ? O_RDWR : O_RDONLY) | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK
        let descriptor = url.withUnsafeFileSystemRepresentation { path in
            // Nonblocking open prevents FIFOs/devices from hanging before fstat rejects them.
            path.map { Darwin.open($0, flags) } ?? -1
        }
        guard descriptor >= 0 else { throw failure(errno) }
        defer { Darwin.close(descriptor) }
        return try action(descriptor)
    }

    static func readBounded(_ url: URL, writable: Bool = false) throws -> EncryptedFileRead {
        try withFileDescriptor(url, writable: writable) { try readSnapshot($0, at: url) }
    }

    private static func readSnapshot(_ descriptor: Int32, at url: URL) throws -> EncryptedFileRead {
        var before = stat()
        guard fstat(descriptor, &before) == 0 else { throw failure(errno) }
        guard before.st_mode & S_IFMT == S_IFREG else { throw FileAccessFailure.invalidGrant }
        guard before.st_size >= 0, before.st_size <= Int64(maxSnapshotBytes) else { throw FileAccessFailure.resourceLimit }
        var data = Data()
        var transferred = false
        defer {
            // No Data alias escapes before the successful ownership transfer.
            // Failure must erase accumulated bytes as well as the read scratch.
            if !transferred {
                data.withUnsafeMutableBytes { bytes in
                    if let base = bytes.baseAddress {
                        _ = Darwin.memset_s(base, bytes.count, 0, bytes.count)
                    }
                }
            }
        }
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        defer {
            buffer.withUnsafeMutableBytes { bytes in
                if let base = bytes.baseAddress {
                    _ = Darwin.memset_s(base, bytes.count, 0, bytes.count)
                }
            }
        }
        while true {
            let count = Darwin.read(descriptor, &buffer, buffer.count)
            if count < 0 {
                if errno == EINTR { continue }
                throw failure(errno)
            }
            if count == 0 { break }
            guard count <= maxSnapshotBytes - data.count else { throw FileAccessFailure.resourceLimit }
            data.append(contentsOf: buffer.prefix(count))
        }
        var after = stat(), named = stat()
        guard fstat(descriptor, &after) == 0 else { throw failure(errno) }
        let status = url.withUnsafeFileSystemRepresentation { path in
            path.map { lstat($0, &named) } ?? -1
        }
        guard status == 0 else {
            let mapped = failure(errno)
            throw mapped == .permissionDenied ? mapped : FileAccessFailure.conflict
        }
        let digest = Data(SHA256.hash(data: data))
        let observation = stamp(before, digest: digest)
        guard observation == stamp(after, digest: digest), observation == stamp(named, digest: digest),
              data.count == Int(before.st_size) else { throw FileAccessFailure.conflict }
        transferred = true
        return EncryptedFileRead(bytes: data, observation: observation)
    }
}

/// An error after publication cannot be reported as a retryable failed write.
enum SelectedVaultReplacementFailure: Error {
    case externalModification
    case commitUncertain
}

/// A single coordinated file operation. The caller supplies the current
/// file scope, expected observation, and its own publication/revocation gate.
enum SelectedVaultReplacement {
    static func replace(
        at url: URL,
        matching expected: FileObservation,
        encrypted: Data,
        publish: (_ replace: () throws -> Void) throws -> Void
    ) throws -> FileObservation {
        guard url.isFileURL, !encrypted.isEmpty,
              encrypted.count <= NativeFileAccess.maxSnapshotBytes else {
            throw FileAccessFailure.invalidGrant
        }
        try NativeFileAccess.requireRegularFile(url)
        let replacementDirectory = try FileManager.default.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: url,
            create: true
        )
        defer { try? FileManager.default.removeItem(at: replacementDirectory) }
        let staged = replacementDirectory.appendingPathComponent("encrypted-candidate")
        try stage(encrypted, at: staged)
        let hash = Data(SHA256.hash(data: encrypted))

        var coordinationError: NSError?
        var result: Result<FileObservation, Error>?
        var published = false
        NSFileCoordinator(filePresenter: nil).coordinate(
            writingItemAt: url, options: .forReplacing, error: &coordinationError
        ) { coordinated in
            result = Result {
                guard coordinated.standardizedFileURL == url.standardizedFileURL else {
                    throw FileAccessFailure.conflict
                }
                let actual = try NativeFileAccess.readBounded(coordinated, writable: true).observation
                guard expected.matchesWritableObservation(actual) else {
                    throw SelectedVaultReplacementFailure.externalModification
                }
                try publish {
                    guard !published else { throw SelectedVaultReplacementFailure.commitUncertain }
                    guard renamex_np(staged.path, coordinated.path, 0) == 0 else {
                        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    }
                    published = true
                }
                guard published else { throw FileAccessFailure.revoked }
                let observed = try NativeFileAccess.readBounded(coordinated).observation
                guard observed.sha256 == hash else {
                    throw SelectedVaultReplacementFailure.commitUncertain
                }
                return observed
            }
        }
        do {
            if let coordinationError { throw FileAccessFailure.coordination(coordinationError) }
            guard let result else { throw FileAccessFailure.unavailable }
            return try result.get()
        } catch {
            if published { throw SelectedVaultReplacementFailure.commitUncertain }
            throw error
        }
    }

    private static func stage(_ encrypted: Data, at url: URL) throws {
        let fd = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { Darwin.close(fd) }
        try encrypted.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { throw FileAccessFailure.invalidGrant }
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(fd, base.advanced(by: offset), buffer.count - offset)
                if written < 0, errno == EINTR { continue }
                guard written > 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                offset += written
            }
        }
        guard fsync(fd) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}
