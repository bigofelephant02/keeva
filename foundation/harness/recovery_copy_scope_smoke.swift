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
@main struct RecoveryCopyScopeProbe {
    static func main() {
        do { try run(); print("PASS: recovery copy owned private scopes, four locked sources, detached host, exact close") }
        catch Failed.invariant(let line) { FileHandle.standardError.write(Data("RECOVERY_COPY_SCOPE_INVARIANT_\(line)\n".utf8)); exit(1) }
        catch { FileHandle.standardError.write(Data("RECOVERY_COPY_SCOPE_FAILURE\n".utf8)); exit(1) }
    }
    static func run() throws {
        try check(CommandLine.arguments.count == 5 && kl_abi_version() == 27)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("keeplune-recovery-copy-scope-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let (access, capability) = try NativeWriteDirectoryAccess.forPrivateContainerDirectory(root)
        defer { access.shutdown() }
        var provider: NativeRecoveryCopyScopeProvider? = NativeRecoveryCopyScopeProvider(access: access, capability: capability)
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

        for path in CommandLine.arguments.dropFirst() {
            let input = try Data(contentsOf: URL(fileURLWithPath: path))
            var owner: UInt64 = 0, other: UInt64 = 0
            try check(kl_host_create(&owner) == KL_OK && kl_host_create(&other) == KL_OK)
            defer { _ = kl_host_destroy(other); _ = kl_host_destroy(owner) }
            let selected = try source(owner, input)
            // Destination and completion leases require a real exact request;
            // locked sources and a plausible basename cannot mint business plans.
            let output = NativeOutputScopeProvider(access: access, capability: capability)
            let completion = NativeRecoveryMutationScopeProvider(access: access, capability: capability)
            let basename = Array("not-created.kdbx".utf8)
            var outputID: UInt64 = 91
            try check(basename.withUnsafeBufferPointer {
                kl_recovery_copy_output_scope_register(owner, selected, UInt64.max,
                    $0.baseAddress, $0.count, output.descriptor(), &outputID)
            } == KL_INVALID_HANDLE && outputID == 0)
            outputID = 91
            try check(basename.withUnsafeBufferPointer {
                kl_recovery_copy_output_scope_register(other, 0, UInt64.max,
                    $0.baseAddress, $0.count, output.descriptor(), &outputID)
            } == KL_INVALID_HANDLE && outputID == 0)
            outputID = 91
            try check(kl_recovery_mutation_scope_register(owner, UInt64.max,
                completion.descriptor(), &outputID) == KL_INVALID_HANDLE && outputID == 0)
            try check(access.isCurrent(capability))

            // Source stays locked: registration must not authenticate credentials.
            let identity = Data(repeating: 3, count: 32)
            let fingerprint = Data(repeating: 5, count: 32)
            let probe = NativeRecoveryCopyScopeProvider(access: access, capability: capability)
            var invalid: UInt64 = 91
            try check(identity.withUnsafeBytes { id in fingerprint.withUnsafeBytes { fp in
                kl_recovery_copy_scope_register(other, selected, id.bindMemory(to: UInt8.self).baseAddress,
                    fp.bindMemory(to: UInt8.self).baseAddress, probe.descriptor(), &invalid)
            }} == KL_INVALID_HANDLE && invalid == 0)
            try check(kl_recovery_copy_scope_register(owner, selected, nil, nil, probe.descriptor(), &invalid) == KL_INVALID_ARGUMENT && invalid == 0)
            do {
                _ = try NativeRecoveryCopyScopeRegistration(host: owner, source: selected,
                    sourceID: Data(repeating: 3, count: 31), expectedFingerprint: fingerprint,
                    access: access, capability: capability)
                throw Failed.invariant(#line)
            } catch let failure as NativeCoreFailure { try check(failure.status == KL_INVALID_ARGUMENT) }
            do {
                _ = try NativeRecoveryCopyScopeRegistration(host: owner, source: selected,
                    sourceID: identity, expectedFingerprint: Data(repeating: 5, count: 31),
                    access: access, capability: capability)
                throw Failed.invariant(#line)
            } catch let failure as NativeCoreFailure { try check(failure.status == KL_INVALID_ARGUMENT) }
            var retained: NativeRecoveryCopyScopeProvider? = NativeRecoveryCopyScopeProvider(access: access, capability: capability)
            weak let retainedWeak = retained
            var retainedID: UInt64 = 0
            try check(identity.withUnsafeBytes { id in fingerprint.withUnsafeBytes { fp in
                kl_recovery_copy_scope_register(owner, selected, id.bindMemory(to: UInt8.self).baseAddress,
                    fp.bindMemory(to: UInt8.self).baseAddress, retained!.descriptor(), &retainedID)
            }} == KL_OK)
            retained = nil; try check(retainedWeak != nil)
            try check(kl_recovery_copy_scope_unregister(other, retainedID) == KL_INVALID_HANDLE)
            try check(kl_recovery_copy_scope_unregister(owner, retainedID) == KL_OK && retainedWeak == nil)
            let registration = try NativeRecoveryCopyScopeRegistration(host: owner, source: selected,
                sourceID: identity, expectedFingerprint: fingerprint, access: access, capability: capability)
            registration.close(); registration.close()
            try check(kl_recovery_copy_scope_unregister(owner, registration.registration) == KL_INVALID_HANDLE)
            // Empty host + source=0 is the detached recovery-list capability.
            let detached = try NativeRecoveryCopyScopeRegistration(host: other, source: 0,
                sourceID: identity, expectedFingerprint: fingerprint, access: access, capability: capability)
            try check(kl_host_destroy(other) == KL_OK)
            try check(kl_recovery_copy_scope_unregister(other, detached.registration) == KL_INVALID_HANDLE)
            detached.close(); detached.close()
            try check(access.isCurrent(capability))
        }
        try check(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }
}
