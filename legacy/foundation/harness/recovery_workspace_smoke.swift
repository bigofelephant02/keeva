import Foundation
import Darwin
import CryptoKit
import KeepluneNative

private enum Failed: Error { case invariant(Int) }
private func check(_ condition: Bool, line: Int = #line) throws { if !condition { throw Failed.invariant(line) } }
private func refuses(_ body: () throws -> Void) throws {
    do { try body() } catch is FileAccessFailure { return }
    throw Failed.invariant(#line)
}
private let appID = "dev.keeplune.synthetic-workspace"
private func workspace(_ root: URL) throws -> NativeRecoveryWorkspace {
    try .open(applicationSupport: root, applicationIdentifier: appID)
}
private func records(_ root: URL) throws -> [URL] {
    try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent(appID + "/Sources"), includingPropertiesForKeys: nil).filter { $0.pathExtension == "source" }
}
private final class ReadOnlyBookmarks: NativeFileBookmarkAccess, @unchecked Sendable {
    private(set) var requests: [FileBookmarkPermission] = []
    func issueBookmark(for url: URL, permission: FileBookmarkPermission) throws -> Data {
        requests.append(permission)
        guard permission == .readOnly else { throw FileAccessFailure.permissionDenied }
        return Data("synthetic-read-bookmark".utf8)
    }
    func resolve(_ bookmark: Data) throws -> (url: URL, stale: Bool) { throw FileAccessFailure.invalidGrant }
    func start(_ url: URL) -> Bool { false }
    func stop(_ url: URL) {}
}

@main
struct RecoveryWorkspaceSmoke {
    static func main() {
        do {
            if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "cold" {
                let root = URL(fileURLWithPath: CommandLine.arguments[2])
                try check(Data(contentsOf: root.appendingPathComponent(".synthetic-workspace")) == Data("synthetic-only\n".utf8))
                let store = try workspace(root)
                let id = try store.sourceIdentity(forVaultAt: root.appendingPathComponent("合成 密码🌙.kdbx"))
                let location = try store.location(sourceID: id)
                try check(location?.location.filename == "合成 密码🌙.kdbx" && location?.location.readBookmark == Data("synthetic-read-updated".utf8))
                try check(store.legacyRecentLocations().first?.sourceID == id)
                FileHandle.standardOutput.write(id)
                return
            }
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("keeplune-workspace-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: root) }
            try Data("synthetic-only\n".utf8).write(to: root.appendingPathComponent(".synthetic-workspace"))
            let vault = root.appendingPathComponent("合成 密码🌙.kdbx")
            let readOnly = ReadOnlyBookmarks()
            let bookmark = try NativeRecoveryWorkspace.issueFileReference(readOnly, for: vault, writableEligible: true)
            try check(bookmark == Data("synthetic-read-bookmark".utf8) && readOnly.requests == [.readWrite, .readOnly])
            let noWrite = ReadOnlyBookmarks()
            _ = try NativeRecoveryWorkspace.issueFileReference(noWrite, for: vault, writableEligible: false)
            try check(noWrite.requests == [.readOnly])
            let store = try workspace(root), identity = try store.sourceIdentity(forVaultAt: vault)
            try check(identity.count == 32)
            // Independently reproduce the original Swift record and locator
            // encoding, including normalization and percent-escaped Unicode.
            let digest = Data(SHA256.hash(data: Data(vault.standardizedFileURL.absoluteString.utf8)))
            var legacy = Data("KLSRC001".utf8) + digest + identity
            legacy.append(contentsOf: SHA256.hash(data: legacy))
            let record = root.appendingPathComponent(appID + "/Sources/" +
                digest.map { String(format: "%02x", $0) }.joined() + ".source")
            try check(Data(contentsOf: record) == legacy)

            // Pure app-private quick metadata capabilities are sibling
            // directories, never entries in the recovery/source catalogues.
            var borrowedJournal: Int32 = -1, borrowedConfiguration: Int32 = -1
            try store.withQuickUnlockDirectories { journal, configuration in
                borrowedJournal = journal; borrowedConfiguration = configuration
                var j = stat(), c = stat()
                try check(fstat(journal, &j) == 0 && fstat(configuration, &c) == 0)
                try check(j.st_mode & 0o7777 == 0o700 && c.st_mode & 0o7777 == 0o700)
                try check(j.st_uid == getuid() && c.st_uid == getuid() && j.st_ino != c.st_ino)
            }
            try check(fcntl(borrowedJournal, F_GETFD) == -1 && errno == EBADF)
            try check(fcntl(borrowedConfiguration, F_GETFD) == -1 && errno == EBADF)
            let quick = root.appendingPathComponent(appID + "/QuickUnlockJournal")
            let heldQuick = root.appendingPathComponent(appID + "/HeldQuickUnlockJournal")
            try check(chmod(quick.path, 0o755) == 0)
            try refuses { try store.withQuickUnlockDirectories { _, _ in () } }
            try check(chmod(quick.path, 0o700) == 0)
            try FileManager.default.moveItem(at: quick, to: heldQuick)
            try FileManager.default.createSymbolicLink(at: quick, withDestinationURL: heldQuick)
            try refuses { try store.withQuickUnlockDirectories { _, _ in () } }
            try FileManager.default.removeItem(at: quick)
            try FileManager.default.moveItem(at: heldQuick, to: quick)
            try check(FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(appID + "/Recovery").path).isEmpty)
            try check(store.sourceIdentity(forVaultAt: root.appendingPathComponent("sub/../合成 密码🌙.kdbx")) == identity)
            let other = try store.sourceIdentity(forVaultAt: root.appendingPathComponent("different.kdbx"))
            try check(other != identity)
            // A missing prior locator must stop post-save refresh before any OS
            // bookmark or publication callbacks.
            var readCalls = 0
            let missing = identity.withUnsafeBytes { id in
                kl_refresh_saved_reference(id.bindMemory(to: UInt8.self).baseAddress, { ctx, step, facts in
                    guard let ctx, let facts, step == UInt32(KL_REF_READ_LOCATION) else { return UInt32(KL_REF_INVALID) }
                    ctx.assumingMemoryBound(to: Int.self).pointee += 1
                    facts.pointee.filename_matches = false
                    return UInt32(KL_REF_OK)
                }, &readCalls)
            }
            try check(missing == UInt32(KL_REF_CONFLICT) && readCalls == 1)

            // Import an independent, pre-Rust locator without upgrading its grant
            // or changing the version used for later compare-and-replace.
            let legacyName = other.map { String(format: "%02x", $0) }.joined() + ".location.detached"
            let legacyURL = root.appendingPathComponent(appID + "/Sources/" + legacyName)
            let legacyRead = Data("synthetic-legacy-read".utf8)
            let opened = Date(timeIntervalSinceReferenceDate: 123_456.125)
            let fields: [String: Any] = ["sourceID": other.base64EncodedString(),
                "filename": "不同.kdbx", "readBookmark": legacyRead.base64EncodedString(),
                "lastOpened": opened.timeIntervalSinceReferenceDate]
            var oldBytes = Data("KLLOC001".utf8)
            oldBytes.append(try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]))
            oldBytes.append(contentsOf: SHA256.hash(data: oldBytes))
            try oldBytes.write(to: legacyURL)
            try check(chmod(legacyURL.path, 0o600) == 0)
            for locator in ["/合成目录/口令.kdbx", "content://dev.synthetic/资料%2F密码"] {
                let bytes = Data(locator.utf8)
                var key = Data(count: 32)
                let status = bytes.withUnsafeBytes { source in
                    key.withUnsafeMutableBytes { output in
                        kl_document_recovery_identity(source.bindMemory(to: UInt8.self).baseAddress,
                            source.count, output.bindMemory(to: UInt8.self).baseAddress)
                    }
                }
                try check(status == UInt32(KL_OK) && key == Data(SHA256.hash(data: bytes)))
            }
            let old = try store.location(sourceID: other)
            try check(old?.version == Data(SHA256.hash(data: oldBytes)) && old?.location.lastOpened == opened)
            try check(old?.location.filename == "不同.kdbx" && old?.location.readBookmark == legacyRead)
            try check(old?.location.writeDirectoryBookmark == nil && Data(contentsOf: legacyURL) == oldBytes)

            try Data("synthetic-cipher-before".utf8).write(to: vault)
            try Data("synthetic-cipher-after".utf8).write(to: vault, options: .atomic)
            try check(store.sourceIdentity(forVaultAt: vault) == identity)
            try check(store.location(sourceID: identity) == nil)
            let location = NativeRecoveryWorkspace.VaultLocation(sourceID: identity, filename: vault.lastPathComponent,
                readBookmark: Data("synthetic-read".utf8), writeDirectoryBookmark: nil, lastOpened: Date())
            let selected = try store.rememberSelection(location, replacing: nil)
            try check(selected.location == location && selected.version.count == 32)
            try store.setRecentAccess(sourceID: identity, retained: true)
            // A broken read bookmark without an independently selected write
            // directory must not manufacture new filesystem authority.
            try refuses { _ = try store.recentReadSelection(sourceID: identity) }
            try check(store.location(sourceID: identity)?.version == selected.version)
            try refuses { _ = try store.rememberSelection(location, replacing: nil) }
            let writeBookmark = try DirectoryWriteBookmark.restore(Data("keeplune-directory-write-v1\0synthetic-write".utf8))
            for unsafeName in ["", ".", "..", "../vault.kdbx", "nested/vault.kdbx", "vault\0.kdbx"] {
                let grants = SecurityScopedDirectoryGrants()
                try refuses { _ = try grants.regularChildURL(writeBookmark, filename: unsafeName) }
                try refuses { _ = try grants.issueChildReadBookmark(writeBookmark, filename: unsafeName) }
            }
            let refreshed = NativeRecoveryWorkspace.VaultLocation(sourceID: identity, filename: vault.lastPathComponent,
                readBookmark: Data("synthetic-read-updated".utf8), writeDirectoryBookmark: writeBookmark.storedData(), lastOpened: Date())
            var publicationCalls = 0
            try refuses {
                _ = try store.rememberSelection(refreshed, replacing: selected.version, publication: { _ in
                    publicationCalls += 1
                    throw FileAccessFailure.revoked
                })
            }
            try check(publicationCalls == 1 && store.location(sourceID: identity)?.version == selected.version)
            let sourceDirectory = root.appendingPathComponent(appID + "/Sources")
            try check(!FileManager.default.contentsOfDirectory(atPath: sourceDirectory.path).contains {
                $0.hasPrefix("location-") && $0.hasSuffix(".pending")
            })
            var updated = try store.rememberSelection(refreshed, replacing: selected.version, publication: { action in
                publicationCalls += 1
                try action()
            })
            try check(publicationCalls == 2)
            try check(updated.version != selected.version && store.location(sourceID: identity)?.location == refreshed)
            try refuses { _ = try store.rememberSelection(location, replacing: selected.version) }
            try check(store.location(sourceID: identity)?.location == refreshed)
            // Legacy history remains importable and is never rewritten by the host.
            let recentPath = root.appendingPathComponent(appID + "/Sources/recent.index")
            var validRecent = Data("KLREC001".utf8)
            validRecent.append(identity)
            validRecent.append(contentsOf: SHA256.hash(data: validRecent))
            try validRecent.write(to: recentPath)
            try check(chmod(recentPath.path, 0o600) == 0)
            try check(store.legacyRecentLocations() == [refreshed])
            try store.setRecentAccess(sourceID: identity, retained: false)
            try store.setRecentAccess(sourceID: identity, retained: false)
            try check(store.legacyRecentLocations().isEmpty)
            try check(store.location(sourceID: identity)?.version == updated.version)
            // A bookmark refresh updates the recovery locator without restoring recent access.
            updated = try store.rememberSelection(refreshed, replacing: updated.version)
            try check(store.legacyRecentLocations().isEmpty)
            try store.setRecentAccess(sourceID: identity, retained: true)
            try check(store.legacyRecentLocations() == [refreshed])
            var damagedRecent = validRecent
            damagedRecent[8] ^= 1
            try damagedRecent.write(to: recentPath)
            try refuses { _ = try store.legacyRecentLocations() }
            updated = try store.rememberSelection(refreshed, replacing: updated.version)
            try check(Data(contentsOf: recentPath) == damagedRecent)
            let outsideRecent = root.appendingPathComponent("outside-recent")
            try validRecent.write(to: outsideRecent)
            try FileManager.default.removeItem(at: recentPath)
            try FileManager.default.createSymbolicLink(at: recentPath, withDestinationURL: outsideRecent)
            try refuses { _ = try store.legacyRecentLocations() }
            try check(Data(contentsOf: outsideRecent) == validRecent)
            try FileManager.default.removeItem(at: recentPath)
            try validRecent.write(to: recentPath)
            try check(chmod(recentPath.path, 0o600) == 0)
            let locationPath = root.appendingPathComponent(appID + "/Sources/" + identity.map { String(format: "%02x", $0) }.joined() + ".location")
            let validLocation = try Data(contentsOf: locationPath)
            var damagedLocation = validLocation; damagedLocation[8] ^= 1; try damagedLocation.write(to: locationPath)
            try refuses { _ = try store.location(sourceID: identity) }
            try refuses { _ = try store.rememberSelection(location, replacing: updated.version) }
            try check(Data(contentsOf: locationPath) == damagedLocation)
            try validLocation.write(to: locationPath)
            try check(chmod(locationPath.path, 0o600) == 0)
            let oversize = Darwin.open(locationPath.path, O_WRONLY | O_CLOEXEC)
            try check(oversize >= 0 && ftruncate(oversize, 3 * 1024 * 1024 + 1) == 0); Darwin.close(oversize)
            try refuses { _ = try store.location(sourceID: identity) }
            try validLocation.write(to: locationPath)
            try check(chmod(locationPath.path, 0o600) == 0)
            let copiedLocation = root.appendingPathComponent(appID + "/Sources/" + other.map { String(format: "%02x", $0) }.joined() + ".location")
            try validLocation.write(to: copiedLocation)
            try check(chmod(copiedLocation.path, 0o600) == 0)
            try refuses { _ = try store.location(sourceID: other) }
            try FileManager.default.removeItem(at: copiedLocation)
            let newerBookmark = Data("synthetic-read-renewed".utf8)
            try refuses {
                try store.refreshReadReference(sourceID: identity, bookmark: newerBookmark,
                                               replacing: selected.version, publication: nil)
            }
            try check(store.location(sourceID: identity)?.version == updated.version)
            try store.refreshReadReference(sourceID: identity, bookmark: newerBookmark,
                                           replacing: updated.version, publication: nil)
            let renewed = try store.location(sourceID: identity)
            try check(renewed?.location.readBookmark == newerBookmark)
            try check(renewed?.location.writeDirectoryBookmark == refreshed.writeDirectoryBookmark)
            try check(renewed?.location.filename == refreshed.filename && renewed?.location.lastOpened == refreshed.lastOpened)
            try store.recordOpenedFile(sourceID: identity, filename: vault.lastPathComponent,
                                       readBookmark: legacyRead, selectedDirectoryBookmark: nil,
                                       replacing: renewed?.version, publication: nil)
            let newlyOpened = try store.location(sourceID: identity)
            try check(newlyOpened?.location.readBookmark == legacyRead)
            try check(newlyOpened?.location.writeDirectoryBookmark == refreshed.writeDirectoryBookmark)
            _ = try store.rememberSelection(refreshed, replacing: newlyOpened?.version)
            let children = try (0..<4).map { _ -> (Process, Pipe) in
                let child = Process(), pipe = Pipe()
                child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
                child.arguments = ["cold", root.path]; child.standardOutput = pipe; child.standardError = FileHandle.nullDevice
                try child.run(); return (child, pipe)
            }
            var succeeded = 0
            for (child, pipe) in children {
                let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
                child.waitUntilExit()
                if child.terminationStatus == 0 { try check(data == identity); succeeded += 1 }
                else { try check(data.isEmpty) } // A nonblocking lock may refuse contention.
            }
            try check(succeeded > 0)
            // Sequential fresh process must always reopen the same mapping.
            let cold = Process(), output = Pipe()
            cold.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]); cold.arguments = ["cold", root.path]
            cold.standardOutput = output; cold.standardError = FileHandle.nullDevice; try cold.run()
            let reopened = try output.fileHandleForReading.readToEnd(); cold.waitUntilExit()
            try check(cold.terminationStatus == 0 && reopened == identity)
            let sources = root.appendingPathComponent(appID + "/Sources"), recovery = root.appendingPathComponent(appID + "/Recovery")
            for folder in [root.appendingPathComponent(appID), sources, recovery] {
                var info = stat(); try check(lstat(folder.path, &info) == 0 && info.st_mode & 0o077 == 0)
            }
            let lock = Darwin.open(sources.appendingPathComponent("source.lock").path, O_RDWR | O_CLOEXEC)
            try check(lock >= 0 && flock(lock, LOCK_EX | LOCK_NB) == 0)
            try refuses { _ = try store.sourceIdentity(forVaultAt: vault) }
            _ = flock(lock, LOCK_UN); Darwin.close(lock)
            let files = try records(root)
            try check(files.count == 2)
            let damaged = files[0], before = try Data(contentsOf: damaged)
            var invalid = before; invalid[40] ^= 1; try invalid.write(to: damaged)
            // Whichever mapping was damaged must not be replaced or regenerated.
            let matching = before[8..<40] == Data(SHA256.hash(data: Data(vault.standardizedFileURL.absoluteString.utf8))) ? vault : root.appendingPathComponent("different.kdbx")
            try refuses { _ = try store.sourceIdentity(forVaultAt: matching) }
            try check(Data(contentsOf: damaged) == invalid)
            try before.write(to: damaged)
            try check(chmod(damaged.path, 0o644) == 0)
            try refuses { _ = try store.sourceIdentity(forVaultAt: matching) }
            try check(chmod(damaged.path, 0o600) == 0)
            let outside = root.appendingPathComponent("outside-record")
            try before.write(to: outside); try FileManager.default.removeItem(at: damaged)
            try FileManager.default.createSymbolicLink(at: damaged, withDestinationURL: outside)
            try refuses { _ = try store.sourceIdentity(forVaultAt: matching) }
            try check(Data(contentsOf: outside) == before)
            try FileManager.default.removeItem(at: damaged); try before.write(to: damaged)
            try check(chmod(damaged.path, 0o600) == 0)
            let alias = root.appendingPathComponent("record-alias")
            try check(link(damaged.path, alias.path) == 0)
            try refuses { _ = try store.sourceIdentity(forVaultAt: matching) }
            try FileManager.default.removeItem(at: alias)
            try check(chmod(recovery.path, 0o755) == 0)
            try refuses { _ = try workspace(root) }
            try refuses { try store.recoveryAccess.withDirectory(store.recovery) { _ in () } }
            try check(chmod(recovery.path, 0o700) == 0)
            // Replace directory: the old capability cannot follow it to a new inode.
            let retained = root.appendingPathComponent(appID + "/RetainedRecovery")
            try FileManager.default.moveItem(at: recovery, to: retained)
            try FileManager.default.createDirectory(at: recovery, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            try refuses { try store.recoveryAccess.withDirectory(store.recovery) { _ in () } }
            let fresh = try workspace(root)
            try check(fresh.sourceIdentity(forVaultAt: vault) == identity)
            try fresh.recoveryAccess.withDirectory(fresh.recovery) { _ in () }
            try FileManager.default.removeItem(at: recovery)
            try FileManager.default.createSymbolicLink(at: recovery, withDestinationURL: retained)
            try refuses { _ = try workspace(root) }
            try refuses { _ = try NativeRecoveryWorkspace.open(applicationSupport: root, applicationIdentifier: "../escape") }
            print("PASS: private workspace, durable source identity, fresh-process reuse, bounded bookmarks, stale-update/damage refusal and permission/link/replacement/lock refusal")
        } catch {
            if case Failed.invariant(let line) = error { fputs("Synthetic recovery workspace invariant at line \(line)\n", stderr) }
            else { fputs("Synthetic recovery workspace refused\n", stderr) }
            exit(1)
        }
    }
}
