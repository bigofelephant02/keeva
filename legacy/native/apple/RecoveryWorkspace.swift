import Foundation
import Darwin
import KeepluneNative

// Platform locators only. Rust remains the authority for draft presence,
// revision, credentials, recovery choices and whether anything is saved.
final class NativeRecoveryWorkspace: @unchecked Sendable {
    let recoveryAccess: NativeWriteDirectoryAccess
    let recovery: WriteDirectoryCapability
    private let sourceAccess: NativeWriteDirectoryAccess
    private let sources: WriteDirectoryCapability
    private let fileBookmarks: any NativeFileBookmarkAccess
    private let directoryGrants: any NativeDirectoryWriteGrantAccess
    private let applicationRoot: URL
    private let applicationRootDevice: dev_t
    private let applicationRootInode: ino_t

    private init(recoveryAccess: NativeWriteDirectoryAccess, recovery: WriteDirectoryCapability,
                 sourceAccess: NativeWriteDirectoryAccess, sources: WriteDirectoryCapability,
                 applicationRoot: URL, rootDevice: dev_t, rootInode: ino_t,
                 fileBookmarks: any NativeFileBookmarkAccess, directoryGrants: any NativeDirectoryWriteGrantAccess) {
        self.fileBookmarks = fileBookmarks
        self.directoryGrants = directoryGrants
        self.recoveryAccess = recoveryAccess; self.recovery = recovery
        self.sourceAccess = sourceAccess; self.sources = sources
        self.applicationRoot = applicationRoot; applicationRootDevice = rootDevice; applicationRootInode = rootInode
    }
    deinit { recoveryAccess.shutdown(); sourceAccess.shutdown() }

    static func openForCurrentApplication(fileBookmarks: any NativeFileBookmarkAccess = SecurityScopedBookmarks(),
                                          directoryGrants: (any NativeDirectoryWriteGrantAccess)? = nil) throws -> NativeRecoveryWorkspace {
        guard let identifier = Bundle.main.bundleIdentifier else { throw FileAccessFailure.invalidGrant }
        let support: URL
        do {
            support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        } catch { throw FileAccessFailure.unavailable }
        return try open(applicationSupport: support, applicationIdentifier: identifier, fileBookmarks: fileBookmarks, directoryGrants: directoryGrants)
    }

    // Resolve the OS-provided applicationSupportDirectory in the calling app.
    // An injected base keeps internal verification out of the user's container.
    // Existing directories are validated, never silently chmod'ed or replaced.
    static func open(applicationSupport: URL, applicationIdentifier: String,
                     fileBookmarks: any NativeFileBookmarkAccess = SecurityScopedBookmarks(),
                                          directoryGrants: (any NativeDirectoryWriteGrantAccess)? = nil) throws -> NativeRecoveryWorkspace {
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
                                               rootDevice: rootInfo.st_dev, rootInode: rootInfo.st_ino, fileBookmarks: fileBookmarks,
                                               directoryGrants: directoryGrants ?? SecurityScopedDirectoryGrants(fileBookmarks: fileBookmarks))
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
        try resolveIdentity(url, create: true, publication: publication)
    }

    private final class RecordDirectory {
        let descriptor: Int32
        let lease: NativeWriteDirectoryLease
        let publication: LocationPublication?
        var failure: Error?

        init(_ descriptor: Int32, _ lease: NativeWriteDirectoryLease, _ publication: LocationPublication?) {
            self.descriptor = descriptor
            self.lease = lease
            self.publication = publication
        }

        func create(_ name: String, _ bytes: UnsafeRawBufferPointer,
                    replacing prior: UnsafeRawBufferPointer? = nil, checkPrior: Bool = false) throws {
            let temporary = "source-" + UUID().uuidString + ".pending"
            let fd = openat(descriptor, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
            defer { Darwin.close(fd); _ = unlinkat(descriptor, temporary, 0) }
            try NativeRecoveryWorkspace.requirePrivateFile(fd)
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
                offset += count
            }
            guard fsync(fd) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
            if checkPrior {
                let expected = prior.map { Data($0) }
                guard try readBytes(name, maximum: max(bytes.count, expected?.count ?? 0)) == expected else {
                    throw FileAccessFailure.conflict
                }
            }
            let publish = {
                try self.lease.publish { directory in
                    let status = prior == nil
                        ? renameatx_np(directory, temporary, directory, name, UInt32(RENAME_EXCL))
                        : renameat(directory, temporary, directory, name)
                    guard status == 0 else {
                        throw NativeWriteDirectoryAccess.ioFailure(errno)
                    }
                }
            }
            if let publication { try publication(publish) } else { try publish() }
            if !checkPrior { try syncDirectory() }
        }

        func syncDirectory() throws {
            guard fsync(descriptor) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
        }

        func moveExclusive(_ from: String, _ to: String) throws {
            let move = {
                try self.lease.publish { directory in
                    guard renameatx_np(directory, from, directory, to, UInt32(RENAME_EXCL)) == 0 else {
                        throw NativeWriteDirectoryAccess.ioFailure(errno)
                    }
                }
            }
            if let publication { try publication(move) } else { try move() }
        }

        func readBytes(_ name: String, maximum: Int) throws -> Data? {
            let fd = openat(descriptor, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            if fd < 0 && errno == ENOENT { return nil }
            guard fd >= 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
            defer { Darwin.close(fd) }
            try NativeRecoveryWorkspace.requirePrivateFile(fd)
            var info = stat()
            guard fstat(fd, &info) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
            guard info.st_size >= 0 && info.st_size <= maximum else { throw FileAccessFailure.resourceLimit }
            var bytes = Data(count: Int(info.st_size) + 1)
            let count = try bytes.withUnsafeMutableBytes { buffer in
                var offset = 0
                while offset < buffer.count {
                    let read = Darwin.read(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                    if read < 0 && errno == EINTR { continue }
                    guard read >= 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
                    if read == 0 { break }
                    offset += read
                }
                return offset
            }
            guard count == info.st_size else { throw FileAccessFailure.conflict }
            bytes.removeLast()
            return bytes
        }

        func read(_ name: String, into output: UnsafeMutableRawBufferPointer) throws -> Bool {
            let fd = openat(descriptor, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            if fd < 0 && errno == ENOENT { return false }
            guard fd >= 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
            defer { Darwin.close(fd) }
            try NativeRecoveryWorkspace.requirePrivateFile(fd)
            var offset = 0
            while offset < output.count {
                let count = Darwin.read(fd, output.baseAddress!.advanced(by: offset), output.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count >= 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
                guard count > 0 else { throw FileAccessFailure.invalidGrant }
                offset += count
            }
            var info = stat()
            guard fstat(fd, &info) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
            guard info.st_size == output.count else { throw FileAccessFailure.invalidGrant }
            guard fsync(descriptor) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
            return true
        }
    }

    func resolveIdentity(_ url: URL, create: Bool, publication: LocationPublication?) throws -> Data {
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost" else {
            throw FileAccessFailure.invalidGrant
        }
        let locator = Data(url.standardizedFileURL.absoluteString.utf8)
        let createRecord: KlCreateSourceRecord = { context, name, data, count in
            guard let context, let name, let data else { return UInt32(KL_INVALID_ARGUMENT) }
            let store = Unmanaged<RecordDirectory>.fromOpaque(context).takeUnretainedValue()
            do {
                try store.create(String(cString: name), UnsafeRawBufferPointer(start: data, count: count))
                return UInt32(KL_OK)
            } catch { store.failure = error; return UInt32(KL_STORAGE_UNAVAILABLE) }
        }
        return try withSourcesForPublication { lease, directory in
            let store = RecordDirectory(directory, lease, publication)
            var identity = Data(count: 32)
            let status = withExtendedLifetime(store) {
                locator.withUnsafeBytes { locator in
                    identity.withUnsafeMutableBytes { identity in
                        kl_resolve_source_identity(locator.bindMemory(to: UInt8.self).baseAddress, locator.count,
                            { context, name, data, count in
                                guard let context, let name, let data else { return UInt32(KL_INVALID_ARGUMENT) }
                                let store = Unmanaged<RecordDirectory>.fromOpaque(context).takeUnretainedValue()
                                do {
                                    let found = try store.read(String(cString: name), into: UnsafeMutableRawBufferPointer(start: data, count: count))
                                    return UInt32(found ? KL_OK : KL_NOT_FOUND)
                                } catch { store.failure = error; return UInt32(KL_STORAGE_UNAVAILABLE) }
                            }, create ? createRecord : nil, Unmanaged.passUnretained(store).toOpaque(),
                            identity.bindMemory(to: UInt8.self).baseAddress)
                    }
                }
            }
            if let failure = store.failure { throw failure }
            switch status {
            case UInt32(KL_OK): return identity
            case UInt32(KL_INVALID_ARGUMENT): throw FileAccessFailure.invalidGrant
            case UInt32(KL_RESOURCE_LIMIT): throw FileAccessFailure.resourceLimit
            case UInt32(KL_NOT_FOUND), UInt32(KL_CONFLICT): throw FileAccessFailure.conflict
            default: throw FileAccessFailure.unavailable
            }
        }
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

    struct VaultLocation: Equatable, Sendable {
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
    func location(sourceID: Data) throws -> LocationSnapshot? {
        try locations(KL_LOCATION_LOOKUP, sourceID: sourceID).first
    }

    struct RecentReadSelection: Sendable { let url: URL; let bookmark: Data }

    func recentReadSelection(sourceID: Data, publication: LocationPublication? = nil) throws -> RecentReadSelection {
        guard let snapshot = try locations(KL_LOCATION_RECENT, sourceID: sourceID).first else {
            throw FileAccessFailure.notFound
        }
        return try readSelection(snapshot, publication: publication)
    }

    func setRecentAccess(sourceID: Data, retained: Bool, publication: LocationPublication? = nil) throws {
        _ = try locations(retained ? KL_LOCATION_RETAIN : KL_LOCATION_DETACH, sourceID: sourceID, publication: publication)
    }

    private final class BookmarkIssuance {
        let backend: any NativeFileBookmarkAccess
        let url: URL
        var result: Result<Data, Error>?

        init(_ backend: any NativeFileBookmarkAccess, _ url: URL) {
            self.backend = backend
            self.url = url
        }
    }

    static func issueFileReference(_ backend: any NativeFileBookmarkAccess, for url: URL,
                                   writableEligible: Bool) throws -> Data {
        let issuance = BookmarkIssuance(backend, url)
        let status = withExtendedLifetime(issuance) {
            kl_issue_file_reference(writableEligible, { context, writable in
                guard let context else { return UInt32(KL_REF_INVALID) }
                let call = Unmanaged<BookmarkIssuance>.fromOpaque(context).takeUnretainedValue()
                do {
                    call.result = .success(try call.backend.issueBookmark(for: call.url,
                        permission: writable ? .readWrite : .readOnly))
                    return UInt32(KL_REF_OK)
                } catch {
                    call.result = .failure(error)
                    return UInt32(KL_REF_UNAVAILABLE)
                }
            }, Unmanaged.passUnretained(issuance).toOpaque())
        }
        guard let result = issuance.result else { throw FileAccessFailure.unavailable }
        let bookmark = try result.get()
        guard status == KL_REF_OK else { throw FileAccessFailure.unavailable }
        return bookmark
    }

    // Only OS grants and their URLs cross this adapter. Rust decides whether
    // to retry through a directory grant, compare identity or persist a refresh.
    private final class ReferenceRead {
        let workspace: NativeRecoveryWorkspace
        let snapshot: LocationSnapshot
        let publication: LocationPublication?
        var selection: RecentReadSelection?
        var failure: Error?

        init(_ workspace: NativeRecoveryWorkspace, _ snapshot: LocationSnapshot, _ publication: LocationPublication?) {
            self.workspace = workspace
            self.snapshot = snapshot
            self.publication = publication
        }

        func perform(_ step: UInt32, _ facts: UnsafeMutablePointer<KlGrantFacts>) throws {
            let location = snapshot.location
            switch step {
            case UInt32(KL_REF_RESOLVE):
                let read = try workspace.fileBookmarks.resolve(location.readBookmark)
                selection = RecentReadSelection(url: read.url, bookmark: location.readBookmark)
                facts.pointee.stale = read.stale
                facts.pointee.filename_matches = read.url.lastPathComponent == location.filename
            case UInt32(KL_REF_RESOLVE_ALTERNATE):
                guard let stored = location.writeDirectoryBookmark else { throw FileAccessFailure.staleBookmark }
                let bookmark = try workspace.directoryGrants.restoreBookmark(stored)
                let read = try workspace.directoryGrants.issueChildReadBookmark(bookmark, filename: location.filename)
                selection = RecentReadSelection(url: read.url, bookmark: read.bookmark)
                facts.pointee.filename_matches = read.url.lastPathComponent == location.filename
            case UInt32(KL_REF_LOOKUP), UInt32(KL_REF_IDENTIFY):
                guard let selection else { throw FileAccessFailure.unavailable }
                let identity = try workspace.resolveIdentity(selection.url, create: step == UInt32(KL_REF_IDENTIFY),
                    publication: publication)
                _ = withUnsafeMutableBytes(of: &facts.pointee.identity) { output in
                    identity.copyBytes(to: output.bindMemory(to: UInt8.self))
                }
            case UInt32(KL_REF_REFRESH):
                guard let url = selection?.url else { throw FileAccessFailure.unavailable }
                let bookmarks = workspace.fileBookmarks
                guard bookmarks.start(url) else { throw FileAccessFailure.staleBookmark }
                defer { bookmarks.stop(url) }
                let observation = try NativeFileAccess.readBounded(url).observation
                let writable = NativeFileAccess.canOpenForWriting(url, matching: observation)
                let bookmark = try NativeRecoveryWorkspace.issueFileReference(bookmarks, for: url, writableEligible: writable)
                let refreshed = try bookmarks.resolve(bookmark)
                guard !refreshed.stale, refreshed.url.standardizedFileURL == url.standardizedFileURL else {
                    throw FileAccessFailure.staleBookmark
                }
                selection = RecentReadSelection(url: url, bookmark: bookmark)
            case UInt32(KL_REF_REMEMBER):
                guard let selection else { throw FileAccessFailure.unavailable }
                try workspace.refreshReadReference(sourceID: location.sourceID, bookmark: selection.bookmark,
                    replacing: snapshot.version, publication: publication)
            default:
                throw FileAccessFailure.invalidGrant
            }
        }

        func failed(_ error: Error) -> UInt32 {
            failure = error
            guard let issue = error as? FileAccessFailure else { return UInt32(KL_REF_OTHER) }
            switch issue {
            case .invalidGrant: return UInt32(KL_REF_INVALID)
            case .staleBookmark: return UInt32(KL_REF_STALE)
            case .notFound: return UInt32(KL_REF_MISSING)
            case .unavailable: return UInt32(KL_REF_UNAVAILABLE)
            case .conflict: return UInt32(KL_REF_CONFLICT)
            default: return UInt32(KL_REF_OTHER)
            }
        }
    }

    private func readSelection(_ snapshot: LocationSnapshot, publication: LocationPublication?) throws -> RecentReadSelection {
        let read = ReferenceRead(self, snapshot, publication)
        let identity = snapshot.location.sourceID
        guard identity.count == 32 else { throw FileAccessFailure.invalidGrant }
        let code = withExtendedLifetime(read) {
            identity.withUnsafeBytes { bytes in
                kl_reopen_saved_reference(bytes.bindMemory(to: UInt8.self).baseAddress,
                    snapshot.location.writeDirectoryBookmark != nil, { raw, step, facts in
                        guard let raw, let facts else { return UInt32(KL_REF_INVALID) }
                        let read = Unmanaged<ReferenceRead>.fromOpaque(raw).takeUnretainedValue()
                        read.failure = nil
                        do {
                            try read.perform(step, facts)
                            return UInt32(KL_REF_OK)
                        } catch { return read.failed(error) }
                    }, Unmanaged.passUnretained(read).toOpaque())
            }
        }
        switch code {
        case UInt32(KL_REF_OK):
            guard let selection = read.selection else { throw FileAccessFailure.unavailable }
            return selection
        case UInt32(KL_REF_STALE): throw FileAccessFailure.staleBookmark
        case UInt32(KL_REF_CONFLICT): throw FileAccessFailure.conflict
        case UInt32(KL_REF_INVALID): throw FileAccessFailure.invalidGrant
        default: throw read.failure ?? FileAccessFailure.unavailable
        }
    }

    // Caller passes freshly selected OS bookmarks. This method never constructs
    // a write bookmark from a read grant. Stale metadata is not silently replaced.
    typealias LocationPublication = (_ action: () throws -> Void) throws -> Void

    @discardableResult
    func rememberSelection(_ location: VaultLocation, replacing version: Data?,
                           publication: LocationPublication? = nil) throws -> LocationSnapshot {
        guard let saved = try locations(KL_LOCATION_REMEMBER, sourceID: location.sourceID, version: version,
                                        fields: (location.filename, location.readBookmark, location.writeDirectoryBookmark, location.lastOpened), publication: publication).first else {
            throw FileAccessFailure.conflict
        }
        return saved
    }

    func refreshReadReference(sourceID: Data, bookmark: Data, replacing version: Data,
                              publication: LocationPublication?) throws {
        _ = try locations(KL_LOCATION_REFRESH_READ, sourceID: sourceID, version: version,
                          fields: (nil, bookmark, nil, nil), publication: publication)
    }

    func recordOpenedFile(sourceID: Data, filename: String, readBookmark: Data,
                          selectedDirectoryBookmark: Data?, replacing version: Data?,
                          publication: LocationPublication?) throws {
        _ = try locations(KL_LOCATION_OPENED, sourceID: sourceID, version: version,
                          fields: (filename, readBookmark, selectedDirectoryBookmark, Date()), publication: publication)
    }

    var metadataDirectory: URL { applicationRoot }

    func legacyRecentLocations() throws -> [VaultLocation] {
        try locations(KL_LOCATION_LEGACY).map(\.location)
    }

    private final class LocationReadback {
        let directory: RecordDirectory
        var snapshots = [LocationSnapshot]()
        var failure: Error?
        init(_ directory: RecordDirectory) { self.directory = directory }

        static func effect(_ context: UnsafeMutableRawPointer?, _ run: (LocationReadback) throws -> UInt32) -> UInt32 {
            guard let context else { return UInt32(KL_INVALID_ARGUMENT) }
            let store = Unmanaged<LocationReadback>.fromOpaque(context).takeUnretainedValue()
            do { return try run(store) } catch {
                store.failure = error
                return UInt32(KL_STORAGE_UNAVAILABLE)
            }
        }
    }

    private func locations(_ operation: Int, sourceID: Data? = nil, version: Data? = nil,
                           fields: (filename: String?, read: Data, write: Data?, opened: Date?)? = nil, publication: LocationPublication? = nil) throws -> [LocationSnapshot] {
        guard (sourceID == nil || sourceID?.count == 32) && (version == nil || version?.count == 32) else {
            throw FileAccessFailure.invalidGrant
        }
        return try withSourcesForPublication { lease, fd in
            let store = LocationReadback(RecordDirectory(fd, lease, publication))
            var ports = KlLocationStore()
            ports.read = { context, name, output, capacity, size in
                LocationReadback.effect(context) { store in
                    guard let name, let output, let size else { return UInt32(KL_INVALID_ARGUMENT) }
                    guard let bytes = try store.directory.readBytes(String(cString: name), maximum: capacity) else {
                        return UInt32(KL_NOT_FOUND)
                    }
                    bytes.copyBytes(to: output, count: bytes.count)
                    size.pointee = bytes.count
                    return UInt32(KL_OK)
                }
            }
            ports.replace = { context, name, expected, oldCount, value, count in
                LocationReadback.effect(context) { store in
                    guard let name, let value else { return UInt32(KL_INVALID_ARGUMENT) }
                    try store.directory.create(String(cString: name), UnsafeRawBufferPointer(start: value, count: count),
                        replacing: expected.map { UnsafeRawBufferPointer(start: $0, count: oldCount) }, checkPrior: true)
                    return UInt32(KL_OK)
                }
            }
            ports.move_exclusive = { context, from, to in
                LocationReadback.effect(context) { store in
                    guard let from, let to else { return UInt32(KL_INVALID_ARGUMENT) }
                    try store.directory.moveExclusive(String(cString: from), String(cString: to))
                    return UInt32(KL_OK)
                }
            }
            ports.sync_directory = { context in
                LocationReadback.effect(context) { store in try store.directory.syncDirectory(); return UInt32(KL_OK) }
            }
            ports.emit = { context, identity, fields, digest in
                LocationReadback.effect(context) { store in
                    guard let identity, let fields = fields?.pointee, let digest, let name = fields.filename,
                          let read = fields.read_grant,
                          let filename = String(bytes: UnsafeBufferPointer(start: name, count: fields.filename_length), encoding: .utf8)
                    else { return UInt32(KL_INVALID_ARGUMENT) }
                    let location = VaultLocation(sourceID: Data(bytes: identity, count: 32), filename: filename,
                        readBookmark: Data(bytes: read, count: fields.read_length),
                        writeDirectoryBookmark: fields.write_grant.map { Data(bytes: $0, count: fields.write_length) },
                        lastOpened: Date(timeIntervalSinceReferenceDate: fields.opened))
                    store.snapshots.append(LocationSnapshot(location: location, version: Data(bytes: digest, count: 32)))
                    return UInt32(KL_OK)
                }
            }
            let status: UInt32 = withExtendedLifetime(store) {
                (sourceID ?? Data()).withUnsafeBytes { id in
                    (version ?? Data()).withUnsafeBytes { old in
                        func invoke(_ fields: UnsafePointer<KlLocationFields>?) -> UInt32 {
                            kl_source_locations(UInt32(operation), id.isEmpty ? nil : id.bindMemory(to: UInt8.self).baseAddress,
                                old.isEmpty ? nil : old.bindMemory(to: UInt8.self).baseAddress,
                                fields, &ports, Unmanaged.passUnretained(store).toOpaque())
                        }
                        guard let fields else { return invoke(nil) }
                        return Data((fields.filename ?? "").utf8).withUnsafeBytes { name in
                            fields.read.withUnsafeBytes { read in
                                (fields.write ?? Data()).withUnsafeBytes { write in
                                    var input = KlLocationFields(filename: fields.filename == nil ? nil : name.bindMemory(to: UInt8.self).baseAddress,
                                        filename_length: name.count, read_grant: read.bindMemory(to: UInt8.self).baseAddress,
                                        read_length: read.count, write_grant: fields.write == nil ? nil : write.bindMemory(to: UInt8.self).baseAddress,
                                        write_length: write.count, opened: fields.opened?.timeIntervalSinceReferenceDate ?? 0)
                                    return invoke(&input)
                                }
                            }
                        }
                    }
                }
            }
            if let failure = store.failure { throw failure }
            switch status {
            case UInt32(KL_OK): return store.snapshots
            case UInt32(KL_CONFLICT): throw FileAccessFailure.conflict
            case UInt32(KL_NOT_FOUND): throw FileAccessFailure.notFound
            case UInt32(KL_RESOURCE_LIMIT): throw FileAccessFailure.resourceLimit
            case UInt32(KL_INVALID_ARGUMENT): throw FileAccessFailure.invalidGrant
            default: throw FileAccessFailure.unavailable
            }
        }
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
}
