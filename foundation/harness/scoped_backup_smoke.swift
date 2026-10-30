import Foundation
import Darwin
import KeepluneNative

private enum Failed: Error { case invariant(Int) }
private func check(_ value: Bool, line: Int = #line) throws { if !value { throw Failed.invariant(line) } }
// Internal synthetic directory only; real platform selection is verified
// separately through App Sandbox and must never use this fixture backend.
private final class Scope: DirectoryWriteScopeBackend, @unchecked Sendable {
    let url: URL
    init(_ url: URL) { self.url = url }
    func resolveWrite(_ data: Data) throws -> (url: URL, stale: Bool) { (url, false) }
    func startWrite(_ url: URL) -> Bool { url == self.url }
    func stopWrite(_ url: URL) {}
}
@main struct Probe {
    static func main() {
        do { try run(); print("PASS: synchronous scoped backup daily admission/create/list/verify, output preflight, identity isolation and Native revocation") }
        catch Failed.invariant(let line) { FileHandle.standardError.write(Data("SCOPED_BACKUP_INVARIANT_\(line)\n".utf8)); exit(1) }
        catch { FileHandle.standardError.write(Data("SCOPED_BACKUP_FAILURE\n".utf8)); exit(1) }
    }
    static func run() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try check(try String(contentsOf: root.appendingPathComponent(".keeplune-interop-fixture"), encoding: .utf8) == "synthetic-only-v1\n")
        let encrypted = try Data(contentsOf: root.appendingPathComponent("input.kdbx"))
        let backupRoot = root.appendingPathComponent("backups", isDirectory: true)
        try FileManager.default.createDirectory(at: backupRoot, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let access = NativeWriteDirectoryAccess(backend: Scope(backupRoot))
        defer { access.shutdown() }
        let capability = try access.openBookmark(DirectoryWriteBookmark.restore(Data("keeplune-directory-write-v1\0scoped-backup-synthetic".utf8)))
        let vault = Array("0123456789abcdef".utf8), other = Array("fedcba9876543210".utf8)
        var output = [UInt8](repeating: 0, count: 4096), length = 999
        let name: String = try access.withDirectory(capability) { lease in
            try withLocalDirectoryScope(lease) { scope in
                try check(vault.withUnsafeBufferPointer { identity in encrypted.withUnsafeBytes { bytes in
                    kl_backup_scope_create(scope, identity.baseAddress, identity.count, 3, 1, 0,
                        bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, &output, 1, &length)
                } } == KL_BUFFER_TOO_SMALL)
                try check(length == 0)
                try check(try FileManager.default.contentsOfDirectory(atPath: backupRoot.path).isEmpty)
                var due: UInt32 = 999
                try check(vault.withUnsafeBufferPointer { kl_backup_scope_due(scope, $0.baseAddress, $0.count, 3, 1, &due) } == KL_OK)
                try check(due == 1)
                try check(vault.withUnsafeBufferPointer { identity in encrypted.withUnsafeBytes { bytes in
                    kl_backup_scope_create(scope, identity.baseAddress, identity.count, 3, 1, 0,
                        bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, &output, output.count, &length)
                } } == KL_OK)
                let name = String(decoding: output[..<length], as: UTF8.self)
                try check(name.hasPrefix("keeplune-backup-0123456789abcdef-"))
                // The platform requests an automatic protection point directly;
                // Rust owns same-day admission, including returning the existing
                // descriptor without rewriting its ciphertext or the index.
                let files = try FileManager.default.contentsOfDirectory(atPath: backupRoot.path).sorted()
                let before = try files.map { try Data(contentsOf: backupRoot.appendingPathComponent($0)) }
                try check(vault.withUnsafeBufferPointer { identity in encrypted.withUnsafeBytes { bytes in
                    kl_backup_scope_create(scope, identity.baseAddress, identity.count, 3, 2, 0,
                        bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, &output, output.count, &length)
                } } == KL_OK)
                try check(String(decoding: output[..<length], as: UTF8.self) == name)
                try check(try FileManager.default.contentsOfDirectory(atPath: backupRoot.path).sorted() == files)
                try check(try files.map { try Data(contentsOf: backupRoot.appendingPathComponent($0)) } == before)
                try check(vault.withUnsafeBufferPointer { kl_backup_scope_due(scope, $0.baseAddress, $0.count, 3, 1, &due) } == KL_OK)
                try check(due == 0)
                try check(vault.withUnsafeBufferPointer { kl_backup_scope_list(scope, $0.baseAddress, $0.count, 3, &output, output.count, &length) } == KL_OK)
                let values = try JSONSerialization.jsonObject(with: Data(output[..<length])) as? [[String: Any]]
                try check(values?.count == 1 && values?.first?["name"] as? String == name)
                try check(other.withUnsafeBufferPointer { kl_backup_scope_list(scope, $0.baseAddress, $0.count, 3, &output, output.count, &length) } == KL_OK)
                try check(String(decoding: output[..<length], as: UTF8.self) == "[]")
                let filename = Array(name.utf8)
                for (identity, password, expected) in [(other, "fixture-only", UInt32(KL_INVALID_ARGUMENT)),
                                                       (vault, "wrong-synthetic", UInt32(KL_AUTHENTICATION_FAILED)),
                                                       (vault, "fixture-only", UInt32(KL_OK))] {
                    length = 999
                    let secret = Array(password.utf8)
                    let code = identity.withUnsafeBufferPointer { identity in filename.withUnsafeBufferPointer { filename in secret.withUnsafeBufferPointer { secret in
                        kl_backup_scope_verify(scope, identity.baseAddress, identity.count, 3,
                            filename.baseAddress, filename.count, secret.baseAddress, secret.count,
                            &output, output.count, &length)
                    } } }
                    try check(code == expected)
                    if code == KL_OK {
                        let value = try JSONSerialization.jsonObject(with: Data(output[..<length])) as? [String: Any]
                        try check((value?["total"] as? Int ?? 0) >= 2)
                    } else { try check(length == 0) }
                }
                return name
            }
        }
        try check(try Data(contentsOf: backupRoot.appendingPathComponent(name)) == encrypted)
        access.revoke(capability)
        var refused = false
        do { try access.withDirectory(capability) { _ in throw Failed.invariant(#line) } }
        catch FileAccessFailure.revoked { refused = true }
        try check(refused)
        try check(try Data(contentsOf: root.appendingPathComponent("input.kdbx")) == encrypted)
        try privateAdmission(root: root, encrypted: encrypted)
    }

    static func privateAdmission(root: URL, encrypted: Data) throws {
        let directory = root.appendingPathComponent("private-admission", isDirectory: true)
        let path = Array(directory.path.utf8), identity = Array("0123456789abcdef".utf8)
        var output = [UInt8](repeating: 0, count: 256), length = 999
        func create(_ now: UInt64, _ highRisk: UInt32, capacity: Int = 256) -> UInt32 {
            path.withUnsafeBufferPointer { path in identity.withUnsafeBufferPointer { identity in
                encrypted.withUnsafeBytes { bytes in
                    kl_backup_create(path.baseAddress, path.count, identity.baseAddress, identity.count,
                        12, now, highRisk, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count,
                        &output, capacity, &length)
                }
            } }
        }
        // Private and authorized transports must both reject a mutating probe
        // before even creating a directory or importing an index.
        try check(create(1, 0, capacity: 1) == KL_BUFFER_TOO_SMALL)
        try check(length == 0 && !FileManager.default.fileExists(atPath: directory.path))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        var names: [String] = []
        for (now, risk) in [(UInt64(1), UInt32(0)), (2, 0), (3, 1), (4, 0), (5, 1), (86401, 0)] {
            try check(create(now, risk) == KL_OK)
            let name = String(decoding: output[..<length], as: UTF8.self)
            try check(try Data(contentsOf: directory.appendingPathComponent(name)) == encrypted)
            names.append(name)
        }
        try check(names[0] == names[1])
        try check(names[2] == names[3])
        try check(Set([names[0], names[2], names[4], names[5]]).count == 4)
        let snapshots = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".kdbx") }
        try check(snapshots.count == 4)
    }
}
