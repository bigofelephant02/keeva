import Foundation
import Darwin
import KeepluneNative

// Internal ownership/lifecycle probe only. Authorization business coverage is
// the separate typed Rust tests and GUI flow, not this C fixture setup.
private enum Failed: Error { case invariant(Int) }
private func check(_ value: Bool, line: Int = #line) throws { if !value { throw Failed.invariant(line) } }
private final class Scope: DirectoryWriteScopeBackend, @unchecked Sendable {
    let url: URL
    init(_ url: URL) { self.url = url }
    func resolveWrite(_ bytes: Data) throws -> (url: URL, stale: Bool) { (url, false) }
    func startWrite(_ url: URL) -> Bool { url == self.url }
    func stopWrite(_ url: URL) {}
}
private func access(_ url: URL) throws -> (NativeWriteDirectoryAccess, WriteDirectoryCapability) {
    let access = NativeWriteDirectoryAccess(backend: Scope(url))
    return (access, try access.openBookmark(.restore(Data("keeplune-directory-write-v1\0synthetic-editing-owner".utf8))))
}
private func state(_ host: UInt64, _ writer: UInt64) throws -> KlLocalState {
    var state = KlLocalState(); let code = kl_local_state(host, writer, &state)
    try check(code == KL_OK); return state
}
private func regrant(_ host: UInt64, _ writer: UInt64, _ authority: UInt64,
                     _ access: NativeWriteDirectoryAccess, _ capability: WriteDirectoryCapability) throws -> UInt64 {
    try check(kl_local_revoke(host, writer, authority) == KL_OK)
    var next: UInt64 = 0
    let code = try access.withDirectory(capability) { lease in try withLocalDirectoryScope(lease) { scope in
        let reconciled = kl_local_reconcile(host, writer, scope)
        guard reconciled == KL_OK else { return reconciled }
        return kl_local_reauthorize(host, writer, scope, &next)
    } }
    try check(code == KL_OK && next != 0 && next != authority); return next
}
@main struct EditingOwnershipProbe {
    static func main() {
        do { try run(); print("PASS: editing shared owner, old-cookie isolation, provisional observer failure and confirmed last-owner close") }
        catch Failed.invariant(let line) { FileHandle.standardError.write(Data("EDITING_OWNER_INVARIANT_\(line)\n".utf8)); exit(1) }
        catch { FileHandle.standardError.write(Data("EDITING_OWNER_FAILURE\n".utf8)); exit(1) }
    }
    static func run() throws {
        try check(CommandLine.arguments.count == 2 && kl_abi_version() == 30)
        let input = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        try check(!input.isEmpty && input.count <= 32 * 1024 * 1024)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("keeplune-editing-owner-" + UUID().uuidString, isDirectory: true)
        let vaultURL = root.appendingPathComponent("vault", isDirectory: true), recoveryURL = root.appendingPathComponent("recovery", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        for path in [vaultURL, recoveryURL] { try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]) }
        try input.write(to: vaultURL.appendingPathComponent("synthetic.kdbx"), options: .withoutOverwriting)
        var host: UInt64 = 0; try check(kl_host_create(&host) == KL_OK); defer { _ = kl_host_destroy(host) }
        var source: UInt64 = 0, read = KlSourceReadTicket(), version: UInt64 = 0
        try check(kl_source_create(host, &source) == KL_OK && kl_source_read_begin(host, source, &read) == KL_OK)
        try check(input.withUnsafeBytes { kl_source_read_publish(host, read, $0.bindMemory(to: UInt8.self).baseAddress, $0.count, &version) } == KL_OK)
        var token = KlSessionToken(); let password = Array("fixture-only".utf8)
        try check(password.withUnsafeBufferPointer { kl_local_source_unlock(host, source, $0.baseAddress, $0.count, nil, 0, UInt32(KL_CREDENTIAL_PASSWORD), &token) } == KL_OK)
        let (oldAccess, oldGrant) = try access(vaultURL), (recoveryAccess, recoveryGrant) = try access(recoveryURL)
        defer { oldAccess.shutdown(); recoveryAccess.shutdown() }
        var old: NativeLocalWriteBinding? = try NativeLocalWriteBinding.bindLegacy(host: host, token: token, name: "synthetic.kdbx", sourceID: Data(repeating: 41, count: 32), vaultAccess: oldAccess, vault: oldGrant, recoveryAccess: recoveryAccess, recovery: recoveryGrant)
        let writer = old!.writerHandle, firstAuthority = old!.boundAuthority
        let (nextAccess, nextGrant) = try access(vaultURL); defer { nextAccess.shutdown() }
        let nextAuthority = try regrant(host, writer, firstAuthority, nextAccess, nextGrant)
        var candidate: NativeLocalWriteBinding? = try NativeLocalWriteBinding.adoptEditing(host: host, token: token, context: writer, authority: nextAuthority, previous: old, vaultAccess: nextAccess, vault: nextGrant, recoveryAccess: recoveryAccess, recovery: recoveryGrant)
        oldAccess.revoke(oldGrant)
        let current = try state(host, writer)
        try check(current.authority == nextAuthority && current.phase == 0)
        old = nil
        try check(try state(host, writer).authority == nextAuthority)
        candidate!.claimEditingOwnership(); candidate = nil
        var missing = KlLocalState(); try check(kl_local_state(host, writer, &missing) == KL_INVALID_HANDLE)
        var live = KlSessionStatus(); try check(kl_session_status(host, token.handle, &live) == KL_OK && live.unlocked == 1)

        // Mint another context without a Native owner, just as Rust pending owns
        // a fresh typed authorization until Native observers and confirm succeed.
        let (freshAccess, freshGrant) = try access(vaultURL), (freshRecovery, freshRecoveryGrant) = try access(recoveryURL)
        defer { freshAccess.shutdown(); freshRecovery.shutdown() }
        let id = Data(repeating: 41, count: 32), name = Array("synthetic.kdbx".utf8)
        var provisionalWriter: UInt64 = 0, provisionalAuthority: UInt64 = 0
        let bound = try freshAccess.withDirectory(freshGrant) { v in try freshRecovery.withDirectory(freshRecoveryGrant) { r in
            try withLocalDirectoryScope(v) { v in try withLocalDirectoryScope(r) { r in
                id.withUnsafeBytes { id in name.withUnsafeBufferPointer { name in
                    kl_local_bind(host, token, v, r, name.baseAddress, name.count, id.bindMemory(to: UInt8.self).baseAddress, &provisionalWriter, &provisionalAuthority)
                } }
            } }
        } }
        try check(bound == KL_OK)
        freshRecovery.shutdown()
        var failed = false
        do { _ = try NativeLocalWriteBinding.adoptEditing(host: host, token: token, context: provisionalWriter, authority: provisionalAuthority, previous: nil, vaultAccess: freshAccess, vault: freshGrant, recoveryAccess: freshRecovery, recovery: freshRecoveryGrant) }
        catch { failed = true }
        let afterFailure = try state(host, provisionalWriter)
        try check(failed && afterFailure.authority == provisionalAuthority)
        let newerAuthority = try regrant(host, provisionalWriter, provisionalAuthority, freshAccess, freshGrant)
        try check(kl_local_revoke(host, provisionalWriter, provisionalAuthority) == KL_STALE_EPOCH)
        try check(try state(host, provisionalWriter).authority == newerAuthority)
        let (lastRecovery, lastRecoveryGrant) = try access(recoveryURL); defer { lastRecovery.shutdown() }
        failed = false
        do { _ = try NativeLocalWriteBinding.adoptEditing(host: host, token: token, context: provisionalWriter, authority: provisionalAuthority, previous: nil, vaultAccess: freshAccess, vault: freshGrant, recoveryAccess: lastRecovery, recovery: lastRecoveryGrant) }
        catch { failed = true }
        let afterOldReceipt = try state(host, provisionalWriter)
        try check(failed && afterOldReceipt.authority == newerAuthority)
        var provisional: NativeLocalWriteBinding? = try NativeLocalWriteBinding.adoptEditing(host: host, token: token, context: provisionalWriter, authority: newerAuthority, previous: nil, vaultAccess: freshAccess, vault: freshGrant, recoveryAccess: lastRecovery, recovery: lastRecoveryGrant)
        try check(provisional != nil)
        provisional = nil
        try check(try state(host, provisionalWriter).authority == newerAuthority)
        provisional = try NativeLocalWriteBinding.adoptEditing(host: host, token: token, context: provisionalWriter, authority: newerAuthority, previous: nil, vaultAccess: freshAccess, vault: freshGrant, recoveryAccess: lastRecovery, recovery: lastRecoveryGrant)
        provisional!.claimEditingOwnership(); provisional = nil
        try check(kl_local_state(host, provisionalWriter, &missing) == KL_INVALID_HANDLE)
        try check(kl_session_status(host, token.handle, &live) == KL_OK && live.unlocked == 1)
    }
}
