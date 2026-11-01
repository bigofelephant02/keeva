import Foundation
import KeepluneNative

// Owned page locators and private-directory lease only. Rust determines whether
// records exist and are available; no recovery disposition is cached here.
final class NativeRecoveryCatalogScopeRegistration: @unchecked Sendable {
    let host: UInt64
    let registration: UInt64
    private let workspace: NativeRecoveryWorkspace
    private let names: [Data: String]
    private let provider: NativeRecoveryReadScopeProvider
    private let mutex = NSLock()
    private var closed = false
    init(host: UInt64, workspace: NativeRecoveryWorkspace,
         page: NativeRecoveryWorkspace.RecoveryCandidatePage, offset: Int) throws {
        guard offset >= 0, offset <= 8192, page.items.count <= 20 else { throw NativeCoreFailure(status: UInt32(KL_INVALID_ARGUMENT)) }
        let provider = NativeRecoveryReadScopeProvider(access: workspace.recoveryAccess, capability: workspace.recovery)
        var names: [UnsafeMutablePointer<UInt8>] = []
        defer { for pointer in names { pointer.deallocate() } }
        var candidates: [KlRecoveryCatalogCandidate] = []
        for item in page.items {
            guard item.sourceID.count == 32 else { throw NativeCoreFailure(status: UInt32(KL_INVALID_ARGUMENT)) }
            let bytes = Array(item.filename.utf8)
            guard !bytes.isEmpty, bytes.count <= 255 else { throw NativeCoreFailure(status: UInt32(KL_INVALID_ARGUMENT)) }
            let name = UnsafeMutablePointer<UInt8>.allocate(capacity: bytes.count)
            names.append(name)
            bytes.withUnsafeBufferPointer { name.initialize(from: $0.baseAddress!, count: $0.count) }
            var candidate = KlRecoveryCatalogCandidate()
            _ = withUnsafeMutableBytes(of: &candidate.source_id) { destination in item.sourceID.copyBytes(to: destination) }
            candidate.name = UnsafePointer(name); candidate.name_len = bytes.count
            candidates.append(candidate)
        }
        var registration: UInt64 = 0
        let code = candidates.withUnsafeBufferPointer {
            kl_recovery_catalog_scope_register(host, $0.baseAddress, $0.count, UInt64(offset),
                page.next.map(UInt64.init) ?? UInt64.max, provider.descriptor(), &registration)
        }
        guard code == KL_OK, registration != 0 else { throw NativeCoreFailure(status: code == KL_OK ? UInt32(KL_INTERNAL) : code) }
        self.host = host; self.registration = registration; self.workspace = workspace; self.provider = provider
        self.names = Dictionary(uniqueKeysWithValues: page.items.map { ($0.sourceID, $0.filename) })
    }
    // Only Rust's successfully projected page may authorize the still-legacy
    // open route. These are opaque locators, never caller-supplied IDs or status.
    func verifiedSelections() -> [Data: String]? {
        var bytes = [UInt8](repeating: 0, count: 20 * 32)
        var count: UInt32 = 0
        let code = bytes.withUnsafeMutableBufferPointer {
            kl_recovery_catalog_selection_ids(host, registration, $0.baseAddress, 20, &count)
        }
        guard code == KL_OK, count <= 20 else { return nil }
        var selections: [Data: String] = [:]
        for index in 0..<Int(count) {
            let id = Data(bytes[(index * 32)..<((index + 1) * 32)])
            guard id.contains(where: { $0 != 0 }), selections[id] == nil else { return nil }
            let name: String
            if let known = names[id] { name = known }
            else { name = (try? workspace.location(sourceID: id))?.location.filename ?? "未命名密码库" }
            selections[id] = name
        }
        return selections
    }
    deinit { close() }
    func close() {
        mutex.lock()
        guard !closed else { mutex.unlock(); return }
        closed = true; mutex.unlock()
        _ = kl_recovery_catalog_scope_unregister(host, registration)
        // Never shut down shared workspace access; its owner controls lifetime.
    }
}
