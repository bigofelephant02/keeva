import Foundation
import Darwin
import KeepluneNative

private enum Failed: Error { case invariant(Int) }
private func check(_ value: Bool, line: Int = #line) throws { if !value { throw Failed.invariant(line) } }
private final class Scope: DirectoryWriteScopeBackend, @unchecked Sendable {
    let url: URL
    init(_ url: URL) { self.url = url }
    func resolveWrite(_ data: Data) throws -> (url: URL, stale: Bool) { (url, false) }
    func startWrite(_ url: URL) -> Bool { url == self.url }
    func stopWrite(_ url: URL) {}
}
private final class Observation {
    var calls = 0
    var descriptor: Int32 = -1
}
private func observe(_ raw: UnsafeMutableRawPointer?, _ scope: KlLocalScope) -> UInt32 {
    guard let raw, let check = scope.callbacks.check else { return UInt32(KL_INVALID_ARGUMENT) }
    var info = stat()
    guard fstat(scope.descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
          check(scope.callbacks.context) == KL_OK else { return UInt32(KL_STALE_EPOCH) }
    let observation = Unmanaged<Observation>.fromOpaque(raw).takeUnretainedValue()
    observation.calls += 1; observation.descriptor = scope.descriptor
    return UInt32(KL_OK)
}
@main struct RecoveryReadScopeProbe {
    static func main() {
        do { try run(); print("PASS: recovery read owned callbacks, private borrowed lease, four encrypted source registrations and exact close") }
        catch Failed.invariant(let line) { FileHandle.standardError.write(Data("RECOVERY_SCOPE_INVARIANT_\(line)\n".utf8)); exit(1) }
        catch { FileHandle.standardError.write(Data("RECOVERY_SCOPE_FAILURE\n".utf8)); exit(1) }
    }
    static func run() throws {
        try check(CommandLine.arguments.count == 5 && kl_abi_version() == 32)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("keeplune-recovery-read-scope-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let access = NativeWriteDirectoryAccess(backend: Scope(root))
        let grant = try access.openBookmark(.restore(Data("keeplune-directory-write-v1\0synthetic-recovery-read".utf8)))
        var provider: NativeRecoveryReadScopeProvider? = NativeRecoveryReadScopeProvider(access: access, capability: grant)
        weak let weakProvider = provider
        let port = provider!.descriptor()
        guard let retain = port.retain, let release = port.release, let withScope = port.with_scope else { throw Failed.invariant(#line) }
        retain(port.context); provider = nil
        try check(weakProvider != nil)
        let observation = Observation()
        let raw = Unmanaged.passUnretained(observation).toOpaque()
        try check(withScope(port.context, observe, raw) == KL_OK && observation.calls == 1)
        try check(fcntl(observation.descriptor, F_GETFD) == -1 && errno == EBADF)
        release(port.context); try check(weakProvider == nil)
        for (index, path) in CommandLine.arguments.dropFirst().enumerated() {
            let input = try Data(contentsOf: URL(fileURLWithPath: path))
            var host: UInt64 = 0, source: UInt64 = 0
            try check(kl_host_create(&host) == KL_OK)
            defer { _ = kl_host_destroy(host) }
            try check(kl_source_create(host, &source) == KL_OK)
            try check(kl_quick_source_bind_platform(host, source, nil, -1, -1, nil) == KL_INVALID_ARGUMENT)
            try check(kl_restore_scope_unlock_check(
                host, source, 0, KlSessionToken(), 0, 0
            ) == KL_INVALID_HANDLE)
            var ticket = KlSourceReadTicket(), version: UInt64 = 0
            try check(kl_source_read_begin(host, source, &ticket) == KL_OK)
            let code = input.withUnsafeBytes { bytes in
                kl_source_read_publish(host, ticket, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, &version)
            }
            try check(code == KL_OK)
            let identity = Data(repeating: UInt8(index + 1), count: 32)
            let first = try NativeRecoveryReadScopeRegistration(host: host, source: source, sourceID: identity, access: access, capability: grant)
            let second = try NativeRecoveryReadScopeRegistration(host: host, source: source, sourceID: identity, access: access, capability: grant)
            try check(first.registration != second.registration)
            try check(kl_recovery_read_scope_unregister(host, first.registration) == KL_INVALID_HANDLE)
            try check(kl_recovery_read_scope_unregister(UInt64.max, second.registration) == KL_INVALID_HANDLE)
            first.close(); first.close()
            try check(kl_recovery_read_scope_unregister(host, second.registration) == KL_OK)
            second.close(); second.close()
        }
        try check(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }
}
