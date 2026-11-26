import Foundation
import Darwin

// Distinct from read FileCapability. No conversion or implicit permission upgrade.
struct WriteDirectoryCapability: Hashable, Sendable {
    fileprivate let id: UUID
    fileprivate let generation: UInt64
}

struct DirectoryWriteBookmark: Sendable {
    private static let prefix = Data("keeplune-directory-write-v1\0".utf8)
    fileprivate let systemData: Data

    // Envelope separates stored read/write intents; it is NOT a cryptographic
    // proof of OS rights. Actual scope acquisition and filesystem writes can fail.
    static func restore(_ data: Data) throws -> Self {
        guard data.count <= NativeWriteDirectoryAccess.maxBookmarkBytes else { throw FileAccessFailure.resourceLimit }
        guard data.starts(with: prefix), data.count > prefix.count else {
            throw FileAccessFailure.invalidGrant
        }
        return Self(systemData: Data(data.dropFirst(prefix.count)))
    }
    func storedData() -> Data { Self.prefix + systemData }

    // Borrow a direct regular child of an already authorized directory,
    // checking that its identity is stable across the operation.
    fileprivate func withRegularChild<T>(filename: String, _ action: (URL) throws -> T) throws -> T {
        let bytes = Array(filename.utf8)
        guard !bytes.isEmpty, bytes.count <= 255, !bytes.contains(0), !bytes.contains(47),
              filename != ".", filename != ".." else { throw FileAccessFailure.invalidGrant }
        let resolved = try SecurityScopedWriteDirectories().resolveWrite(systemData)
        guard !resolved.stale else { throw FileAccessFailure.staleBookmark }
        let access = NativeWriteDirectoryAccess()
        defer { access.shutdown() }
        let capability = try access.openBookmark(self)
        return try access.withDirectory(capability) { lease in try lease.withDescriptor { directory in
            var child = stat()
            guard fstatat(directory, filename, &child, AT_SYMLINK_NOFOLLOW) == 0 else {
                throw NativeWriteDirectoryAccess.ioFailure(errno)
            }
            guard child.st_mode & S_IFMT == S_IFREG else { throw FileAccessFailure.invalidGrant }
            let url = URL(fileURLWithPath: resolved.url.path, isDirectory: true).appendingPathComponent(filename)
            var atURL = stat()
            guard lstat(url.path, &atURL) == 0, atURL.st_dev == child.st_dev, atURL.st_ino == child.st_ino,
                  atURL.st_mode & S_IFMT == S_IFREG else { throw FileAccessFailure.conflict }
            let value = try action(url)
            var after = stat()
            guard fstatat(directory, filename, &after, AT_SYMLINK_NOFOLLOW) == 0,
                  after.st_dev == child.st_dev, after.st_ino == child.st_ino,
                  after.st_mode & S_IFMT == S_IFREG else { throw FileAccessFailure.conflict }
            return value
        } }
    }

    static func forSelectedDirectory(_ url: URL) throws -> Self {
        guard url.isFileURL else { throw FileAccessFailure.invalidGrant }
        do {
            // The caller obtained this directory in a read-write user selection.
            // Never add securityScopeAllowOnlyReadAccess here, or recreate a write
            // bookmark from an existing read capability without a fresh selection.
            let data = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
            guard data.count + prefix.count <= NativeWriteDirectoryAccess.maxBookmarkBytes else { throw FileAccessFailure.resourceLimit }
            return Self(systemData: data)
        } catch let error as FileAccessFailure { throw error }
        catch { throw FileAccessFailure.permissionDenied }
    }
}

protocol NativeDirectoryWriteGrantAccess: Sendable {
    func makeAccess() -> NativeWriteDirectoryAccess
    func restoreBookmark(_ data: Data) throws -> DirectoryWriteBookmark
    func selectedDirectoryBookmark(_ url: URL) throws -> DirectoryWriteBookmark
    func regularChildURL(_ bookmark: DirectoryWriteBookmark, filename: String) throws -> URL
    func issueChildReadBookmark(_ bookmark: DirectoryWriteBookmark, filename: String) throws -> (url: URL, bookmark: Data)
}

struct SecurityScopedDirectoryGrants: NativeDirectoryWriteGrantAccess {
    var fileBookmarks: any NativeFileBookmarkAccess = SecurityScopedBookmarks()

    func makeAccess() -> NativeWriteDirectoryAccess { NativeWriteDirectoryAccess() }
    func restoreBookmark(_ data: Data) throws -> DirectoryWriteBookmark { try DirectoryWriteBookmark.restore(data) }
    func selectedDirectoryBookmark(_ url: URL) throws -> DirectoryWriteBookmark {
        try DirectoryWriteBookmark.forSelectedDirectory(url)
    }
    func regularChildURL(_ bookmark: DirectoryWriteBookmark, filename: String) throws -> URL {
        try bookmark.withRegularChild(filename: filename) { $0 }
    }
    func issueChildReadBookmark(_ bookmark: DirectoryWriteBookmark, filename: String) throws -> (url: URL, bookmark: Data) {
        try bookmark.withRegularChild(filename: filename) { url in
            let readBookmark = try fileBookmarks.issueBookmark(for: url, permission: .readOnly)
            let resolved = try fileBookmarks.resolve(readBookmark)
            guard !resolved.stale, resolved.url.standardizedFileURL == url.standardizedFileURL else {
                throw FileAccessFailure.staleBookmark
            }
            return (url, readBookmark)
        }
    }
}

protocol DirectoryWriteScopeBackend: Sendable {
    func resolveWrite(_ bookmark: Data) throws -> (url: URL, stale: Bool)
    func startWrite(_ url: URL) -> Bool
    func stopWrite(_ url: URL)
}
struct SecurityScopedWriteDirectories: DirectoryWriteScopeBackend {
    let withoutMounting: Bool
    init(withoutMounting: Bool = false) { self.withoutMounting = withoutMounting }
    func resolveWrite(_ bookmark: Data) throws -> (url: URL, stale: Bool) {
        var stale = false
        do {
            var options: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI]
            if withoutMounting { options.insert(.withoutMounting) }
            let url = try URL(resolvingBookmarkData: bookmark, options: options, relativeTo: nil, bookmarkDataIsStale: &stale)
            guard url.isFileURL else { throw FileAccessFailure.invalidGrant }
            return (url, stale)
        } catch { throw FileAccessFailure.invalidGrant }
    }
    func startWrite(_ url: URL) -> Bool { url.startAccessingSecurityScopedResource() }
    func stopWrite(_ url: URL) { url.stopAccessingSecurityScopedResource() }
}

// Only the app's own private container uses this backend. It cannot restore an
// external bookmark or upgrade a user-selected read capability to write access.
private struct PrivateContainerDirectory: DirectoryWriteScopeBackend {
    let root: URL
    func resolveWrite(_ bookmark: Data) throws -> (url: URL, stale: Bool) {
        throw FileAccessFailure.invalidGrant
    }
    func startWrite(_ url: URL) -> Bool {
        guard url == root else { return false }
        var info = stat()
        return url.withUnsafeFileSystemRepresentation { path in
            guard let path, lstat(path, &info) == 0 else { return false }
            return info.st_mode & S_IFMT == S_IFDIR && info.st_uid == getuid() && info.st_mode & 0o077 == 0
        }
    }
    func stopWrite(_ url: URL) {}
}

private struct DirectoryIdentity: Equatable {
    let device: dev_t
    let inode: ino_t
    init(_ value: stat) { device = value.st_dev; inode = value.st_ino }
}

// NSFileCoordinator uses purposeIdentifier to recognize synchronous nested
// accessors belonging to one higher-level operation. Only the accessor stack
// installs the thread-local token: unrelated work while coordination waits must
// never inherit it. Each independent top-level operation gets a fresh UUID.
private enum NativeWriteCoordinationPurpose {
    private static let key = "dev.keeplune.directory-write.accessor-purpose.v1"
    static func inherited() -> String? { Thread.current.threadDictionary[key] as? String }
    static func withAccessor<T>(_ purpose: String, _ action: () throws -> T) rethrows -> T {
        let dictionary = Thread.current.threadDictionary
        let preceding = dictionary[key]
        dictionary[key] = purpose
        defer {
            if let preceding { dictionary[key] = preceding }
            else { dictionary.removeObject(forKey: key) }
        }
        return try action()
    }
}

// Synchronous borrowed FD lease only. It cannot be reused after its accessor exits.
// Bulk staging IO uses withDescriptor. A short atomic publication (rename/link)
// uses publish, serialized against revoke. The synchronous Rust bridge may
// reenter publish/check on the same thread while withDescriptor holds the IO
// lock; each publication is one sealed namespace syscall. Never reenter the
// registry or dispatch callbacks to another thread. The FD is borrowed only.
final class NativeWriteDirectoryLease {
    private weak var owner: NativeWriteDirectoryAccess?
    private let capability: WriteDirectoryCapability
    private let operation: UUID
    // Platform coordination metadata only; never a permission or an FD.
    let coordinationPurposeIdentifier: String
    private let io = NSRecursiveLock()
    private let state = NSLock()
    private var valid = true
    private var deniedIO = false
    private var descriptor: Int32

    fileprivate init(owner: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability, operation: UUID, descriptor: Int32, purpose: String) {
        self.owner = owner; self.capability = capability; self.operation = operation; self.descriptor = descriptor
        self.coordinationPurposeIdentifier = purpose
    }
    // A synchronous bridge callback may only latch this flag, including while
    // Core/Native publication locks are held. Registry notification is deferred.
    func notePermissionDenied() { state.lock(); deniedIO = true; state.unlock() }
    fileprivate var observedPermissionDenial: Bool { state.lock(); defer { state.unlock() }; return deniedIO }
    fileprivate func revoke() { state.lock(); valid = false; state.unlock() }
    private func isValid() -> Bool { state.lock(); defer { state.unlock() }; return valid }
    fileprivate func finish() {
        io.lock(); defer { io.unlock() }
        state.lock(); valid = false; let closing = descriptor; descriptor = -1; state.unlock()
        if closing >= 0 { Darwin.close(closing) }
    }
    deinit { finish() }

    func withDescriptor<T>(_ action: (Int32) throws -> T) throws -> T {
        io.lock(); defer { io.unlock() }
        guard isValid(), descriptor >= 0 else { throw FileAccessFailure.revoked }
        let value = try action(descriptor)
        guard isValid() else { throw FileAccessFailure.revoked }
        return value
    }
    func publish<T>(_ action: (Int32) throws -> T) throws -> T {
        try withDescriptor { descriptor in
            guard let owner else { throw FileAccessFailure.revoked }
            return try owner.publication(capability, operation: operation) { try action(descriptor) }
        }
    }
}

// Manages platform authority only. Rust will own save/dirty/recovery decisions.
// A write bookmark declares requested rights; actual filesystem failure remains
// authoritative. Formal save transport lives in LocalWriteBinding.swift.
final class NativeWriteDirectoryAccess: @unchecked Sendable {
    static let maxBookmarkBytes = 1024 * 1024
    static let maxGrants = 32
    static let maxInFlight = 4
    private struct Grant { let url: URL; let generation: UInt64; let identity: DirectoryIdentity }
    private struct Pending { let capability: WriteDirectoryCapability; let coordinator: NSFileCoordinator; var lease: NativeWriteDirectoryLease? }
    private let mutex = NSLock()
    private let revocationMutex = NSLock()
    private let backend: any DirectoryWriteScopeBackend
    private let afterAccess: @Sendable () -> Void
    private var generation: UInt64 = 1
    private var closed = false
    private var resolving = 0
    private var grants: [UUID: Grant] = [:]
    private var pending: [UUID: Pending] = [:]
    private struct Observer { let capability: WriteDirectoryCapability; let revoke: @Sendable () -> Void }
    private var observers: [UUID: Observer] = [:]

    // Core callbacks run outside the grant mutex and complete before revoke
    // returns, including overlapping revokes. Never reenter IO/registry here.
    func observeRevocation(_ capability: WriteDirectoryCapability, _ callback: @escaping @Sendable () -> Void) throws -> UUID {
        mutex.lock()
        guard !closed, grants[capability.id]?.generation == capability.generation else {
            mutex.unlock(); callback(); throw FileAccessFailure.revoked
        }
        guard observers.count < 64 else { mutex.unlock(); throw FileAccessFailure.resourceLimit }
        let id = UUID(); observers[id] = Observer(capability: capability, revoke: callback)
        mutex.unlock(); return id
    }
    func removeRevocationObserver(_ id: UUID) {
        mutex.lock(); observers.removeValue(forKey: id); mutex.unlock()
    }

    init(backend: any DirectoryWriteScopeBackend = SecurityScopedWriteDirectories(), afterAccess: @escaping @Sendable () -> Void = {}) {
        self.backend = backend; self.afterAccess = afterAccess
    }
    // Caller supplies an already-created app-private directory, never an
    // external vault directory. No security-scoped bookmark is fabricated.
    static func forPrivateContainerDirectory(_ url: URL) throws -> (NativeWriteDirectoryAccess, WriteDirectoryCapability) {
        let access = NativeWriteDirectoryAccess(backend: PrivateContainerDirectory(root: url))
        let capability = try access.registerDirectory(url, generation: 1)
        return (access, capability)
    }
    func openBookmark(_ bookmark: DirectoryWriteBookmark) throws -> WriteDirectoryCapability {
        mutex.lock()
        guard !closed else { mutex.unlock(); throw FileAccessFailure.revoked }
        guard grants.count < Self.maxGrants, resolving < Self.maxInFlight else { mutex.unlock(); throw FileAccessFailure.resourceLimit }
        resolving += 1
        let started = generation
        mutex.unlock()
        defer { mutex.lock(); resolving -= 1; mutex.unlock() }
        let resolved = try backend.resolveWrite(bookmark.systemData)
        guard !resolved.stale else { throw FileAccessFailure.staleBookmark }
        return try registerDirectory(resolved.url, generation: started)
    }
    private func registerDirectory(_ url: URL, generation started: UInt64) throws -> WriteDirectoryCapability {
        guard url.isFileURL else { throw FileAccessFailure.invalidGrant }
        mutex.lock(); let live = !closed && generation == started; mutex.unlock()
        guard live else { throw FileAccessFailure.revoked }
        guard backend.startWrite(url) else { throw FileAccessFailure.permissionDenied }
        let identity: DirectoryIdentity
        do { identity = try Self.requireDirectory(url) }
        catch { backend.stopWrite(url); throw error }
        backend.stopWrite(url)
        mutex.lock(); defer { mutex.unlock() }
        guard !closed, generation == started else { throw FileAccessFailure.revoked }
        guard grants.count < Self.maxGrants else { throw FileAccessFailure.resourceLimit }
        let id = UUID()
        grants[id] = Grant(url: url, generation: generation, identity: identity)
        return WriteDirectoryCapability(id: id, generation: generation)
    }
    // Metadata only. Never a substitute for opening a fresh scoped lease.
    func isCurrent(_ capability: WriteDirectoryCapability) -> Bool {
        mutex.lock(); defer { mutex.unlock() }
        return !closed && grants[capability.id]?.generation == capability.generation
    }
    func revoke(_ capability: WriteDirectoryCapability) {
        revocationMutex.lock(); defer { revocationMutex.unlock() }
        mutex.lock()
        if grants[capability.id]?.generation == capability.generation { grants.removeValue(forKey: capability.id) }
        let operations = pending.values.filter { $0.capability == capability }
        let removed = observers.filter { $0.value.capability == capability }
        for id in removed.keys { observers.removeValue(forKey: id) }
        mutex.unlock()
        for operation in operations { operation.lease?.revoke(); operation.coordinator.cancel() }
        for observer in removed.values { observer.revoke() }
    }
    func revokeAll() { invalidate(false) }
    func shutdown() { invalidate(true) }
    private func invalidate(_ shutdown: Bool) {
        revocationMutex.lock(); defer { revocationMutex.unlock() }
        mutex.lock()
        let next = generation.addingReportingOverflow(1)
        closed = closed || shutdown || next.overflow
        if !next.overflow { generation = next.partialValue }
        grants.removeAll()
        let operations = Array(pending.values)
        let removed = Array(observers.values); observers.removeAll()
        mutex.unlock()
        for operation in operations { operation.lease?.revoke(); operation.coordinator.cancel() }
        for observer in removed { observer.revoke() }
    }
    fileprivate func publication<T>(_ capability: WriteDirectoryCapability, operation: UUID, action: () throws -> T) throws -> T {
        mutex.lock(); defer { mutex.unlock() }
        guard !closed, grants[capability.id]?.generation == capability.generation,
              pending[operation]?.capability == capability else { throw FileAccessFailure.revoked }
        return try action()
    }
    func withDirectory<T>(_ capability: WriteDirectoryCapability, _ action: (NativeWriteDirectoryLease) throws -> T) throws -> T {
        do { return try withAuthorizedDirectory(capability, action) }
        catch FileAccessFailure.permissionDenied {
            // Never notify Core from inside a lease/publication callback: the
            // synchronous caller may still hold Core's publication mutex there.
            // All accessors, leases, scopes and grant locks have unwound here.
            revoke(capability)
            throw FileAccessFailure.permissionDenied
        }
    }

    private func withAuthorizedDirectory<T>(_ capability: WriteDirectoryCapability, _ action: (NativeWriteDirectoryLease) throws -> T) throws -> T {
        let operation = UUID(), coordinator = NSFileCoordinator(filePresenter: nil)
        let purpose = NativeWriteCoordinationPurpose.inherited() ?? UUID().uuidString
        coordinator.purposeIdentifier = purpose
        mutex.lock()
        guard !closed, let grant = grants[capability.id], grant.generation == capability.generation else {
            mutex.unlock(); throw FileAccessFailure.revoked
        }
        guard pending.count < Self.maxInFlight else { mutex.unlock(); throw FileAccessFailure.resourceLimit }
        pending[operation] = Pending(capability: capability, coordinator: coordinator)
        mutex.unlock()
        defer { mutex.lock(); pending.removeValue(forKey: operation); mutex.unlock() }
        guard backend.startWrite(grant.url) else { throw FileAccessFailure.permissionDenied }
        defer { backend.stopWrite(grant.url) }
        guard try Self.requireDirectory(grant.url) == grant.identity else { throw FileAccessFailure.conflict }
        var coordinationError: NSError?
        var deniedIO = false
        var result: Result<T, FileAccessFailure> = .failure(.unavailable)
        coordinator.coordinate(writingItemAt: grant.url, options: [], error: &coordinationError) { url in
            NativeWriteCoordinationPurpose.withAccessor(purpose) {
                do {
                    let descriptor = try Self.openDirectory(url, expected: grant.identity)
                    let lease = NativeWriteDirectoryLease(owner: self, capability: capability, operation: operation, descriptor: descriptor, purpose: purpose)
                    defer {
                        deniedIO = lease.observedPermissionDenial
                        lease.finish()
                    }
                    mutex.lock()
                    let live = !closed && grants[capability.id]?.generation == capability.generation
                    if live { pending[operation]?.lease = lease }
                    mutex.unlock()
                    guard live else { throw FileAccessFailure.revoked }
                    let value = try action(lease)
                    guard try Self.requireDirectory(url) == grant.identity else { throw FileAccessFailure.conflict }
                    result = .success(value)
                } catch let error as FileAccessFailure { result = .failure(error) }
                catch { result = .failure(.unavailable) }
            }
        }
        // Actual storage IO can fail after the directory was acquired. The
        // bridge only latched denial; now every accessor/publication has exited.
        if deniedIO { throw FileAccessFailure.permissionDenied }
        afterAccess()
        mutex.lock(); let live = !closed && grants[capability.id]?.generation == capability.generation; mutex.unlock()
        guard live else { throw FileAccessFailure.revoked }
        if let coordinationError { throw FileAccessFailure.coordination(coordinationError) }
        return try result.get()
    }
    static func ioFailure(_ code: Int32) -> FileAccessFailure {
        switch code { case EACCES, EPERM, EROFS: return .permissionDenied
        case ENOENT: return .notFound
        case ELOOP, ENOTDIR: return .invalidGrant
        default: return .unavailable }
    }
    private static func requireDirectory(_ url: URL) throws -> DirectoryIdentity {
        guard url.isFileURL else { throw FileAccessFailure.invalidGrant }
        var value = stat()
        let status = url.withUnsafeFileSystemRepresentation { $0.map { lstat($0, &value) } ?? -1 }
        guard status == 0 else { throw ioFailure(errno) }
        guard value.st_mode & S_IFMT == S_IFDIR else { throw FileAccessFailure.invalidGrant }
        return DirectoryIdentity(value)
    }
    private static func openDirectory(_ url: URL, expected: DirectoryIdentity) throws -> Int32 {
        let descriptor = url.withUnsafeFileSystemRepresentation { $0.map { Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) } ?? -1 }
        guard descriptor >= 0 else { throw ioFailure(errno) }
        var value = stat()
        do {
            guard fstat(descriptor, &value) == 0 else { throw ioFailure(errno) }
            guard value.st_mode & S_IFMT == S_IFDIR else { throw FileAccessFailure.invalidGrant }
            guard DirectoryIdentity(value) == expected, try requireDirectory(url) == expected else { throw FileAccessFailure.conflict }
            return descriptor
        } catch { Darwin.close(descriptor); throw error }
    }
}
