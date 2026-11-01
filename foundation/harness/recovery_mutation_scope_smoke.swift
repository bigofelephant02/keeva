import Foundation
import Darwin
import KeepluneNative

private enum Failed: Error { case invariant(Int) }
private func check(_ value: Bool, line: Int = #line) throws { if !value { throw Failed.invariant(line) } }
private final class Observation {
    var calls = 0
    var descriptor: Int32 = -1
    let thread = Thread.current
    var revoke: (() -> Void)?
}
private func observe(_ raw: UnsafeMutableRawPointer?, _ scope: KlLocalScope) -> UInt32 {
    guard let raw, let checkScope = scope.callbacks.check else { return UInt32(KL_INVALID_ARGUMENT) }
    let observation = Unmanaged<Observation>.fromOpaque(raw).takeUnretainedValue()
    var info = stat()
    guard Thread.current === observation.thread,
          fstat(scope.descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
          checkScope(scope.callbacks.context) == KL_OK else { return UInt32(KL_STALE_EPOCH) }
    observation.calls += 1; observation.descriptor = scope.descriptor
    observation.revoke?()
    // The platform must not reinterpret this business failure as a lease error.
    return UInt32(KL_CONFLICT)
}
private func source(_ owner: UInt64, _ input: Data) throws -> UInt64 {
    var source: UInt64 = 0, ticket = KlSourceReadTicket(), version: UInt64 = 0
    try check(kl_source_create(owner, &source) == KL_OK)
    try check(kl_source_read_begin(owner, source, &ticket) == KL_OK)
    try check(input.withUnsafeBytes { kl_source_read_publish(owner, ticket,
        $0.bindMemory(to: UInt8.self).baseAddress, $0.count, &version) } == KL_OK)
    return source
}
@main struct RecoveryMutationScopeProbe {
    static func main() {
        do { try run(); print("PASS: recovery mutation owned private scopes, four ordinary plans, invalid owner and purpose refusal, exact close") }
        catch Failed.invariant(let line) { FileHandle.standardError.write(Data("RECOVERY_MUTATION_SCOPE_INVARIANT_\(line)\n".utf8)); exit(1) }
        catch { FileHandle.standardError.write(Data("RECOVERY_MUTATION_SCOPE_FAILURE\n".utf8)); exit(1) }
    }
    static func run() throws {
        try check(CommandLine.arguments.count == 5 && kl_abi_version() == 20)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("keeplune-recovery-mutation-scope-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let (access, capability) = try NativeWriteDirectoryAccess.forPrivateContainerDirectory(root)
        defer { access.shutdown() }
        var provider: NativeRecoveryMutationScopeProvider? = NativeRecoveryMutationScopeProvider(access: access, capability: capability)
        weak let weakProvider = provider
        let port = provider!.descriptor()
        guard let retain = port.retain, let release = port.release, let withScope = port.with_scope else { throw Failed.invariant(#line) }
        retain(port.context); provider = nil
        try check(weakProvider != nil)
        let observation = Observation()
        let context = Unmanaged.passUnretained(observation).toOpaque()
        try check(withScope(port.context, observe, context) == KL_OK && observation.calls == 1)
        try check(fcntl(observation.descriptor, F_GETFD) == -1 && errno == EBADF)
        observation.revoke = { weakProvider?.revoke() }
        try check(withScope(port.context, observe, context) == KL_STALE_EPOCH && observation.calls == 2)
        try check(withScope(port.context, observe, context) == KL_STALE_EPOCH && observation.calls == 2)
        release(port.context); try check(weakProvider == nil)

        for (index, path) in CommandLine.arguments.dropFirst().enumerated() {
            let input = try Data(contentsOf: URL(fileURLWithPath: path))
            var owner: UInt64 = 0, other: UInt64 = 0
            try check(kl_host_create(&owner) == KL_OK && kl_host_create(&other) == KL_OK)
            defer { _ = kl_host_destroy(other); _ = kl_host_destroy(owner) }
            let sourceID = try source(owner, input)
            let password: Data? = index == 2 ? nil : Data((index == 3 ? "" : "fixture-only").utf8)
            let key: Data? = index == 0 ? nil : Data(repeating: 7, count: 32)
            let token = try NativeLocalWriteBinding.unlockSource(host: owner, source: sourceID, password: password, keyfile: key)
            var request: UInt64 = 0, manual: UInt64 = 0
            let name = Array("not-created-\(index).kdbx".utf8)
            try access.withDirectory(capability) { lease in
                try withLocalDirectoryScope(lease) { scope in
                    try check(name.withUnsafeBufferPointer { kl_save_as_prepare(owner, token, 0, scope, $0.baseAddress, $0.count, &request) } == KL_OK)
                    try check(name.withUnsafeBufferPointer { kl_manual_backup_prepare(owner, token, 0, scope, $0.baseAddress, $0.count, &manual) } == KL_OK)
                }
            }
            defer { _ = kl_save_as_close(owner, request); _ = kl_save_as_close(owner, manual) }
            let probe = NativeRecoveryMutationScopeProvider(access: access, capability: capability)
            var invalid: UInt64 = 91
            try check(kl_recovery_mutation_scope_register(other, request, probe.descriptor(), &invalid) == KL_INVALID_HANDLE && invalid == 0)
            try check(kl_recovery_mutation_scope_register(owner, UInt64.max, probe.descriptor(), &invalid) == KL_INVALID_HANDLE && invalid == 0)
            try check(kl_recovery_mutation_scope_register(owner, manual, probe.descriptor(), &invalid) != KL_OK && invalid == 0)
            var retainedProvider: NativeRecoveryMutationScopeProvider? = NativeRecoveryMutationScopeProvider(access: access, capability: capability)
            weak let retainedWeak = retainedProvider
            var retainedRegistration: UInt64 = 0
            try check(kl_recovery_mutation_scope_register(owner, request, retainedProvider!.descriptor(), &retainedRegistration) == KL_OK)
            retainedProvider = nil
            try check(retainedWeak != nil)
            try check(kl_recovery_mutation_scope_unregister(owner, retainedRegistration) == KL_OK)
            try check(retainedWeak == nil)
            let first = try NativeRecoveryMutationScopeRegistration(host: owner, request: request, access: access, capability: capability)
            try check(kl_recovery_mutation_scope_unregister(other, first.registration) == KL_INVALID_HANDLE)
            first.close(); first.close()
            try check(kl_recovery_mutation_scope_unregister(owner, first.registration) == KL_INVALID_HANDLE)
            let second = try NativeRecoveryMutationScopeRegistration(host: owner, request: request, access: access, capability: capability)
            try check(kl_save_as_close(owner, request) == KL_OK)
            // Request cancellation must revoke the registration, whether or not
            // a Swift owner is still alive. Exact close may safely run afterward.
            try check(kl_recovery_mutation_scope_unregister(owner, second.registration) == KL_INVALID_HANDLE)
            second.close(); second.close()
        }
        try check(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }
}
