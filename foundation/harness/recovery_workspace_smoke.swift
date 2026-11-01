import Foundation
import Darwin
import CryptoKit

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
                try check(store.recentLocations().first?.sourceID == id)
                FileHandle.standardOutput.write(id)
                return
            }
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("keeplune-workspace-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: root) }
            try Data("synthetic-only\n".utf8).write(to: root.appendingPathComponent(".synthetic-workspace"))
            let vault = root.appendingPathComponent("合成 密码🌙.kdbx")
            let store = try workspace(root), identity = try store.sourceIdentity(forVaultAt: vault)
            try check(identity.count == 32)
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
            try Data("synthetic-cipher-before".utf8).write(to: vault)
            try Data("synthetic-cipher-after".utf8).write(to: vault, options: .atomic)
            try check(store.sourceIdentity(forVaultAt: vault) == identity)
            try check(store.location(sourceID: identity) == nil)
            let location = NativeRecoveryWorkspace.VaultLocation(sourceID: identity, filename: vault.lastPathComponent,
                readBookmark: Data("synthetic-read".utf8), writeDirectoryBookmark: nil, lastOpened: Date())
            let selected = try store.rememberSelection(location, replacing: nil)
            try check(selected.location == location && selected.version.count == 32)
            // A broken read bookmark without an independently selected write
            // directory must not manufacture new filesystem authority.
            try refuses { _ = try store.recentReadSelection(sourceID: identity) }
            try check(store.location(sourceID: identity)?.version == selected.version)
            try refuses { _ = try store.rememberSelection(location, replacing: nil) }
            let writeBookmark = try DirectoryWriteBookmark.restore(Data("keeplune-directory-write-v1\0synthetic-write".utf8))
            for unsafeName in ["", ".", "..", "../vault.kdbx", "nested/vault.kdbx", "vault\0.kdbx"] {
                try refuses { _ = try writeBookmark.currentReadSelection(filename: unsafeName) }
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
            // Recent list is ordered, bounded, deduplicated and persistent.
            for index in 1...12 {
                _ = try store.rememberSelection(.init(sourceID: Data(repeating: UInt8(index), count: 32),
                    filename: "合成最近-\(index).kdbx", readBookmark: Data("synthetic-recent".utf8),
                    writeDirectoryBookmark: nil, lastOpened: Date()), replacing: nil)
            }
            let recent = try store.recentLocations()
            try check(recent.count == 10 && recent.first?.sourceID == Data(repeating: 12, count: 32))
            try check(recent.last?.sourceID == Data(repeating: 3, count: 32))
            try check(try workspace(root).recentLocations() == recent)
            updated = try store.rememberSelection(refreshed, replacing: updated.version)
            try check(store.recentLocations().count == 10 && store.recentLocations().first?.sourceID == identity)
            let draftMarker = root.appendingPathComponent(appID + "/Recovery/retained-encrypted-marker")
            try Data([7, 9, 11]).write(to: draftMarker)
            try store.clearRecentLocations()
            try check(store.recentLocations().isEmpty && store.location(sourceID: identity)?.location == refreshed)
            try check(Data(contentsOf: draftMarker) == Data([7, 9, 11]))
            var candidateIDs = Set<Data>(), offset = 0
            repeat {
                let page = try store.recoveryCandidatePage(offset: offset, limit: 3)
                try check(page.items.count <= 3)
                candidateIDs.formUnion(page.items.map { $0.sourceID })
                guard let next = page.next else { break }
                try check(next > offset); offset = next
            } while true
            try check(candidateIDs.contains(identity) && candidateIDs.count == 13)
            try refuses { _ = try store.recoveryCandidatePage(offset: -1) }
            try refuses { _ = try store.recoveryCandidatePage(offset: 0, limit: 21) }
            let orphan = Data(repeating: 77, count: 32)
            let orphanName = "recovery-" + orphan.map { String(format: "%02x", $0) }.joined() + ".klr"
            let orphanURL = root.appendingPathComponent(appID + "/Recovery/" + orphanName)
            try Data([1]).write(to: orphanURL); try check(chmod(orphanURL.path, 0o600) == 0)
            let orphanCandidate = try store.recoveryCandidatePage(offset: 0).items.first { $0.sourceID == orphan }
            try check(orphanCandidate?.filename == "未命名密码库")
            // This is locator discovery only, not a claim that dummy bytes are a draft.
            try FileManager.default.removeItem(at: orphanURL)
            updated = try store.rememberSelection(refreshed, replacing: updated.version)
            let recentPath = root.appendingPathComponent(appID + "/Sources/recent.index")
            let validRecent = try Data(contentsOf: recentPath)
            var damagedRecent = validRecent; damagedRecent[8] ^= 1; try damagedRecent.write(to: recentPath)
            try refuses { _ = try store.recentLocations() }
            // A broken optional index must not block required bookmark updates.
            updated = try store.rememberSelection(refreshed, replacing: updated.version)
            try check(Data(contentsOf: recentPath) == damagedRecent)
            try store.clearRecentLocations()
            try check(store.recentLocations().isEmpty)
            updated = try store.rememberSelection(refreshed, replacing: updated.version)
            try check(chmod(recentPath.path, 0o644) == 0)
            try refuses { _ = try store.recentLocations() }
            try check(chmod(recentPath.path, 0o600) == 0)
            let recentOversize = Darwin.open(recentPath.path, O_WRONLY | O_CLOEXEC)
            try check(recentOversize >= 0 && ftruncate(recentOversize, 361) == 0); Darwin.close(recentOversize)
            try refuses { _ = try store.recentLocations() }
            try store.clearRecentLocations()
            updated = try store.rememberSelection(refreshed, replacing: updated.version)
            let outsideRecent = root.appendingPathComponent("outside-recent")
            try validRecent.write(to: outsideRecent)
            try FileManager.default.removeItem(at: recentPath)
            try FileManager.default.createSymbolicLink(at: recentPath, withDestinationURL: outsideRecent)
            try refuses { _ = try store.recentLocations() }
            try store.clearRecentLocations()
            try check(Data(contentsOf: outsideRecent) == validRecent)
            updated = try store.rememberSelection(refreshed, replacing: updated.version)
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
