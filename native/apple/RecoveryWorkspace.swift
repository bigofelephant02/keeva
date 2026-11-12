import Foundation
import Darwin
import CryptoKit
import Security

// Platform locators only. Rust remains the authority for draft presence,
// revision, credentials, recovery choices and whether anything is saved.
final class NativeRecoveryWorkspace: @unchecked Sendable {
    let recoveryAccess: NativeWriteDirectoryAccess
    let recovery: WriteDirectoryCapability
    private let sourceAccess: NativeWriteDirectoryAccess
    private let sources: WriteDirectoryCapability
    private let applicationRoot: URL
    private let applicationRootDevice: dev_t
    private let applicationRootInode: ino_t
    private static let magic = Data("KLSRC001".utf8)
    private static let recordBytes = 104

    private init(recoveryAccess: NativeWriteDirectoryAccess, recovery: WriteDirectoryCapability,
                 sourceAccess: NativeWriteDirectoryAccess, sources: WriteDirectoryCapability,
                 applicationRoot: URL, rootDevice: dev_t, rootInode: ino_t) {
        self.recoveryAccess = recoveryAccess; self.recovery = recovery
        self.sourceAccess = sourceAccess; self.sources = sources
        self.applicationRoot = applicationRoot; applicationRootDevice = rootDevice; applicationRootInode = rootInode
    }
    deinit { recoveryAccess.shutdown(); sourceAccess.shutdown() }

    static func openForCurrentApplication() throws -> NativeRecoveryWorkspace {
        guard let identifier = Bundle.main.bundleIdentifier else { throw FileAccessFailure.invalidGrant }
        let support: URL
        do {
            support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        } catch { throw FileAccessFailure.unavailable }
        return try open(applicationSupport: support, applicationIdentifier: identifier)
    }

    // Resolve the OS-provided applicationSupportDirectory in the calling app.
    // An injected base keeps internal verification out of the user's container.
    // Existing directories are validated, never silently chmod'ed or replaced.
    static func open(applicationSupport: URL, applicationIdentifier: String) throws -> NativeRecoveryWorkspace {
        let identifier = Array(applicationIdentifier.utf8)
        guard applicationSupport.isFileURL, !identifier.isEmpty, identifier.count <= 128,
              identifier.first != 46, identifier.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 46 }) else {
            throw FileAccessFailure.invalidGrant
        }
        let base = applicationSupport.withUnsafeFileSystemRepresentation { path in
            path.map { Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) } ?? -1
        }
        guard base >= 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
        defer { Darwin.close(base) }
        var info = stat()
        guard fstat(base, &info) == 0, info.st_uid == getuid() else { throw FileAccessFailure.invalidGrant }
        let app = try privateDirectory(parent: base, name: applicationIdentifier)
        defer { Darwin.close(app) }
        let draft = try privateDirectory(parent: app, name: "Recovery")
        defer { Darwin.close(draft) }
        let source = try privateDirectory(parent: app, name: "Sources")
        defer { Darwin.close(source) }
        let root = applicationSupport.appendingPathComponent(applicationIdentifier, isDirectory: true)
        var rootInfo = stat()
        guard fstat(app, &rootInfo) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
        let (draftAccess, draftCapability) = try NativeWriteDirectoryAccess.forPrivateContainerDirectory(root.appendingPathComponent("Recovery", isDirectory: true))
        do {
            let (sourceAccess, sourceCapability) = try NativeWriteDirectoryAccess.forPrivateContainerDirectory(root.appendingPathComponent("Sources", isDirectory: true))
            do {
                try requireSameDirectory(draft, access: draftAccess, capability: draftCapability)
                try requireSameDirectory(source, access: sourceAccess, capability: sourceCapability)
                return NativeRecoveryWorkspace(recoveryAccess: draftAccess, recovery: draftCapability,
                                               sourceAccess: sourceAccess, sources: sourceCapability, applicationRoot: root,
                                               rootDevice: rootInfo.st_dev, rootInode: rootInfo.st_ino)
            } catch { sourceAccess.shutdown(); throw error }
        } catch { draftAccess.shutdown(); throw error }
    }

    // Private app metadata capabilities only. These siblings are deliberately
    // outside Recovery/Sources catalog scans. FDs are borrowed synchronously;
    // Rust must duplicate any directory it owns beyond this closure.
    func withQuickUnlockDirectories<T>(_ action: (Int32, Int32) throws -> T) throws -> T {
        let root = applicationRoot.withUnsafeFileSystemRepresentation { path in
            path.map { Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) } ?? -1
        }
        guard root >= 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
        defer { Darwin.close(root) }
        var info = stat()
        guard fstat(root, &info) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
        guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(), info.st_mode & 0o7777 == 0o700,
              info.st_dev == applicationRootDevice, info.st_ino == applicationRootInode else { throw FileAccessFailure.invalidGrant }
        let journal = try Self.privateDirectory(parent: root, name: "QuickUnlockJournal")
        defer { Darwin.close(journal) }
        let configuration = try Self.privateDirectory(parent: root, name: "QuickUnlockConfiguration")
        defer { Darwin.close(configuration) }
        for descriptor in [journal, configuration] {
            var metadata = stat()
            guard fstat(descriptor, &metadata) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
            guard metadata.st_mode & 0o7777 == 0o700 else { throw FileAccessFailure.invalidGrant }
        }
        return try action(journal, configuration)
    }

    // The normalized absolute file location identifies a logical vault across
    // atomic replacements. No inode is used as a permanent source identifier.
    // A moved/renamed file requires a later explicit relocation flow; old records
    // and encrypted drafts are retained. Never infer a match from vault contents.
    func sourceIdentity(forVaultAt url: URL, publication: LocationPublication? = nil) throws -> Data {
        let (name, digest) = try Self.sourceRecord(for: url)
        return try withSourcesForPublication { lease, directory in
            if let existing = try Self.readIdentity(directory: directory, name: name, digest: digest) {
                // Also settles a previous rename whose directory fsync failed.
                guard fsync(directory) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
                return existing
            }
            var identity = Data(count: 32)
            let randomStatus = identity.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }
            guard randomStatus == errSecSuccess else { throw FileAccessFailure.unavailable }
            var record = Self.magic + digest + identity
            record.append(contentsOf: SHA256.hash(data: record))
            let temporary = "source-" + UUID().uuidString + ".pending"
            let fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
            defer { Darwin.close(fd); _ = unlinkat(directory, temporary, 0) }
            try Self.requirePrivateFile(fd)
            try record.withUnsafeBytes { input in
                var offset = 0
                while offset < input.count {
                    let count = Darwin.write(fd, input.baseAddress!.advanced(by: offset), input.count - offset)
                    if count < 0 && errno == EINTR { continue }
                    guard count > 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
                    offset += count
                }
            }
            guard fsync(fd) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
            let publish: () throws -> Void = {
                try lease.publish { directory in
                    guard renameatx_np(directory, temporary, directory, name, UInt32(RENAME_EXCL)) == 0 else {
                        throw NativeWriteDirectoryAccess.ioFailure(errno)
                    }
                }
            }
            if let publication { try publication(publish) } else { try publish() }
            guard fsync(directory) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
            guard let verified = try Self.readIdentity(directory: directory, name: name, digest: digest), verified == identity else {
                throw FileAccessFailure.conflict
            }
            return verified
        }
    }

    private static func sourceRecord(for url: URL) throws -> (name: String, digest: Data) {
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost" else { throw FileAccessFailure.invalidGrant }
        let locator = Data(url.standardizedFileURL.absoluteString.utf8)
        guard !locator.isEmpty, locator.count <= 16 * 1024 else { throw FileAccessFailure.resourceLimit }
        let digest = Data(SHA256.hash(data: locator))
        return (digest.map { String(format: "%02x", $0) }.joined() + ".source", digest)
    }

    private func withSources<T>(_ action: (NativeWriteDirectoryLease, Int32) throws -> T) throws -> T {
        return try sourceAccess.withDirectory(sources) { lease in try lease.withDescriptor { directory in
            let lock = openat(directory, "source.lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
            guard lock >= 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
            defer { Darwin.close(lock) }
            try Self.requirePrivateFile(lock)
            // Nonblocking: another process must not hang the app's serial worker.
            guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw FileAccessFailure.unavailable }
            defer { _ = flock(lock, LOCK_UN) }
            return try action(lease, directory)
        } }
    }

    // Keep a private duplicate only for this synchronous directory lease.
    // Publication may enter Core before reacquiring lease.publish; no Native IO
    // mutex may already be held while that Core fence is acquired.
    private func withSourcesForPublication<T>(_ action: (NativeWriteDirectoryLease, Int32) throws -> T) throws -> T {
        try sourceAccess.withDirectory(sources) { lease in
            let directory = try lease.withDescriptor { borrowed in
                let owned = fcntl(borrowed, F_DUPFD_CLOEXEC, 0)
                guard owned >= 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
                return owned
            }
            defer { Darwin.close(directory) }
            let lock = openat(directory, "source.lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
            guard lock >= 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
            defer { Darwin.close(lock) }
            try Self.requirePrivateFile(lock)
            guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw FileAccessFailure.unavailable }
            defer { _ = flock(lock, LOCK_UN) }
            let value = try action(lease, directory)
            try lease.withDescriptor { _ in () }
            return value
        }
    }

    struct VaultLocation: Codable, Equatable, Sendable {
        let sourceID: Data
        let filename: String
        let readBookmark: Data
        let writeDirectoryBookmark: Data?
        let lastOpened: Date
    }
    struct LocationSnapshot: Sendable {
        let location: VaultLocation
        // Native metadata compare-and-swap version, not a Core save revision.
        let version: Data
    }
    private static let locationMagic = Data("KLLOC001".utf8)
    private static let maxLocationBytes = 3 * 1024 * 1024

    func location(sourceID: Data) throws -> LocationSnapshot? {
        let name = try Self.locationName(sourceID)
        return try withSources { _, directory in try Self.readLocation(directory: directory, name: name, sourceID: sourceID) }
    }
    struct RecentReadSelection: Sendable { let url: URL; let bookmark: Data }

    // Read-only reopening. Pending save journals remain for explicit recovery.
    func recentReadSelection(sourceID: Data, publication: LocationPublication? = nil) throws -> RecentReadSelection {
        guard let snapshot = try location(sourceID: sourceID) else { throw FileAccessFailure.notFound }
        return try readSelection(snapshot, publication: publication)
    }

    func reopenLastOpened(sourceID: Data, publication: LocationPublication?) throws -> RecentReadSelection {
        guard let snapshot = try lastOpenedSnapshot(expectedSource: sourceID) else { throw FileAccessFailure.notFound }
        return try readSelection(snapshot, publication: publication)
    }

    func reopenRecent(sourceID: Data, publication: LocationPublication?) throws -> RecentReadSelection {
        let snapshot = try withSources { _, directory -> LocationSnapshot? in
            guard try Self.readRecentIDs(directory: directory).contains(sourceID) else { return nil }
            return try Self.readLocation(directory: directory, name: Self.locationName(sourceID), sourceID: sourceID)
        }
        guard let snapshot else { throw FileAccessFailure.notFound }
        return try readSelection(snapshot, publication: publication)
    }

    private func readSelection(_ snapshot: LocationSnapshot, publication: LocationPublication?) throws -> RecentReadSelection {
        let location = snapshot.location
        let sourceID = location.sourceID
        do {
            let scope = SecurityScopedBookmarks()
            let read = try scope.resolve(location.readBookmark)
            guard read.url.lastPathComponent == location.filename else { throw FileAccessFailure.staleBookmark }
            if !read.stale {
                guard try sourceIdentity(forVaultAt: read.url, publication: publication) == sourceID else {
                    throw FileAccessFailure.conflict
                }
                return RecentReadSelection(url: read.url, bookmark: location.readBookmark)
            }
            let (name, digest) = try Self.sourceRecord(for: read.url)
            let recordedIdentity = try withSources { _, directory in
                try Self.readIdentity(directory: directory, name: name, digest: digest)
            }
            guard recordedIdentity == sourceID else {
                throw FileAccessFailure.conflict
            }
            let bookmark = try scope.refreshStaleVaultBookmark(at: read.url)
            try rememberSelection(.init(sourceID: sourceID, filename: location.filename, readBookmark: bookmark,
                writeDirectoryBookmark: location.writeDirectoryBookmark, lastOpened: location.lastOpened),
                replacing: snapshot.version, publication: publication)
            return RecentReadSelection(url: read.url, bookmark: bookmark)
        } catch let failure as FileAccessFailure {
            switch failure {
            case .invalidGrant, .staleBookmark, .notFound, .unavailable: break
            default: throw failure
            }
        }
        guard let stored = location.writeDirectoryBookmark else { throw FileAccessFailure.staleBookmark }
        let current = try DirectoryWriteBookmark.restore(stored).currentReadSelection(filename: location.filename)
        guard try sourceIdentity(forVaultAt: current.url, publication: publication) == sourceID else {
            throw FileAccessFailure.conflict
        }
        try rememberSelection(.init(sourceID: sourceID, filename: location.filename, readBookmark: current.bookmark,
            writeDirectoryBookmark: stored, lastOpened: location.lastOpened), replacing: snapshot.version,
            publication: publication)
        return RecentReadSelection(url: current.url, bookmark: current.bookmark)
    }

    // Caller passes freshly selected OS bookmarks. This method never constructs
    // a write bookmark from a read grant. Stale metadata is not silently replaced.
    typealias LocationPublication = (_ action: () throws -> Void) throws -> Void

    @discardableResult
    func rememberSelection(_ location: VaultLocation, replacing version: Data?,
                           publication: LocationPublication? = nil) throws -> LocationSnapshot {
        try Self.validate(location)
        guard version == nil || version?.count == 32 else { throw FileAccessFailure.invalidGrant }
        let name = try Self.locationName(location.sourceID)
        let encoded: Data
        do { encoded = try JSONEncoder().encode(location) } catch { throw FileAccessFailure.invalidGrant }
        var record = Self.locationMagic + encoded
        record.append(contentsOf: SHA256.hash(data: record))
        guard record.count <= Self.maxLocationBytes else { throw FileAccessFailure.resourceLimit }
        return try withSourcesForPublication { lease, directory in
            let existing = try Self.readLocation(directory: directory, name: name, sourceID: location.sourceID)
            guard existing?.version == version else { throw FileAccessFailure.conflict }
            let temporary = "location-" + UUID().uuidString + ".pending"
            let fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
            defer { Darwin.close(fd); _ = unlinkat(directory, temporary, 0) }
            try Self.requirePrivateFile(fd)
            try record.withUnsafeBytes { input in
                var offset = 0
                while offset < input.count {
                    let count = Darwin.write(fd, input.baseAddress!.advanced(by: offset), input.count - offset)
                    if count < 0 && errno == EINTR { continue }
                    guard count > 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
                    offset += count
                }
            }
            guard fsync(fd) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
            // Recheck exact observed bytes before the sole metadata replacement.
            guard try Self.readLocation(directory: directory, name: name, sourceID: location.sourceID)?.version == version else {
                throw FileAccessFailure.conflict
            }
            // Serialize, write, hash and fsync outside the caller's Core fence.
            // The optional fence encloses only this sealed namespace operation,
            // with Core publication acquired before the platform lease lock.
            let replace: () throws -> Void = {
                try lease.publish { directory in
                    let result = version == nil
                        ? renameatx_np(directory, temporary, directory, name, UInt32(RENAME_EXCL))
                        : renameat(directory, temporary, directory, name)
                    guard result == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
                }
            }
            if let publication { try publication(replace) } else { try replace() }
            guard fsync(directory) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
            guard let saved = try Self.readLocation(directory: directory, name: name, sourceID: location.sourceID), saved.location == location else {
                throw FileAccessFailure.conflict
            }
            return saved
        }
    }
    func rememberOpenedSource(_ sourceID: Data, publication: LocationPublication? = nil) throws {
        try withSourcesForPublication { lease, directory in
            let name = try Self.locationName(sourceID)
            guard try Self.readLocation(directory: directory, name: name, sourceID: sourceID) != nil else {
                throw FileAccessFailure.notFound
            }
            let previous = (try? Self.readRecentIDs(directory: directory)) ?? []
            let recent = [sourceID] + Array(previous.lazy.filter { $0 != sourceID }.prefix(Self.recentLimit - 1))
            try Self.writeRecentIDs(recent, lease: lease, directory: directory, publication: publication)
        }
    }
    func recentLocations() throws -> [VaultLocation] {
        try withSources { _, directory in
            try Self.readRecentIDs(directory: directory).compactMap { identity in
                try Self.readLocation(directory: directory,
                    name: Self.locationName(identity), sourceID: identity)?.location
            }
        }
    }

    func lastOpenedLocation() throws -> VaultLocation? {
        try lastOpenedSnapshot()?.location
    }

    private func lastOpenedSnapshot(expectedSource: Data? = nil) throws -> LocationSnapshot? {
        try withSources { _, directory in
            guard let identity = try Self.readRecentIDs(directory: directory).first,
                  expectedSource == nil || expectedSource == identity else { return nil }
            return try Self.readLocation(directory: directory, name: Self.locationName(identity), sourceID: identity)
        }
    }
    private static let recentMagic = Data("KLREC001".utf8)
    private static let recentLimit = 10
    private static func readRecentIDs(directory: Int32) throws -> [Data] {
        let fd = openat(directory, "recent.index", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if fd < 0 && errno == ENOENT { return [] }
        guard fd >= 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
        defer { Darwin.close(fd) }
        try requirePrivateFile(fd)
        var bytes = Data(count: 361)
        let size = try bytes.withUnsafeMutableBytes { output -> Int in
            var offset = 0
            while offset < output.count {
                let count = Darwin.read(fd, output.baseAddress!.advanced(by: offset), output.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count >= 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
                if count == 0 { break }; offset += count
            }
            return offset
        }
        guard size >= 40, size <= 360, (size - 40) % 32 == 0 else { throw FileAccessFailure.resourceLimit }
        bytes.count = size
        guard bytes.prefix(8) == recentMagic, Data(SHA256.hash(data: bytes.dropLast(32))) == bytes.suffix(32) else {
            throw FileAccessFailure.invalidGrant
        }
        let identities = stride(from: 8, to: size - 32, by: 32).map { Data(bytes[$0..<$0+32]) }
        guard Set(identities).count == identities.count else { throw FileAccessFailure.invalidGrant }
        return identities
    }
    private static func writeRecentIDs(
        _ identities: [Data],
        lease: NativeWriteDirectoryLease,
        directory: Int32,
        publication: LocationPublication? = nil
    ) throws {
        guard !identities.isEmpty, identities.count <= recentLimit,
              identities.allSatisfy({ $0.count == 32 }) else {
            throw FileAccessFailure.invalidGrant
        }
        var bytes = recentMagic
        for identity in identities { bytes.append(identity) }
        bytes.append(contentsOf: SHA256.hash(data: bytes))
        let temporary = "recent-" + UUID().uuidString + ".pending"
        let fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
        defer { Darwin.close(fd); _ = unlinkat(directory, temporary, 0) }
        try requirePrivateFile(fd)
        try bytes.withUnsafeBytes { input in
            var offset = 0
            while offset < input.count {
                let count = Darwin.write(fd, input.baseAddress!.advanced(by: offset), input.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
                offset += count
            }
        }
        guard fsync(fd) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
        let publish: () throws -> Void = {
            try lease.publish { directory in
                guard renameat(directory, temporary, directory, "recent.index") == 0 else {
                    throw NativeWriteDirectoryAccess.ioFailure(errno)
                }
            }
        }
        if let publication { try publication(publish) } else { try publish() }
        guard fsync(directory) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
    }

    private static func locationName(_ sourceID: Data) throws -> String {
        guard sourceID.count == 32 else { throw FileAccessFailure.invalidGrant }
        return sourceID.map { String(format: "%02x", $0) }.joined() + ".location"
    }
    private static func validate(_ location: VaultLocation) throws {
        let name = Array(location.filename.utf8)
        guard location.sourceID.count == 32, !name.isEmpty, name.count <= 255,
              !name.contains(0), !name.contains(47), location.filename != ".", location.filename != "..",
              !location.readBookmark.isEmpty, location.readBookmark.count <= NativeFileAccess.maxBookmarkBytes,
              location.lastOpened.timeIntervalSince1970.isFinite else { throw FileAccessFailure.invalidGrant }
        if let bookmark = location.writeDirectoryBookmark { _ = try DirectoryWriteBookmark.restore(bookmark) }
    }
    private static func readLocation(directory: Int32, name: String, sourceID: Data) throws -> LocationSnapshot? {
        let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        if fd < 0 && errno == ENOENT { return nil }
        guard fd >= 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
        defer { Darwin.close(fd) }
        try requirePrivateFile(fd)
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
        guard info.st_size > 40, info.st_size <= maxLocationBytes else { throw FileAccessFailure.resourceLimit }
        var bytes = Data(count: Int(info.st_size) + 1)
        let count = try bytes.withUnsafeMutableBytes { output -> Int in
            var offset = 0
            while offset < output.count {
                let count = Darwin.read(fd, output.baseAddress!.advanced(by: offset), output.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count >= 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
                if count == 0 { break }; offset += count
            }
            return offset
        }
        guard count == info.st_size else { throw FileAccessFailure.conflict }
        bytes.removeLast()
        guard bytes.prefix(8) == locationMagic, Data(SHA256.hash(data: bytes.dropLast(32))) == bytes.suffix(32) else {
            throw FileAccessFailure.invalidGrant
        }
        let location: VaultLocation
        do { location = try JSONDecoder().decode(VaultLocation.self, from: bytes.dropFirst(8).dropLast(32)) }
        catch { throw FileAccessFailure.invalidGrant }
        try validate(location)
        guard location.sourceID == sourceID else { throw FileAccessFailure.invalidGrant }
        return LocationSnapshot(location: location, version: Data(SHA256.hash(data: bytes)))
    }

    private static func privateDirectory(parent: Int32, name: String) throws -> Int32 {
        let made = mkdirat(parent, name, 0o700) == 0
        guard made || errno == EEXIST else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
        let fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
        do {
            var info = stat()
            guard fstat(fd, &info) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
            guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(), info.st_mode & 0o077 == 0 else {
                throw FileAccessFailure.invalidGrant
            }
            // Sync even an existing directory, including a previous failed setup.
            guard fsync(fd) == 0, fsync(parent) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
            return fd
        } catch { Darwin.close(fd); throw error }
    }
    private static func requireSameDirectory(_ fd: Int32, access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws {
        var expected = stat()
        guard fstat(fd, &expected) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
        try access.withDirectory(capability) { lease in try lease.withDescriptor { borrowed in
            var actual = stat()
            guard fstat(borrowed, &actual) == 0, expected.st_dev == actual.st_dev, expected.st_ino == actual.st_ino else {
                throw FileAccessFailure.conflict
            }
        } }
    }
    private static func requirePrivateFile(_ fd: Int32) throws {
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_mode & 0o077 == 0, info.st_nlink == 1 else {
            throw FileAccessFailure.invalidGrant
        }
    }
    private static func readIdentity(directory: Int32, name: String, digest: Data) throws -> Data? {
        let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        if fd < 0 && errno == ENOENT { return nil }
        guard fd >= 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
        defer { Darwin.close(fd) }
        try requirePrivateFile(fd)
        var input = Data(count: recordBytes + 1)
        let count = input.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress!, $0.count) }
        guard count == recordBytes else { throw FileAccessFailure.invalidGrant }
        input.removeLast()
        guard input.prefix(8) == magic, input[8..<40] == digest,
              Data(SHA256.hash(data: input.prefix(72))) == input.suffix(32) else { throw FileAccessFailure.invalidGrant }
        return Data(input[40..<72])
    }
}
