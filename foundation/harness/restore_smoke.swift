import Foundation
import Darwin
import KeepluneNative

private enum Failed: Error { case invariant(Int) }
private func check(_ value: Bool, line: Int = #line) throws { if !value { throw Failed.invariant(line) } }
private final class Scope: DirectoryWriteScopeBackend, @unchecked Sendable {
    let url: URL
    init(_ url: URL) { self.url = url }
    func resolveWrite(_ data: Data) throws -> (url: URL, stale: Bool) { (url, false) }
    func startWrite(_ url: URL) -> Bool { true }
    func stopWrite(_ url: URL) {}
}
private final class AfterRestoreAccess: @unchecked Sendable {
    weak var access: NativeWriteDirectoryAccess?
    private let mutex = NSLock()
    private var armed = false
    func arm() { mutex.lock(); armed = true; mutex.unlock() }
    func fire() {
        mutex.lock(); let revoke = armed; armed = false; mutex.unlock()
        if revoke { access?.revokeAll() }
    }
}
private func source(_ host: UInt64, _ encrypted: Data) throws -> UInt64 {
    var source: UInt64 = 0, version: UInt64 = 0, ticket = KlSourceReadTicket()
    try check(kl_source_create(host, &source) == KL_OK)
    try check(kl_source_read_begin(host, source, &ticket) == KL_OK)
    try check(encrypted.withUnsafeBytes { kl_source_read_publish(host, ticket, $0.bindMemory(to: UInt8.self).baseAddress, $0.count, &version) } == KL_OK)
    return source
}
@main struct Probe {
    static func main() {
        do { try run() }
        catch Failed.invariant(let line) { FileHandle.standardError.write(Data("RESTORE_INVARIANT_\(line)\n".utf8)); exit(1) }
        catch let failure as NativeCoreFailure { FileHandle.standardError.write(Data("RESTORE_CORE_\(failure.status)\n".utf8)); exit(1) }
        catch { FileHandle.standardError.write(Data("RESTORE_PLATFORM_FAILURE: \(error)\n".utf8)); exit(1) }
    }
    static func run() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try check(try String(contentsOf: root.appendingPathComponent(".keeplune-interop-fixture"), encoding: .utf8) == "synthetic-only-v1\n")
        let password = Data("fixture-only".utf8)
        let backupPassword = CommandLine.arguments.count > 3
            ? Data(CommandLine.arguments[3].utf8) : password
        let vaultID = "0123456789abcdef"
        let current = try Data(contentsOf: root.appendingPathComponent("input.kdbx"))
        let backupSource = try Data(contentsOf: root.appendingPathComponent("backup-source.kdbx"))
        try check(current != backupSource)
        let backups = root.appendingPathComponent("backups", isDirectory: true)
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: backups.path)
        var due: UInt32 = 0
        let rootBytes = Array(backups.path.utf8), vaultBytes = Array(vaultID.utf8)
        let now = UInt64(Date().timeIntervalSince1970)
        try check(rootBytes.withUnsafeBufferPointer { root in
            vaultBytes.withUnsafeBufferPointer { identity in
                kl_backup_due(root.baseAddress, root.count, identity.baseAddress, identity.count, 12, now, &due)
            }
        } == KL_OK)
        try check(due == 1)
        var name = [UInt8](repeating: 0, count: 256)
        var nameLength = 0
        try check(rootBytes.withUnsafeBufferPointer { root in
            vaultBytes.withUnsafeBufferPointer { identity in
                backupSource.withUnsafeBytes { payload in
                    kl_backup_create(root.baseAddress, root.count, identity.baseAddress, identity.count,
                                     12, now, 0, payload.bindMemory(to: UInt8.self).baseAddress,
                                     payload.count, &name, name.count, &nameLength)
                }
            }
        } == KL_OK)
        let backupName = String(decoding: name[..<nameLength], as: UTF8.self)
        // A second vault in the same directory must not inherit the first
        // vault's daily marker, list or name authority.
        let otherVault = Array("fedcba9876543210".utf8)
        try check(rootBytes.withUnsafeBufferPointer { root in
            otherVault.withUnsafeBufferPointer { identity in
                kl_backup_due(root.baseAddress, root.count, identity.baseAddress, identity.count, 1, now, &due)
            }
        } == KL_OK)
        try check(due == 1)
        var list = [UInt8](repeating: 0, count: 4096), listLength = 0
        try check(rootBytes.withUnsafeBufferPointer { root in
            otherVault.withUnsafeBufferPointer { identity in
                kl_backup_list(root.baseAddress, root.count, identity.baseAddress, identity.count,
                               1, &list, list.count, &listLength)
            }
        } == KL_OK)
        let emptyList = try JSONSerialization.jsonObject(with: Data(list[..<listLength])) as? [[String: Any]]
        try check(emptyList?.isEmpty == true)
        var otherName = [UInt8](repeating: 0, count: 256), otherLength = 0
        try check(rootBytes.withUnsafeBufferPointer { root in
            otherVault.withUnsafeBufferPointer { identity in
                backupSource.withUnsafeBytes { payload in
                    kl_backup_create(root.baseAddress, root.count, identity.baseAddress, identity.count,
                                     1, now, 0, payload.bindMemory(to: UInt8.self).baseAddress,
                                     payload.count, &otherName, otherName.count, &otherLength)
                }
            }
        } == KL_OK)
        let originalName = Array(backupName.utf8)
        try check(rootBytes.withUnsafeBufferPointer { root in
            otherVault.withUnsafeBufferPointer { identity in
                originalName.withUnsafeBufferPointer { name in
                    password.withUnsafeBytes { secret in
                        kl_backup_verify(root.baseAddress, root.count, identity.baseAddress, identity.count,
                                         1, name.baseAddress, name.count,
                                         secret.bindMemory(to: UInt8.self).baseAddress, secret.count,
                                         &list, list.count, &listLength)
                    }
                }
            }
        } == KL_INVALID_ARGUMENT)
        try check(try Data(contentsOf: backups.appendingPathComponent(backupName)) == backupSource)
        let rawMode = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "normal"
        let scoped = rawMode.hasPrefix("scoped:")
        let mode = scoped ? String(rawMode.dropFirst(7)) : rawMode
        try check(["normal", "different-password", "wrong-password", "corrupt-backup", "read-only-vault", "locked-vault", "externally-modified", "inflight-lock", "inflight-shutdown", "inflight-revoke", "outer-revoked", "single-retention", "single-retention-readonly", "zero-retention"].contains(mode))
        if mode == "corrupt-backup" {
            try Data("not a kdbx".utf8).write(to: backups.appendingPathComponent(backupName))
        } else {
            try check(try Data(contentsOf: backups.appendingPathComponent(backupName)) == backupSource)
        }
        try current.write(to: root.appendingPathComponent("rust.kdbx"), options: .withoutOverwriting)
        var host: UInt64 = 0
        try check(kl_host_create(&host) == KL_OK)
        defer { _ = kl_host_destroy(host) }
        let sourceID = try source(host, current)
        let afterRestore = AfterRestoreAccess()
        let access = NativeWriteDirectoryAccess(backend: Scope(root), afterAccess: { afterRestore.fire() })
        afterRestore.access = access
        defer { access.shutdown() }
        let grant = try access.openBookmark(try DirectoryWriteBookmark.restore(Data("keeplune-directory-write-v1\0restore-synthetic".utf8)))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("private"), withIntermediateDirectories: false)
        let workspace = try NativeRecoveryWorkspace.open(applicationSupport: root.appendingPathComponent("private"), applicationIdentifier: "dev.keeplune.restore-probe")
        let identity = try workspace.sourceIdentity(forVaultAt: root.appendingPathComponent("rust.kdbx"))
        let token = try NativeLocalWriteBinding.unlockSource(host: host, source: sourceID, password: password, keyfile: nil)
        let backupAccess = NativeWriteDirectoryAccess(backend: Scope(backups))
        defer { backupAccess.shutdown() }
        let backupGrant = try backupAccess.openBookmark(DirectoryWriteBookmark.restore(Data("keeplune-directory-write-v1\0restore-backup-synthetic".utf8)))
        let racing = mode.hasPrefix("inflight-")
        let binding = racing ? nil : try NativeLocalWriteBinding(host: host, token: token, name: "rust.kdbx", sourceID: identity,
                                                  vaultAccess: access, vault: grant,
                                                  recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
        let expectedCurrent = mode == "externally-modified" ? try Data(contentsOf: root.appendingPathComponent("external.kdbx")) : current
        if mode == "externally-modified" { try expectedCurrent.write(to: root.appendingPathComponent("rust.kdbx")) }
        if mode == "read-only-vault" || mode == "single-retention-readonly" {
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        }
        if mode == "locked-vault" {
            try check(kl_host_lock_sessions(host) == KL_OK)
        }
        if mode == "outer-revoked" { afterRestore.arm() }
        let retained: UInt32 = mode == "zero-retention" ? 0 : (mode.hasPrefix("single-retention") ? 1 : 12)
        var refused = false, uncertain = false
        do {
            if racing {
                let code = try restoreEpochProbe(host: host, token: token, sourceID: identity,
                    vaultAccess: access, vault: grant, recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery,
                    backupAccess: backupAccess, backup: backupGrant, root: backups.path, vaultID: vaultID,
                    name: backupName, password: password, action: mode, scoped: scoped)
                try check(code == KL_STALE_EPOCH)
                refused = true
            } else if scoped {
                try binding!.restoreBackup(backupAccess: backupAccess, backup: backupGrant,
                    vaultID: vaultID, limit: retained, name: backupName,
                    password: mode == "wrong-password" ? Data("wrong-password".utf8) : (mode == "different-password" ? backupPassword : password))
            } else {
                try binding!.restoreBackup(root: backups.path, vaultID: vaultID, limit: retained, name: backupName,
                    password: mode == "wrong-password" ? Data("wrong-password".utf8) : (mode == "different-password" ? backupPassword : password))
            }
        } catch let failure as NativeCoreFailure {
            try check(failure.status != KL_OK)
            refused = true
            uncertain = failure.status == KL_COMMIT_UNCERTAIN
        } catch FileAccessFailure.permissionDenied {
            try check(mode == "read-only-vault" || mode == "single-retention-readonly")
            refused = true
        }
        if mode == "single-retention-readonly" {
            try check(try Data(contentsOf: backups.appendingPathComponent(backupName)) == backupSource)
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: backups.path)
        if mode == "normal" || mode == "different-password" || mode == "outer-revoked" || mode == "single-retention" {
            try check(mode == "outer-revoked" ? (refused && uncertain) : !refused)
            try check(try Data(contentsOf: root.appendingPathComponent("rust.kdbx")) == backupSource)
            try check(try Data(contentsOf: root.appendingPathComponent("input.kdbx")) == current)
            var status = KlSessionStatus()
            try check(kl_session_status(host, token.handle, &status) != KL_OK || status.unlocked == 0)
            try check(files.contains { $0.contains("-h-") && $0.hasSuffix(".kdbx") })
            print(mode == "outer-revoked"
                ? "PASS: post-accessor restore uncertainty retained and actual published bytes verified"
                : "PASS: native backup restore, pre-restore high-risk snapshot, source preservation and lock")
        } else {
            try check(refused)
            try check(try Data(contentsOf: root.appendingPathComponent("rust.kdbx")) == expectedCurrent)
            if mode != "read-only-vault" && mode != "single-retention-readonly" {
                try check(!files.contains { $0.contains("-h-") && $0.hasSuffix(".kdbx") })
            } else {
                // The protection snapshot is written before the failing commit.
                try check(files.contains { $0.contains("-h-") && $0.hasSuffix(".kdbx") })
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            }
            print("PASS: restore refused \(mode) without changing the current vault")
        }
    }
}
