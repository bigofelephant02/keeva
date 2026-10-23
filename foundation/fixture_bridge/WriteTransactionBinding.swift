import Foundation
import KeepluneFixtureBridge

// Development-only. Native retains authority; Rust retains observations and
// transaction/recovery decisions. Product targets never compile this file.
struct FixtureTransactionResult: Sendable {
    let status: UInt32
    let value: UInt64
}
private final class TransactionCallbacks {
    let lease: NativeWriteDirectoryLease
    let stage: ((UInt32) -> UInt32)?
    let beforePublication: (() -> Void)?
    init(_ lease: NativeWriteDirectoryLease, stage: ((UInt32) -> UInt32)?, beforePublication: (() -> Void)?) {
        self.lease = lease; self.stage = stage; self.beforePublication = beforePublication
    }
}
private func context(_ raw: UnsafeMutableRawPointer?) -> TransactionCallbacks {
    Unmanaged<TransactionCallbacks>.fromOpaque(raw!).takeUnretainedValue()
}
private func authorityStatus(_ error: Error) -> UInt32 {
    (error as? FileAccessFailure) == .revoked ? 10 : 7
}

private func makeCallbacks(_ owner: TransactionCallbacks) -> kltf_callbacks {
    kltf_callbacks(
            context: Unmanaged.passUnretained(owner).toOpaque(),
            check: { raw in
                do { try context(raw).lease.withDescriptor { _ in () }; return 0 }
                catch { return authorityStatus(error) }
            },
            publish: { raw, action, actionContext in
                guard let action else { return 7 }
                context(raw).beforePublication?() // harness injection, OUTSIDE grant fence
                do { return try context(raw).lease.publish { _ in action(actionContext) } }
                catch { return authorityStatus(error) }
            },
            stage: { raw, stage in context(raw).stage?(stage) ?? 0 },
            io_denied: { raw in context(raw).lease.notePermissionDenied() }
        )
}

final class FixtureTransactionState: @unchecked Sendable {
    private let handle: UInt64
    init(_ lease: NativeWriteDirectoryLease) throws {
        var created: UInt64 = 0
        do {
            try lease.withDescriptor { descriptor in
                guard kltf_state_new(descriptor, &created) == 0 else { throw FileAccessFailure.unavailable }
            }
        } catch {
            if created != 0 { _ = kltf_state_close(created) }
            throw error
        }
        handle = created
    }
    deinit { _ = kltf_state_close(handle) }

    // Synchronous callbacks borrow this lease and stack context, never retain the
    // thunk/FD or dispatch to another thread. NSRecursiveLock only enables this
    // same-thread bridge nesting while the outer descriptor borrow stays live.
    func run(_ lease: NativeWriteDirectoryLease, operation: UInt32, encrypted: Data = Data(),
             expected: UInt64 = 0, stage: ((UInt32) -> UInt32)? = nil, beforePublication: (() -> Void)? = nil) -> FixtureTransactionResult {
        let owner = TransactionCallbacks(lease, stage: stage, beforePublication: beforePublication)
        let callbacks = makeCallbacks(owner)
        var result = FixtureTransactionResult(status: 7, value: 0)
        do {
            try lease.withDescriptor { descriptor in
                var output: UInt64 = 0
                let status = encrypted.withUnsafeBytes { bytes in
                    kltf_run(handle, descriptor, operation, bytes.bindMemory(to: UInt8.self).baseAddress,
                             bytes.count, expected, callbacks, &output)
                }
                result = FixtureTransactionResult(status: status, value: output)
            }
        } catch {
            // Preserve known uncertainty after publish. Never return a version
            // if Native's post-borrow check observed revocation.
            if result.status != 9 { result = FixtureTransactionResult(status: authorityStatus(error), value: 0) }
        }
        withExtendedLifetime(owner) {}
        return result
    }
}

private final class FixtureCoreOwner: @unchecked Sendable {
    let handle: UInt64
    private let mutex = NSLock()
    private var generation: UInt64 = 1
    private var exhausted = false
    init(_ handle: UInt64) { self.handle = handle }
    deinit { _ = kltf_core_control(handle, 4, 0) }
    func snapshot() -> UInt64 { mutex.lock(); defer { mutex.unlock() }; return generation }
    func matches(_ started: UInt64) -> Bool { mutex.lock(); defer { mutex.unlock() }; return !exhausted && generation == started }
    private func advance() {
        mutex.lock(); defer { mutex.unlock() }
        let next = generation.addingReportingOverflow(1)
        if next.overflow { exhausted = true } else { generation = next.partialValue }
    }
    func lock() -> UInt32 { advance(); return kltf_core_control(handle, 1, 0) }
    func shutdown() -> UInt32 { advance(); return kltf_core_control(handle, 3, 0) }
    func revoked(_ authority: UInt64) {
        // An old observer cannot revoke a newer grant. No registry/IO reentry.
        if kltf_core_control(handle, 2, authority) == 0 { advance() }
    }
    func state() -> FixtureTransactionResult {
        var phase: UInt64 = 0, authority: UInt64 = 0
        let status = kltf_core_status(handle, &phase, &authority)
        return FixtureTransactionResult(status: status, value: phase)
    }
}

// Binds a single Native write grant to the development Core context. Plaintext
// never crosses this bridge. Transport generation is only for late delivery;
// Rust remains authoritative for dirty/revision/attempt and filesystem outcomes.
final class FixtureCoreBinding: @unchecked Sendable {
    private let owner: FixtureCoreOwner
    private let access: NativeWriteDirectoryAccess
    private let capability: WriteDirectoryCapability
    private let observer: UUID
    init(access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability, mode: UInt32 = 0) throws {
        var created: UInt64 = 0
        do {
            try access.withDirectory(capability) { lease in
                let callbacks = TransactionCallbacks(lease, stage: nil, beforePublication: nil)
                try lease.withDescriptor { descriptor in
                    guard kltf_core_open(descriptor, mode, makeCallbacks(callbacks), &created) == 0 else { throw FileAccessFailure.unavailable }
                }
                withExtendedLifetime(callbacks) {}
            }
        } catch {
            if created != 0 { _ = kltf_core_control(created, 4, 0) }
            throw error
        }
        let owner = FixtureCoreOwner(created)
        var phase: UInt64 = 0, authority: UInt64 = 0
        guard kltf_core_status(created, &phase, &authority) == 0 else { throw FileAccessFailure.unavailable }
        let cookie = authority
        let observation = try access.observeRevocation(capability) { owner.revoked(cookie) }
        self.owner = owner; self.access = access; self.capability = capability; self.observer = observation
    }
    private init(owner: FixtureCoreOwner, access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws {
        var phase: UInt64 = 0, authority: UInt64 = 0
        guard kltf_core_status(owner.handle, &phase, &authority) == 0 else { throw FileAccessFailure.unavailable }
        let cookie = authority
        let observation = try access.observeRevocation(capability) { owner.revoked(cookie) }
        self.owner = owner; self.access = access; self.capability = capability; self.observer = observation
    }
    deinit { access.removeRevocationObserver(observer) }
    func state() -> FixtureTransactionResult { owner.state() }
    func lock() -> UInt32 { owner.lock() }
    func shutdown() -> UInt32 { owner.shutdown() }

    func run(_ lease: NativeWriteDirectoryLease, operation: UInt32, stage: ((UInt32) -> UInt32)? = nil) -> FixtureTransactionResult {
        let started = owner.snapshot()
        let callbacks = TransactionCallbacks(lease, stage: stage, beforePublication: nil)
        var result = FixtureTransactionResult(status: 7, value: 0)
        do {
            try lease.withDescriptor { descriptor in
                var output: UInt64 = 0
                let status = kltf_core_command(owner.handle, descriptor, operation, makeCallbacks(callbacks), &output)
                result = FixtureTransactionResult(status: status, value: output)
            }
        } catch {
            if result.status != 9 { result = FixtureTransactionResult(status: authorityStatus(error), value: 0) }
        }
        if !owner.matches(started) && result.status != 9 { result = FixtureTransactionResult(status: 10, value: 0) }
        withExtendedLifetime(callbacks) {}
        return result
    }
    func perform(_ operation: UInt32, stage: ((UInt32) -> UInt32)? = nil) -> FixtureTransactionResult {
        var result = FixtureTransactionResult(status: 7, value: 0)
        do { try access.withDirectory(capability) { result = run($0, operation: operation, stage: stage) } }
        catch { if result.status != 9 { result = FixtureTransactionResult(status: authorityStatus(error), value: 0) } }
        return result
    }
    // Explicit fresh grant for the same still-unlocked Core model. Reconciliation
    // is read-only: independent storage recovery must already have completed.
    func reauthorize(_ capability: WriteDirectoryCapability) throws -> FixtureCoreBinding {
        try access.withDirectory(capability) { lease in
            let observed = run(lease, operation: 4)
            guard observed.status == 0 else { throw FileAccessFailure.unavailable }
            let reauthorized = run(lease, operation: 5)
            guard reauthorized.status == 0 else { throw FileAccessFailure.unavailable }
        }
        return try FixtureCoreBinding(owner: owner, access: access, capability: capability)
    }
}
