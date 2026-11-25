import Foundation
import Darwin
import KeepluneNative

// Exercise the compatibility C ABI without exposing it through the product adapter.
private extension NativeLocalWriteBinding {
    func stageAttachment(name: String, data: Data) throws -> String {
        let identity = try prepareSaveScopePort().scopeIdentity
        return try stageAttachment(name: name, data: data, identity: identity)
    }
    func discardStagedAttachment(_ token: String) throws {
        let identity = try prepareSaveScopePort().scopeIdentity
        let token = Array(token.utf8)
        let status = token.withUnsafeBufferPointer {
            kl_local_discard_staged_attachment(identity.host, identity.writer, identity.handle,
                identity.epoch, identity.registration, $0.baseAddress, $0.count)
        }
        guard status == KL_OK else { throw NativeCoreFailure(status: status) }
    }
}

private enum Failed: Error { case invariant(Int) }
private func check(_ value: Bool, line: Int = #line) throws { if !value { throw Failed.invariant(line) } }
private final class Scope: DirectoryWriteScopeBackend, @unchecked Sendable {
    let url: URL
    private let mutex = NSLock()
    private var allowed = true
    private var starts = 0, stops = 0
    init(_ url: URL) { self.url = url }
    func allow(_ value: Bool) { mutex.lock(); allowed = value; mutex.unlock() }
    func resolveWrite(_ data: Data) throws -> (url: URL, stale: Bool) { (url, false) }
    func startWrite(_ url: URL) -> Bool { mutex.lock(); defer { mutex.unlock() }; guard allowed else { return false }; starts += 1; return true }
    func stopWrite(_ url: URL) { mutex.lock(); stops += 1; mutex.unlock() }
    var balanced: Bool { mutex.lock(); defer { mutex.unlock() }; return starts == stops }
}
private struct ReadScope: BookmarkScopeBackend {
    let url: URL
    func resolve(_ bookmark: Data) throws -> (url: URL, stale: Bool) { (url, false) }
    func start(_ url: URL) -> Bool { true }
    func stop(_ url: URL) {}
}
private func bookmark() throws -> DirectoryWriteBookmark { try .restore(Data("keeplune-directory-write-v1\0local-synthetic".utf8)) }
private func directory() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("keeplune-local-api-synthetic-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    return root
}
private func source(_ host: UInt64, _ encrypted: Data) throws -> UInt64 {
    var source: UInt64 = 0, version: UInt64 = 123
    try check(kl_source_create(host, &source) == KL_OK)
    try check(kl_source_refresh(host, source, { _, _, _ in false }, nil, &version) == KL_STORAGE_UNAVAILABLE)
    try check(version == 0)
    let data = encrypted as NSData
    let status = withExtendedLifetime(data) {
        kl_source_refresh(host, source, { context, bytes, count in
            guard let context, let bytes, let count else { return false }
            let data = Unmanaged<NSData>.fromOpaque(context).takeUnretainedValue()
            bytes.pointee = data.bytes.assumingMemoryBound(to: UInt8.self)
            count.pointee = data.length
            return true
        }, Unmanaged.passUnretained(data).toOpaque(), &version)
    }
    try check(status == KL_OK)
    return source
}
private func host() throws -> UInt64 { var host: UInt64 = 0; try check(kl_host_create(&host) == KL_OK); return host }

private struct LockWitness {
    let host: UInt64
    let session: UInt64
    var revokedBeforeCleanup = false
    var hidAfterFailure = false
}

private func observeLock(_ raw: UnsafeMutableRawPointer?, _ step: UInt32) -> UInt32 {
    guard let witness = raw?.assumingMemoryBound(to: LockWitness.self) else {
        return UInt32(KL_INVALID_ARGUMENT)
    }
    if step == UInt32(KL_LOCK_SELECTION) {
        var status = KlSessionStatus()
        witness.pointee.revokedBeforeCleanup =
            kl_session_status(witness.pointee.host, witness.pointee.session, &status) == KL_INVALID_HANDLE
        return UInt32(KL_INTERNAL)
    }
    if step == UInt32(KL_LOCK_HIDE_SESSION) { witness.pointee.hidAfterFailure = true }
    return UInt32(KL_OK)
}

private func revokeBeforeNativeCleanup(_ encrypted: Data) throws {
    try check(kl_scoped_choose_original_file(true, true, true, true) == KL_ORIGINAL_FILE_DIRECTORY)
    try check(kl_scoped_choose_original_file(false, true, false, true) == KL_ORIGINAL_FILE_UNAVAILABLE)
    try check(kl_scoped_choose_original_file(false, true, false, false) == KL_ORIGINAL_FILE_SELECTED)
    try check(kl_scoped_choose_original_file(false, true, true, true) == KL_ORIGINAL_FILE_SELECTED)
    try check(kl_scoped_choose_original_file(false, false, true, false) == KL_ORIGINAL_FILE_UNAVAILABLE)
    let owner = try host()
    defer { _ = kl_host_destroy(owner) }
    let selected = try source(owner, encrypted)
    let first = try unlock(owner, selected, 0, editable: false)
    try check(kl_scoped_window_lock(owner, true, nil, nil) == KL_INVALID_ARGUMENT)
    try check(kl_scoped_window_destroy(owner, nil, nil) == KL_INVALID_ARGUMENT)
    var status = KlSessionStatus()
    try check(kl_session_status(owner, first.handle, &status) == KL_OK && status.unlocked == 1)
    var lock = LockWitness(host: owner, session: first.handle)
    var attempted = true
    try check(kl_scoped_reconcile_window_session(owner, first, observeLock, &lock, &attempted) == KL_OK)
    try check(!attempted && !lock.revokedBeforeCleanup && !lock.hidAfterFailure)
    let stale = KlSessionToken(handle: first.handle, epoch: first.epoch + 1)
    try check(kl_scoped_reconcile_window_session(owner, stale, observeLock, &lock, &attempted) == KL_INTERNAL)
    try check(attempted && lock.revokedBeforeCleanup && lock.hidAfterFailure)

    let second = try unlock(owner, selected, 0, editable: false)
    var departure = LockWitness(host: owner, session: second.handle)
    var notify = false
    try check(kl_scoped_source_departure(owner, nil, 0, UInt32(KL_DEPART_RELEASE),
        observeLock, &departure, &notify) == KL_INTERNAL)
    try check(departure.revokedBeforeCleanup && departure.hidAfterFailure)
    var ticket = KlSourceReadTicket()
    try check(kl_source_read_begin(owner, selected, &ticket) == KL_INVALID_HANDLE)
    try check(kl_scoped_source_departure(owner, nil, 0, UInt32(KL_DEPART_RETRY),
        { _, step in step == UInt32(KL_LOCK_SELECTION) ? UInt32(KL_OK) : UInt32(KL_INTERNAL) },
        nil, &notify) == KL_OK)

    let finalOwner = try host()
    defer { _ = kl_host_destroy(finalOwner) }
    let finalSource = try source(finalOwner, encrypted)
    let last = try unlock(finalOwner, finalSource, 0, editable: false)
    var disposal = LockWitness(host: finalOwner, session: last.handle)
    try check(kl_scoped_window_destroy(finalOwner, observeLock, &disposal) == KL_INTERNAL)
    try check(disposal.revokedBeforeCleanup && disposal.hidAfterFailure)
    try check(kl_host_destroy(finalOwner) == KL_INVALID_HANDLE)

    // Hostless windows have distinct native owners and no common retry record.
    try check(kl_close_startup_window(0, false, false, false, { _, _ in
        UInt32(KL_OK)
    }, nil) == KL_OK)
    try check(kl_close_startup_window(0, false, true, false, { _, _ in
        UInt32(KL_OK)
    }, nil) == KL_INVALID_ARGUMENT)
    try check(kl_scoped_source_departure(0, nil, 0, UInt32(KL_DEPART_TERMINATE), { _, step in
        step == UInt32(KL_LOCK_RECOVERY_READ) ? UInt32(KL_INTERNAL) : UInt32(KL_OK)
    }, nil, &notify) == KL_INTERNAL)
    try check(kl_scoped_source_departure(0, nil, 0, UInt32(KL_DEPART_RETRY), { _, _ in
        fatalError("hostless retry must not replay another window's effects")
    }, nil, &notify) == KL_OK)
    var effects: Set<UInt32> = []
    try check(kl_scoped_window_destroy(0, { raw, step in
        _ = raw?.assumingMemoryBound(to: Set<UInt32>.self).pointee.insert(step)
        return UInt32(KL_OK)
    }, &effects) == KL_OK)
    try check(effects.isSuperset(of: [UInt32(KL_LOCK_SELECTION), UInt32(KL_LOCK_RECOVERY_READ),
        UInt32(KL_LOCK_HIDE_SESSION), UInt32(KL_LOCK_CLIPBOARD), UInt32(KL_LOCK_DROP_SOURCE)]))
}

private struct SystemClipboardWithdrawal {
    var firstHost: UInt64
    var firstSession: UInt64
    var secondHost: UInt64
    var secondSession: UInt64
    var calls = 0
    var alreadyRetired = false
}

private struct SelectionPublicationWitness {
    let encrypted: Data
    let ticket: UInt64
    let previous: UInt64
    var candidate: UInt64 = 0
    var attemptedPublication = false
    var duplicateRejected = false
}

private func systemLockRetiresAllHosts(_ encrypted: Data) throws {
    let first = try host()
    defer { _ = kl_host_destroy(first) }
    let second = try host()
    defer { _ = kl_host_destroy(second) }
    let firstSource = try source(first, encrypted)
    let secondSource = try source(second, encrypted)
    let firstSession = try unlock(first, firstSource, 0, editable: false)
    let secondSession = try unlock(second, secondSource, 0, editable: false)

    var withdrawal = SystemClipboardWithdrawal(firstHost: first, firstSession: firstSession.handle,
                                               secondHost: second, secondSession: secondSession.handle)
    try check(kl_system_lock_sessions_with_clipboard({ raw in
        guard let raw else { return false }
        let witness = raw.assumingMemoryBound(to: SystemClipboardWithdrawal.self)
        witness.pointee.calls += 1
        var status = KlSessionStatus()
        witness.pointee.alreadyRetired =
            kl_session_status(witness.pointee.firstHost, witness.pointee.firstSession, &status) == KL_INVALID_HANDLE &&
            kl_session_status(witness.pointee.secondHost, witness.pointee.secondSession, &status) == KL_INVALID_HANDLE
        return false
    }, &withdrawal) == KL_STORAGE_UNAVAILABLE)
    try check(withdrawal.calls == 1 && withdrawal.alreadyRetired)
    var status = KlSessionStatus()
    try check(kl_session_status(first, firstSession.handle, &status) == KL_INVALID_HANDLE)
    try check(kl_session_status(second, secondSession.handle, &status) == KL_INVALID_HANDLE)
    _ = try unlock(first, firstSource, 0, editable: false)
    _ = try unlock(second, secondSource, 0, editable: false)
    try check(kl_system_lock_sessions() == KL_OK)
}

private func scopedSelection(_ encrypted: Data) throws {
    try check(kl_scoped_created_location(0, 0, 0, { _, _ in
        fatalError("an invalid creation receipt must not borrow a file grant")
    }, nil) != KL_OK)
    // Withdrawing one previously revoked result only detaches its native view.
    try check(kl_scoped_window_lock(0, false, { _, step in
        switch step {
        case UInt32(KL_LOCK_RECOVERY_CLEANUP), UInt32(KL_LOCK_ORDINARY_UNLOCK),
             UInt32(KL_LOCK_RECOVERY_READ), UInt32(KL_LOCK_EDITING_AUTHORIZATION),
             UInt32(KL_LOCK_ATTACHMENT_READ), UInt32(KL_LOCK_ATTACHMENT_OUTPUT),
             UInt32(KL_LOCK_HIDE_SESSION), UInt32(KL_LOCK_CLIPBOARD):
            return UInt32(KL_OK)
        default: return UInt32(KL_INTERNAL)
        }
    }, nil) == KL_OK)
    var hidAfterFailure = false
    let partial = kl_scoped_window_lock(0, false, { context, step in
        if step == UInt32(KL_LOCK_RECOVERY_READ) { return UInt32(KL_INTERNAL) }
        if step == UInt32(KL_LOCK_HIDE_SESSION) { context?.assumingMemoryBound(to: Bool.self).pointee = true }
        return UInt32(KL_OK)
    }, &hidAfterFailure)
    try check(partial == KL_INTERNAL && hidAfterFailure)
    try check(kl_scoped_release_status(UInt32(KL_INVALID_HANDLE)) == KL_OK)
    try check(kl_scoped_authority_release_status(UInt32(KL_STALE_EPOCH)) == KL_OK)
    var initial: UInt64 = 0, next: UInt64 = 0
    try check(kl_scoped_selection_begin(&initial) == KL_OK)
    try check(kl_scoped_replace_selection(initial, initial, { _, step in
        step == UInt32(KL_SELECTION_DROP_GRANTS) ? UInt32(KL_INTERNAL) : UInt32(KL_OK)
    }, nil, &next) == KL_INTERNAL && next == 0)
    try check(kl_scoped_replace_selection(initial, initial, { _, _ in UInt32(KL_OK) }, nil, &next) == KL_OK)
    try check(kl_scoped_prepared_selection(next, true, { _, _ in UInt32(KL_OK) }, nil) == KL_STALE_EPOCH)
    try check(kl_scoped_selection_revoke(next) == KL_OK)
    let previous = try host()
    defer { _ = kl_host_destroy(previous) }
    let receipt = KlSessionToken(handle: 1, epoch: 1)
    var matched = false
    var hidden = false
    try check(kl_scoped_session_withdraw(previous, receipt, true, { context, step in
        if step == UInt32(KL_LOCK_HIDE_SESSION) { context?.assumingMemoryBound(to: Bool.self).pointee = true }
        return step == UInt32(KL_LOCK_CLIPBOARD) ? UInt32(KL_STORAGE_UNAVAILABLE) : UInt32(KL_OK)
    }, &hidden, &matched) == KL_STORAGE_UNAVAILABLE && matched && hidden)
    try check(kl_scoped_session_admission(previous) == KL_COMMIT_UNCERTAIN)
    let unrelated = KlSessionToken(handle: receipt.handle, epoch: receipt.epoch + 1)
    try check(kl_scoped_session_withdraw(previous, unrelated, false, { _, _ in
        fatalError("an unrelated receipt cannot release pending effects")
    }, nil, &matched) == KL_OK && !matched)
    var retries = 0
    try check(kl_scoped_session_withdraw(previous, receipt, false, { context, step in
        context?.assumingMemoryBound(to: Int.self).pointee += 1
        return step == UInt32(KL_LOCK_CLIPBOARD) ? UInt32(KL_OK) : UInt32(KL_INTERNAL)
    }, &retries, &matched) == KL_OK && matched && retries == 1)
    try check(kl_scoped_session_admission(previous) == KL_OK)
    let identity = Array(repeating: UInt8(1), count: 32)
    let wrong = Array(repeating: UInt8(2), count: 32)
    var revoked: UInt64 = 0, cancelledHost: UInt64 = 0
    try check(kl_scoped_selection_begin(&revoked) == KL_OK)
    defer { _ = kl_scoped_selection_revoke(revoked) }
    try check(kl_scoped_selection_prepare(revoked, previous, 0, 0, 0, &cancelledHost) == KL_CONFLICT)
    // A short header must fail before a stable locator can be requested.
    let malformed = kl_scoped_selection_inspect(revoked, nil, { _, _, count in
        count?.pointee = 0
        return true
    }, { _, _, _ in preconditionFailure("unexpected lookup") }, nil)
    try check(malformed != KL_OK)
    try identity.withUnsafeBufferPointer { actual in
        try wrong.withUnsafeBufferPointer { expected in
            try check(kl_scoped_selection_ready(revoked, actual.baseAddress, expected.baseAddress) == KL_CONFLICT)
        }
        try check(kl_scoped_selection_ready(revoked, actual.baseAddress, actual.baseAddress) == KL_OK)
    }
    try check(kl_scoped_selection_prepare(revoked, previous, previous, 1, 1, &cancelledHost) == KL_INVALID_ARGUMENT)
    try check(kl_scoped_selection_prepare(revoked, previous, 0, 0, 0, &cancelledHost) == KL_OK)
    let cancelledSource = try source(cancelledHost, encrypted)
    try check(kl_scoped_selection_revoke(revoked) == KL_OK)
    let lateActivation = kl_scoped_selection_activate(revoked, previous, true, 0, 0, 0, { _, step, _, facts in
        if [UInt32(KL_SELECTION_DROP_GRANTS), UInt32(KL_SELECTION_CLOSE_CREATION), UInt32(KL_SELECTION_RETIRED)].contains(step) { return UInt32(KL_OK) }
        guard step == UInt32(KL_SELECTION_CURRENT), let facts else { return UInt32(KL_INTERNAL) }
        facts.pointee.available = true
        return UInt32(KL_OK)
    }, nil)
    try check(lateActivation == KL_STALE_EPOCH)
    try check(kl_scoped_selection_publish(revoked, cancelledSource, previous, { _, _ in
        fatalError("stale candidate must not release another source's grants")
    }, nil) == KL_STALE_EPOCH)
    var unused: UInt64 = 0
    try check(kl_source_create(cancelledHost, &unused) == KL_INVALID_HANDLE)
    try check(kl_source_create(previous, &unused) == KL_OK)

    var uncommitted: UInt64 = 0
    try check(kl_scoped_selection_begin(&uncommitted) == KL_OK)
    defer { _ = kl_scoped_selection_revoke(uncommitted) }
    try identity.withUnsafeBufferPointer {
        try check(kl_scoped_selection_ready(uncommitted, $0.baseAddress, nil) == KL_OK)
    }
    var witness = SelectionPublicationWitness(encrypted: encrypted, ticket: uncommitted, previous: previous)
    try check(kl_scoped_selection_activate(uncommitted, previous, true, 0, 0, 0, { raw, step, host, facts in
        guard let witness = raw?.assumingMemoryBound(to: SelectionPublicationWitness.self), let facts else {
            return UInt32(KL_INVALID_ARGUMENT)
        }
        switch step {
        case UInt32(KL_SELECTION_CURRENT):
            var competingHost: UInt64 = 1
            let status = kl_scoped_selection_prepare(witness.pointee.ticket, witness.pointee.previous, 0, 0, 0, &competingHost)
            guard status == KL_CONFLICT && competingHost == 0 else { return UInt32(KL_INTERNAL) }
            facts.pointee.available = true
        case UInt32(KL_SELECTION_SOURCE):
            witness.pointee.candidate = host
            let duplicate = kl_scoped_selection_activate(witness.pointee.ticket, witness.pointee.previous, true, 0, 0, 0, { _, _, _, _ in
                fatalError("a duplicate activation must not invoke candidate effects")
            }, nil)
            guard duplicate == KL_CONFLICT else { return UInt32(KL_INTERNAL) }
            witness.pointee.duplicateRejected = true
            guard let prepared = try? source(host, witness.pointee.encrypted) else { return UInt32(KL_INTERNAL) }
            facts.pointee.source = prepared
        case UInt32(KL_SELECTION_PUBLISH): witness.pointee.attemptedPublication = true
        default: break
        }
        return UInt32(KL_OK)
    }, &witness) == KL_STALE_EPOCH)
    try check(witness.attemptedPublication && witness.duplicateRejected && witness.candidate != 0)
    var checkSource: UInt64 = 0
    try check(kl_source_create(witness.candidate, &checkSource) == KL_INVALID_HANDLE)
    try check(kl_source_create(previous, &checkSource) == KL_OK)

    var adopted: UInt64 = 0, candidate: UInt64 = 0
    try check(kl_scoped_selection_begin(&adopted) == KL_OK)
    defer { _ = kl_scoped_selection_revoke(adopted); _ = kl_host_destroy(candidate) }
    try identity.withUnsafeBufferPointer {
        try check(kl_scoped_selection_ready(adopted, $0.baseAddress, nil) == KL_OK)
    }
    try check(kl_scoped_selection_prepare(adopted, previous, 0, 0, 0, &candidate) == KL_OK)
    let prepared = try source(candidate, encrypted)
    try check(kl_scoped_selection_commit(adopted, prepared, 0) == KL_STALE_EPOCH)
    try check(kl_scoped_selection_publish(adopted, unused, previous, { _, _ in
        fatalError("a foreign source must not release the previous source's grants")
    }, nil) == KL_INVALID_HANDLE)
    var pendingRead = KlSourceReadTicket()
    try check(kl_source_read_begin(candidate, prepared, &pendingRead) == KL_OK)
    try check(kl_scoped_selection_publish(adopted, prepared, previous, { _, _ in
        fatalError("an unfinished source read must not release the previous source's grants")
    }, nil) == KL_CONFLICT)
    try check(kl_source_read_cancel(candidate, pendingRead) == KL_OK)
    try check(kl_scoped_selection_publish(adopted, prepared, previous, { _, _ in UInt32(KL_INTERNAL) }, nil) == KL_INTERNAL)
    try check(kl_scoped_selection_publish(adopted, prepared, previous, { _, _ in UInt32(KL_OK) }, nil) == KL_OK)
    try check(kl_scoped_selection_discard(adopted) == KL_OK)
    try check(kl_source_create(previous, &unused) == KL_INVALID_HANDLE)
    try check(kl_source_create(candidate, &unused) == KL_OK)
    try identity.withUnsafeBufferPointer { selection in
        try check(kl_scoped_source_retry_retirement(candidate, selection.baseAddress, selection.count, 1) == KL_NOT_FOUND)
        try check(kl_scoped_source_retire(candidate, selection.baseAddress, selection.count) == KL_OK)
        try check(kl_scoped_source_retry_retirement(candidate, selection.baseAddress, selection.count, 1) == KL_NOT_FOUND)
    }
    try check(kl_scoped_source_retry_retirement(candidate, nil, 0, 0) == KL_OK)
    // Source retirement can succeed while a single native grant fails. Retry
    // must still know that old selection after the window has dropped its label.
    let departing = try host()
    defer { _ = kl_host_destroy(departing) }
    var notify = false
    try identity.withUnsafeBufferPointer { id in
        try check(kl_scoped_source_departure(departing, id.baseAddress, id.count, UInt32(KL_DEPART_RELEASE),
            { _, step in step == UInt32(KL_LOCK_RECOVERY_READ) ? UInt32(KL_INTERNAL) : UInt32(KL_OK) }, nil, &notify) == KL_INTERNAL)
        try check(notify)
        var calls = 0
        try check(kl_scoped_source_departure(departing, id.baseAddress, id.count, UInt32(KL_DEPART_RETRY),
            { raw, step in
                raw?.assumingMemoryBound(to: Int.self).pointee += 1
                return step == UInt32(KL_LOCK_RECOVERY_READ) ? UInt32(KL_OK) : UInt32(KL_INTERNAL)
            }, &calls, &notify) == KL_OK)
        try check(calls == 1 && !notify)
    }
    var retiredTicket = KlSourceReadTicket()
    try check(kl_source_read_begin(candidate, prepared, &retiredTicket) == KL_INVALID_HANDLE)
}
private func credentials(_ mode: Int) -> (Data?, Data?) {
    (mode == 2 ? nil : Data((mode == 3 ? "" : "fixture-only").utf8), mode == 0 ? nil : Data(repeating: 7, count: 32))
}
private func unlock(_ host: UInt64, _ source: UInt64, _ mode: Int, editable: Bool = true) throws -> KlSessionToken {
    let (p, k) = credentials(mode)
    if editable { return try NativeLocalWriteBinding.unlockSource(host: host, source: source, password: p, keyfile: k) }
    let password = p ?? Data(), keyfile = k ?? Data()
    let flags = (p == nil ? 0 : UInt32(KL_CREDENTIAL_PASSWORD)) | (k == nil ? 0 : UInt32(KL_CREDENTIAL_KEY_FILE))
    var token = KlSessionToken()
    let code = password.withUnsafeBytes { pb in keyfile.withUnsafeBytes { kb in
        if editable { return kl_local_source_unlock(host, source, p == nil ? nil : pb.bindMemory(to: UInt8.self).baseAddress, pb.count,
            k == nil ? nil : kb.bindMemory(to: UInt8.self).baseAddress, kb.count, flags, &token) }
        return kl_source_unlock(host, source, p == nil ? nil : pb.bindMemory(to: UInt8.self).baseAddress, pb.count,
            k == nil ? nil : kb.bindMemory(to: UInt8.self).baseAddress, kb.count, flags, &token)
    } }
    try check(code == KL_OK); return token
}
private func entry(_ host: UInt64, _ token: KlSessionToken) throws -> String {
    var bytes = [UInt8](repeating: 0, count: 64 * 1024), count = 0
    let code = bytes.withUnsafeMutableBufferPointer { kl_entries_page(host, token, 0, 1, $0.baseAddress, $0.count, &count) }
    try check(code == KL_OK)
    let object = try JSONSerialization.jsonObject(with: Data(bytes.prefix(count))) as? [String: Any]
    guard let entries = object?["entries"] as? [[String: Any]], let id = entries.first?["id"] as? String else { throw Failed.invariant(#line) }
    return id
}
private func title(_ host: UInt64, _ token: KlSessionToken, _ entry: String) throws -> String {
    var bytes = [UInt8](repeating: 0, count: 64 * 1024), count = 0
    defer { _ = bytes.withUnsafeMutableBytes { $0.initializeMemory(as: UInt8.self, repeating: 0) } }
    let id = Array(entry.utf8), field = Array("Title".utf8)
    let code = id.withUnsafeBufferPointer { id in field.withUnsafeBufferPointer { name in bytes.withUnsafeMutableBufferPointer {
        kl_entry_field(host, token, id.baseAddress, id.count, name.baseAddress, name.count, $0.baseAddress, $0.count, &count)
    } } }
    try check(code == KL_OK)
    guard let object = try JSONSerialization.jsonObject(with: Data(bytes.prefix(count))) as? [String: Any], let value = object["value"] as? String else { throw Failed.invariant(#line) }
    return value
}
private func fields(_ value: String) throws -> Data { try JSONSerialization.data(withJSONObject: [["name": "Title", "value": value, "protected": NSNull()]]) }
private func probe(_ access: NativeWriteDirectoryAccess, _ cap: WriteDirectoryCapability, _ id: Data, _ original: Data) throws -> UInt32 {
    var value: UInt32 = 0
    let code = try access.withDirectory(cap) { lease in try withLocalDirectoryScope(lease) { scope in
        id.withUnsafeBytes { identity in original.withUnsafeBytes { bytes in
            kl_local_recovery_probe(scope, identity.bindMemory(to: UInt8.self).baseAddress, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, &value)
        } }
    } }
    try check(code == KL_OK); return value
}
private func writable(_ host: UInt64, _ token: KlSessionToken) throws -> Bool {
    var bytes = [UInt8](repeating: 0, count: 4096), count = 0
    let code = bytes.withUnsafeMutableBufferPointer { kl_session_write_status(host, token, $0.baseAddress, $0.count, &count) }
    try check(code == KL_OK)
    guard let object = try JSONSerialization.jsonObject(with: Data(bytes.prefix(count))) as? [String: Any], let flag = object["can_save"] as? Bool else { throw Failed.invariant(#line) }
    return flag
}
private func roundtrip(_ original: Data, _ mode: Int) throws {
    let root = try directory(), recoveryRoot = try directory()
    defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: recoveryRoot) }
    let name = "合成 密码🌙.KDBX", file = root.appendingPathComponent("合成 密码🌙.KDBX")
    try original.write(to: file, options: .withoutOverwriting)
    let vScope = Scope(root)
    let vAccess = NativeWriteDirectoryAccess(backend: vScope)
    // All four modes now use the actual private-container bootstrap and durable
    // random source map, not an injected external-directory recovery backend.
    var workspace: NativeRecoveryWorkspace? = try .open(applicationSupport: recoveryRoot, applicationIdentifier: "dev.keeplune.synthetic-local")
    var rAccess = workspace!.recoveryAccess, r = workspace!.recovery
    let identity = try workspace!.sourceIdentity(forVaultAt: file)
    defer { vAccess.shutdown(); rAccess.shutdown() }
    let v = try vAccess.openBookmark(bookmark())
    var firstHost = try host()
    let firstSource = try source(firstHost, original), token = try unlock(firstHost, firstSource, mode)
    try check(!writable(firstHost, token))
    let readToken = try unlock(firstHost, firstSource, mode, editable: false)
    try check(!writable(firstHost, readToken))
    do {
        _ = try NativeLocalWriteBinding.bindLegacy(host: firstHost, token: readToken, name: name, sourceID: identity, vaultAccess: vAccess, vault: v, recoveryAccess: rAccess, recovery: r)
        throw Failed.invariant(#line)
    } catch let failure as NativeCoreFailure { try check(failure.status == KL_UNSUPPORTED_FORMAT) }
    try check(kl_session_close(firstHost, readToken.handle) == KL_OK)
    let id = try entry(firstHost, token)
    var binding: NativeLocalWriteBinding? = try NativeLocalWriteBinding.bindLegacy(host: firstHost, token: token, name: name, sourceID: identity, vaultAccess: vAccess, vault: v, recoveryAccess: rAccess, recovery: r)
    try check(writable(firstHost, token))
    try check(binding!.acceptsSession(handle: token.handle, epoch: token.epoch))
    try check(!binding!.acceptsSession(handle: token.handle, epoch: token.epoch + 1))
    try check(!binding!.acceptsSession(handle: readToken.handle, epoch: readToken.epoch))
    try check(binding!.state().phase == 0 && probe(rAccess, r, identity, original) == 0)
    let preparedPort = try binding!.prepareSaveScopePort()
    let samePort = try binding!.prepareSaveScopePort()
    try check(preparedPort.scopeIdentity.registration == samePort.scopeIdentity.registration)
    try check(preparedPort.scopeIdentity.handle == token.handle && preparedPort.scopeIdentity.epoch == token.epoch)
    do {
        let input = root.appendingPathComponent("synthetic-descriptor.bin")
        try Data([9, 0, 253]).write(to: input, options: .withoutOverwriting)
        let descriptor = input.withUnsafeFileSystemRepresentation { path in
            path.map { Darwin.open($0, O_RDWR | O_CLOEXEC) } ?? -1
        }
        try check(descriptor >= 0)
        defer { Darwin.close(descriptor) }
        try check(lseek(descriptor, 1, SEEK_SET) == 1)
        let scope = preparedPort.scopeIdentity
        let filename = Array(input.lastPathComponent.utf8)
        var outToken = [UInt8](repeating: 1, count: 65)
        var outSize = -1
        func stage(_ registration: UInt64) -> UInt32 {
            filename.withUnsafeBufferPointer { name in
                outToken.withUnsafeMutableBufferPointer { result in
                    kl_local_stage_attachment_fd(scope.host, scope.writer, scope.handle,
                        scope.epoch, registration, name.baseAddress, name.count,
                        descriptor, result.baseAddress, result.count, &outSize)
                }
            }
        }
        try check(stage(scope.registration) == KL_OK)
        try check(outSize == 3 && outToken[64] == 0 && lseek(descriptor, 0, SEEK_CUR) == 1)
        try binding!.discardStagedAttachment(String(decoding: outToken.prefix(64), as: UTF8.self))
        let reads = NativeFileAccess(backend: ReadScope(url: input))
        defer { reads.shutdown() }
        let grant = try reads.openBookmark(Data([1]))
        var borrowed: Int32 = -1
        let staged = try reads.withReadableDescriptor(grant) { descriptor, confirm in
            borrowed = descriptor
            return try binding!.stageAttachment(name: input.lastPathComponent, descriptor: descriptor, identity: scope, confirm: confirm)
        }
        try check(staged.size == 3 && staged.token.utf8.count == 64)
        try check(fcntl(borrowed, F_GETFD) == -1 && errno == EBADF)
        try binding!.discardStagedAttachment(staged.token)
        do {
            _ = try reads.withReadableDescriptor(grant) { descriptor, _ in
                try binding!.stageAttachment(name: input.lastPathComponent, descriptor: descriptor,
                    identity: scope, confirm: { false })
            }
            throw Failed.invariant(#line)
        } catch let error as NativeCoreFailure {
            try check(error.status == KL_CONFLICT)
        }
        try check(stage(scope.registration + 1) == KL_STALE_EPOCH)
        try check(outSize == 0 && outToken[0] == 0)
        try check(ftruncate(descriptor, off_t(NativeFileAccess.maxSnapshotBytes + 1)) == 0)
        try check(stage(scope.registration) == KL_RESOURCE_LIMIT)
        try check(outSize == 0 && outToken[0] == 0)
    }
    let stagedToken = try binding!.stageAttachment(name: "synthetic-stage.bin", data: Data([9, 0, 253]))
    try check(stagedToken.utf8.count == 64)
    try binding!.discardStagedAttachment(stagedToken)
    // Discard is idempotent and never changes the vault candidate/revision.
    try binding!.discardStagedAttachment(stagedToken)
    _ = try binding!.stageAttachment(name: "synthetic-empty.bin", data: Data())
    try binding!.discardStagedAttachments()
    try check(binding!.state().phase == 0 && binding!.state().revision == 0)
    do {
        _ = try binding!.stageAttachment(name: "../invalid.bin", data: Data())
        throw Failed.invariant(#line)
    } catch let failure as NativeCoreFailure { try check(failure.status == KL_INVALID_ARGUMENT) }
    try preparedPort.unregister()
    do { try preparedPort.unregister(); throw Failed.invariant(#line) }
    catch let failure as NativeCoreFailure { try check(failure.status == KL_INVALID_HANDLE) }
    let closeWithdrawnPort = try binding!.prepareSaveScopePort()
    try check(preparedPort.scopeIdentity.registration != closeWithdrawnPort.scopeIdentity.registration)
    do { try preparedPort.unregister(); throw Failed.invariant(#line) }
    catch let failure as NativeCoreFailure { try check(failure.status == KL_STALE_EPOCH) }

    try binding!.edit(entry: id, fields: fields("synthetic-first"))
    try check(binding!.state().phase == 1 && binding!.state().revision == 1)
    try check(Data(contentsOf: file) == original && probe(rAccess, r, identity, original) == 1)
    do {
        _ = try NativeLocalWriteBinding.savedRecoveryObservation(sourceID: identity, observed: original, access: rAccess, capability: r)
        throw Failed.invariant(#line)
    } catch let failure as NativeCoreFailure { try check(failure.status == KL_CONFLICT) }
    try check(kl_host_lock_all(firstHost) == KL_OK)
    binding = nil
    do { try closeWithdrawnPort.unregister(); throw Failed.invariant(#line) }
    catch let failure as NativeCoreFailure { try check(failure.status == KL_INVALID_HANDLE) }
    try check(kl_host_destroy(firstHost) == KL_OK)
    firstHost = 0
    rAccess.shutdown(); workspace = nil
    workspace = try .open(applicationSupport: recoveryRoot, applicationIdentifier: "dev.keeplune.synthetic-local")
    try check(workspace!.sourceIdentity(forVaultAt: file) == identity)
    rAccess = workspace!.recoveryAccess; r = workspace!.recovery
    let reopened = try host(); defer { _ = kl_host_destroy(reopened) }
    let freshSource = try source(reopened, original), (password, keyfile) = credentials(mode)
    do {
        _ = try NativeLocalWriteBinding.restore(host: reopened, source: freshSource, name: name, sourceID: identity,
            password: Data("synthetic-wrong".utf8), keyfile: keyfile, vaultAccess: vAccess, vault: v, recoveryAccess: rAccess, recovery: r)
        throw Failed.invariant(#line)
    } catch let failure as NativeCoreFailure { try check(failure.status == KL_AUTHENTICATION_FAILED) }
    let (restored, freshToken) = try NativeLocalWriteBinding.restore(host: reopened, source: freshSource, name: name, sourceID: identity,
        password: password, keyfile: keyfile, vaultAccess: vAccess, vault: v, recoveryAccess: rAccess, recovery: r)
    try check(restored.state().phase == 1 && title(reopened, freshToken, id) == "synthetic-first")
    try restored.edit(entry: id, fields: fields("synthetic-second"))
    let unconfirmed = Data(#"{"kind":"edit_metadata","revision":2,"history_max_items":0}"#.utf8)
    do { try restored.mutate(unconfirmed); throw Failed.invariant(#line) }
    catch let failure as NativeCoreFailure { try check(failure.status == KL_INVALID_ARGUMENT) }
    let stale = Data(#"{"kind":"edit_metadata","revision":1,"name":"synthetic-stale"}"#.utf8)
    do { try restored.mutate(stale); throw Failed.invariant(#line) }
    catch let failure as NativeCoreFailure { try check(failure.status == KL_CONFLICT) }
    try check(restored.state().revision == 2 && Data(contentsOf: file) == original)
    let metadata = Data(#"{"kind":"edit_metadata","revision":2,"name":"Synthetic settings 🌙","history_max_items":0,"history_max_size":-1,"confirm_history_pruning":true,"recycle_bin_enabled":false}"#.utf8)
    try restored.mutate(metadata)
    try check(restored.state().revision == 3 && Data(contentsOf: file) == original)
    let trash = try JSONSerialization.data(withJSONObject: ["kind": "trash_entry", "id": id])
    do { try restored.mutate(trash); throw Failed.invariant(#line) }
    catch let failure as NativeCoreFailure { try check(failure.status == KL_INVALID_ARGUMENT) }
    try check(restored.state().revision == 3 && Data(contentsOf: file) == original)
    try restored.save()
    try check(restored.state().phase == 0 && restored.state().saved_revision == 3)
    let saved = try Data(contentsOf: file)
    try check(saved != original && probe(rAccess, r, identity, saved) == 2)
    let reader = try host(); defer { _ = kl_host_destroy(reader) }
    let readSource = try source(reader, saved), read = try unlock(reader, readSource, mode, editable: false)
    try check(title(reader, read, id) == "synthetic-second")
    var metadataBytes = [UInt8](repeating: 0, count: 8192), metadataCount = 0
    defer { _ = metadataBytes.withUnsafeMutableBytes { $0.initializeMemory(as: UInt8.self, repeating: 0) } }
    let nameCode = metadataBytes.withUnsafeMutableBufferPointer {
        kl_session_vault_name(reader, read, $0.baseAddress, $0.count, &metadataCount)
    }
    try check(nameCode == KL_OK)
    try check((try JSONSerialization.jsonObject(with: Data(metadataBytes.prefix(metadataCount)), options: .fragmentsAllowed) as? String) == "Synthetic settings 🌙")
    let entryBytes = Array(id.utf8)
    let historyCode = entryBytes.withUnsafeBufferPointer { entry in
        metadataBytes.withUnsafeMutableBufferPointer {
            kl_entry_history(reader, read, entry.baseAddress, entry.count, 0, 100, $0.baseAddress, $0.count, &metadataCount)
        }
    }
    try check(historyCode == KL_OK)
    let history = try JSONSerialization.jsonObject(with: Data(metadataBytes.prefix(metadataCount))) as? [String: Any]
    try check((history?["total"] as? Int) == 0)

    try check(kl_host_lock_all(reopened) == KL_OK && kl_host_lock_all(reader) == KL_OK)
    let reads = NativeFileAccess(backend: ReadScope(url: file)); defer { reads.shutdown() }
    let readGrant = try reads.openBookmark(Data("synthetic-read".utf8))
    let observed = try reads.read(readGrant)
    let savedObservation = try NativeLocalWriteBinding.savedRecoveryObservation(sourceID: identity, observed: observed.bytes, access: rAccess, capability: r)
    do {
        try NativeLocalWriteBinding.retireSavedRecovery(savedObservation, expectedHash: Data(repeating: 0, count: 32), name: name,
            reads: reads, read: readGrant, writes: vAccess, vault: v, recoveryAccess: rAccess, recovery: r)
        throw Failed.invariant(#line)
    } catch let failure as NativeCoreFailure { try check(failure.status == KL_CONFLICT) }
    try check(probe(rAccess, r, identity, saved) == 2)
    try NativeLocalWriteBinding.retireSavedRecovery(savedObservation, expectedHash: observed.observation.sha256, name: name,
        reads: reads, read: readGrant, writes: vAccess, vault: v, recoveryAccess: rAccess, recovery: r)
    try check(probe(rAccess, r, identity, saved) == 0 && Data(contentsOf: file) == saved)
    try check(vScope.balanced)
}
private func permissionAndConflict(_ original: Data) throws {
    for failureMode in 0...2 {
        let recoveryDenied = failureMode == 1
        let root = try directory(), recoveryRoot = try directory()
        defer { _ = chmod(root.path, 0o700); _ = chmod(recoveryRoot.path, 0o700); try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: recoveryRoot) }
        let file = root.appendingPathComponent("vault.kdbx"); try original.write(to: file)
        let vScope = Scope(root), rScope = Scope(recoveryRoot)
        let vAccess = NativeWriteDirectoryAccess(backend: vScope), rAccess = NativeWriteDirectoryAccess(backend: rScope)
        defer { vAccess.shutdown(); rAccess.shutdown() }
        let v = try vAccess.openBookmark(bookmark()), r = try rAccess.openBookmark(bookmark()), identity = Data(repeating: 19, count: 32)
        let host = try host(); defer { _ = kl_host_destroy(host) }
        let source = try source(host, original), token = try unlock(host, source, 0), id = try entry(host, token)
        let binding = try NativeLocalWriteBinding.bindLegacy(host: host, token: token, name: "vault.kdbx", sourceID: identity, vaultAccess: vAccess, vault: v, recoveryAccess: rAccess, recovery: r)
        let oldTitle = try title(host, token, id)
        if recoveryDenied {
            try check(chmod(recoveryRoot.path, 0o500) == 0)
            do { try binding.edit(entry: id, fields: fields("refused")); throw Failed.invariant(#line) }
            catch FileAccessFailure.permissionDenied {}
            try check(title(host, token, id) == oldTitle && Data(contentsOf: file) == original)
            try check(chmod(recoveryRoot.path, 0o700) == 0)
        } else {
            try binding.edit(entry: id, fields: fields("synthetic-dirty"))
            if failureMode == 2 { try check(chmod(root.path, 0o500) == 0) } else { vScope.allow(false) }
            do { try binding.save(); throw Failed.invariant(#line) }
            catch FileAccessFailure.permissionDenied {}
            try check(chmod(root.path, 0o700) == 0); vScope.allow(true)
            try check(Data(contentsOf: file) == original)
        }
        try check(!writable(host, token))
        let freshV = try vAccess.openBookmark(bookmark()), freshR = try rAccess.openBookmark(bookmark())
        let fresh = try binding.reauthorized(vaultAccess: vAccess, vault: freshV, recoveryAccess: rAccess, recovery: freshR)
        try check(writable(host, token))
        try fresh.edit(entry: id, fields: fields("synthetic-retry"))
        try fresh.save(); try check(fresh.state().phase == 0)
        try check(vScope.balanced && rScope.balanced)
    }
}
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var action: (@Sendable () -> Void)?
    func arm(_ body: @escaping @Sendable () -> Void) { lock.lock(); action = body; lock.unlock() }
    func fire() { lock.lock(); let body = action; action = nil; lock.unlock(); body?() }
}
private func postSaveRevocation(_ original: Data) throws {
    let root = try directory(), recoveryRoot = try directory()
    defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: recoveryRoot) }
    let file = root.appendingPathComponent("vault.kdbx"); try original.write(to: file)
    let hook = Once(), vScope = Scope(root), rScope = Scope(recoveryRoot)
    let vAccess = NativeWriteDirectoryAccess(backend: vScope, afterAccess: { hook.fire() }), rAccess = NativeWriteDirectoryAccess(backend: rScope)
    defer { vAccess.shutdown(); rAccess.shutdown() }
    let v = try vAccess.openBookmark(bookmark()), r = try rAccess.openBookmark(bookmark()), identity = Data(repeating: 31, count: 32)
    let host = try host(); defer { _ = kl_host_destroy(host) }
    let source = try source(host, original), token = try unlock(host, source, 0), id = try entry(host, token)
    let binding = try NativeLocalWriteBinding.bindLegacy(host: host, token: token, name: "vault.kdbx", sourceID: identity, vaultAccess: vAccess, vault: v, recoveryAccess: rAccess, recovery: r)
    try binding.edit(entry: id, fields: fields("synthetic-committed"))
    hook.arm { vAccess.revoke(v) }
    do { try binding.save(); throw Failed.invariant(#line) }
    catch let failure as NativeCoreFailure { try check(failure.status == KL_COMMIT_UNCERTAIN) }
    let saved = try Data(contentsOf: file)
    try check(saved != original && probe(rAccess, r, identity, saved) == 2)
    let freshV = try vAccess.openBookmark(bookmark())
    let fresh = try binding.reauthorized(vaultAccess: vAccess, vault: freshV, recoveryAccess: rAccess, recovery: r)
    try check(fresh.state().phase == 0 && fresh.state().saved_revision == 1)
    try check(vScope.balanced && rScope.balanced)
}
private final class BadPublication {
    let lease: NativeWriteDirectoryLease
    let double: Bool
    init(_ lease: NativeWriteDirectoryLease, double: Bool) { self.lease = lease; self.double = double }
}
private func badOwner(_ pointer: UnsafeMutableRawPointer?) -> BadPublication { Unmanaged<BadPublication>.fromOpaque(pointer!).takeUnretainedValue() }
// Harness-only ownership witness; never included in the application.
private final class PortWitness: @unchecked Sendable {
    private let lock = NSLock()
    private var retained = 0, released = 0, invoked = 0
    func retainOwner() { lock.lock(); retained += 1; lock.unlock() }
    func releaseOwner() { lock.lock(); released += 1; lock.unlock() }
    func invokedScopes() { lock.lock(); invoked += 1; lock.unlock() }
    var counts: (Int, Int, Int) { lock.lock(); defer { lock.unlock() }; return (retained, released, invoked) }
}
private final class HarnessSaveProvider: @unchecked Sendable {
    let vAccess: NativeWriteDirectoryAccess, rAccess: NativeWriteDirectoryAccess
    let vault: WriteDirectoryCapability, recovery: WriteDirectoryCapability
    let witness: PortWitness
    let duplicate: Bool
    init(_ vAccess: NativeWriteDirectoryAccess, _ vault: WriteDirectoryCapability,
         _ rAccess: NativeWriteDirectoryAccess, _ recovery: WriteDirectoryCapability,
         _ witness: PortWitness, duplicate: Bool = false) {
        self.vAccess = vAccess; self.vault = vault; self.rAccess = rAccess
        self.recovery = recovery; self.witness = witness; self.duplicate = duplicate
    }
    func descriptor() -> KlSaveScopePort {
        KlSaveScopePort(abi_version: 2, reserved: 0, context: Unmanaged.passUnretained(self).toOpaque(),
            retain: { raw in
                let owner = Unmanaged<HarnessSaveProvider>.fromOpaque(raw!)
                owner.takeUnretainedValue().witness.retainOwner(); _ = owner.retain()
            }, release: { raw in
                let owner = Unmanaged<HarnessSaveProvider>.fromOpaque(raw!)
                owner.takeUnretainedValue().witness.releaseOwner(); owner.release()
            }, with_scopes: { raw, requested, action, context in
                guard requested == 3, let action else { return UInt32(KL_INVALID_ARGUMENT) }
                let owner = Unmanaged<HarnessSaveProvider>.fromOpaque(raw!).takeUnretainedValue()
                owner.witness.invokedScopes()
                do {
                    try owner.vAccess.withDirectory(owner.vault) { v in
                        try owner.rAccess.withDirectory(owner.recovery) { r in
                            try withLocalDirectoryScope(v) { vs in try withLocalDirectoryScope(r) { rs in
                                let absent = KlLocalScope(descriptor: -1, reserved: 0,
                                    callbacks: KlLocalCallbacks(context: nil, check: nil, publish: nil, io_denied: nil), selected_file: nil)
                                _ = action(context, vs, rs, absent)
                                if owner.duplicate { _ = action(context, vs, rs, absent) }
                            } }
                        }
                    }
                    return UInt32(KL_OK)
                } catch { return UInt32(KL_STALE_EPOCH) }
            })
    }
}
private func saveScopePorts(_ original: Data) throws {
    let support = try directory()
    defer { try? FileManager.default.removeItem(at: support) }
    let backup = try NativeBackupDirectory.root(applicationSupport: support)
    try check(backup.path == support.appendingPathComponent("Keeplune/Backups", isDirectory: true).path)
    let attributes = try FileManager.default.attributesOfItem(atPath: backup.path)
    try check((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700)

    for mode in 0...6 {
        let root = try directory(), recoveryRoot = try directory()
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: recoveryRoot) }
        let file = root.appendingPathComponent("vault.kdbx")
        try original.write(to: file)
        let vBackend = Scope(root), rBackend = Scope(recoveryRoot)
        let vAccess = NativeWriteDirectoryAccess(backend: vBackend), rAccess = NativeWriteDirectoryAccess(backend: rBackend)
        defer { vAccess.shutdown(); rAccess.shutdown() }
        let v = try vAccess.openBookmark(bookmark()), r = try rAccess.openBookmark(bookmark())
        let host = try host(); defer { _ = kl_host_destroy(host) }
        let source = try source(host, original), token = try unlock(host, source, 0)
        var writer: UInt64 = 0, authority: UInt64 = 0
        let name = Array("vault.kdbx".utf8), identity = Data(repeating: 91, count: 32)
        let bound = try vAccess.withDirectory(v) { vl in try rAccess.withDirectory(r) { rl in
            try withLocalDirectoryScope(vl) { vs in try withLocalDirectoryScope(rl) { rs in
                name.withUnsafeBufferPointer { n in identity.withUnsafeBytes { id in
                    kl_local_bind(host, token, vs, rs, n.baseAddress, n.count,
                                  id.bindMemory(to: UInt8.self).baseAddress, &writer, &authority)
                } }
            } }
        } }
        try check(bound == KL_OK); defer { _ = kl_local_close(host, writer) }
        let witness = PortWitness()
        var provider: HarnessSaveProvider? = HarnessSaveProvider(vAccess, v, rAccess, r, witness, duplicate: mode == 4)
        weak var weakProvider = provider
        let descriptor = provider!.descriptor()
        var registration: UInt64 = 99
        let wrong = KlSessionToken(handle: token.handle, epoch: token.epoch + 1)
        try check(kl_local_save_port_register(host, writer, wrong, descriptor, &registration) == KL_STALE_EPOCH)
        try check(registration == 0 && witness.counts.0 == 0)
        if mode == 5 { rBackend.allow(false) }
        let registered = kl_local_save_port_register(host, writer, token, descriptor, &registration)
        if mode == 4 || mode == 5 {
            try check(registered == (mode == 4 ? KL_INVALID_ARGUMENT : KL_STALE_EPOCH) && registration == 0)
            try check(witness.counts.0 == 1 && witness.counts.1 == 1 && witness.counts.2 == 1)
        } else {
            try check(registered == KL_OK && registration != 0)
            try check(witness.counts.0 == 1 && witness.counts.1 == 0 && witness.counts.2 == 1)
            var duplicateID: UInt64 = 99
            try check(kl_local_save_port_register(host, writer, token, descriptor, &duplicateID) == KL_CONFLICT)
            try check(duplicateID == 0 && witness.counts.0 == 2 && witness.counts.1 == 1 && witness.counts.2 == 1)
            try check(kl_local_save_port_unregister(host, writer, wrong, registration) == KL_STALE_EPOCH)
            try check(kl_local_save_port_unregister(host, writer, token, registration + 1) == KL_STALE_EPOCH)
            try check(witness.counts.1 == 1)
            provider = nil
            try check(weakProvider != nil)
            switch mode {
            case 0:
                try check(kl_local_save_port_unregister(host, writer, token, registration) == KL_OK)
                // An old registration must not remove a replacement provider.
                let nextWitness = PortWitness()
                let next = HarnessSaveProvider(vAccess, v, rAccess, r, nextWitness)
                var nextID: UInt64 = 0
                try check(kl_local_save_port_register(host, writer, token, next.descriptor(), &nextID) == KL_OK)
                try check(nextID != registration)
                try check(kl_local_save_port_unregister(host, writer, token, registration) == KL_STALE_EPOCH)
                try check(nextWitness.counts.1 == 0)
                try check(kl_local_save_port_unregister(host, writer, token, nextID) == KL_OK)
                try check(nextWitness.counts.0 == 1 && nextWitness.counts.1 == 1)
            case 1:
                try check(kl_host_lock_all(host) == KL_OK)
                try check(kl_local_save_port_unregister(host, writer, token, registration) == KL_OK)
            case 2:
                vAccess.revoke(v)
                // Raw binding has no Swift revocation observer: exercise exact Rust authority revoke.
                try check(kl_local_revoke(host, writer, authority) == KL_OK)
                try check(kl_local_save_port_unregister(host, writer, token, registration) == KL_INVALID_HANDLE)
            case 3:
                try check(kl_local_close(host, writer) == KL_OK)
                try check(kl_local_save_port_unregister(host, writer, token, registration) == KL_INVALID_HANDLE)
            default:
                try check(kl_host_destroy(host) == KL_OK)
                try check(kl_local_save_port_unregister(host, writer, token, registration) == KL_INVALID_HANDLE)
            }
            try check(witness.counts.0 == 2 && witness.counts.1 == 2 && weakProvider == nil)
        }
        provider = nil
        try check(weakProvider == nil && vBackend.balanced && rBackend.balanced)
        weakProvider = nil
        try check(Data(contentsOf: file) == original)
        let recoveryNames = try FileManager.default.contentsOfDirectory(atPath: recoveryRoot.path)
        try check(recoveryNames.isEmpty)
    }
}

private func callbackRefusal(_ original: Data) throws {
    for double in [false,true] {
        let root = try directory(), recoveryRoot = try directory()
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: recoveryRoot) }
        try original.write(to: root.appendingPathComponent("vault.kdbx"))
        let vAccess = NativeWriteDirectoryAccess(backend: Scope(root)), rAccess = NativeWriteDirectoryAccess(backend: Scope(recoveryRoot))
        defer { vAccess.shutdown(); rAccess.shutdown() }
        let v = try vAccess.openBookmark(bookmark()), r = try rAccess.openBookmark(bookmark()), identity = Data(repeating: 41, count: 32)
        let host = try host(); defer { _ = kl_host_destroy(host) }
        let source = try source(host, original), token = try unlock(host, source, 0), id = try entry(host, token)
        var handle: UInt64 = 0, authority: UInt64 = 0
        let name = Array("vault.kdbx".utf8)
        let bindCode = try vAccess.withDirectory(v) { vl in try rAccess.withDirectory(r) { rl in
            try withLocalDirectoryScope(vl) { vs in try withLocalDirectoryScope(rl) { rs in
                name.withUnsafeBufferPointer { n in identity.withUnsafeBytes { key in kl_local_bind(host,token,vs,rs,n.baseAddress,n.count,key.bindMemory(to:UInt8.self).baseAddress,&handle,&authority) } }
            } }
        } }
        try check(bindCode == KL_OK); defer { _ = kl_local_close(host,handle) }
        let payload = try fields("synthetic-refused"), entry = Array(id.utf8)
        let code = try rAccess.withDirectory(r) { lease in
            let owner = BadPublication(lease,double:double)
            defer { withExtendedLifetime(owner) {} }
            let callbacks = KlLocalCallbacks(context:Unmanaged.passUnretained(owner).toOpaque(),check:{ raw in
                do { try badOwner(raw).lease.withDescriptor { _ in () }; return 0 } catch { return UInt32(KL_STALE_EPOCH) }
            },publish:{ raw,action,context in
                if badOwner(raw).double, let action {
                    do { return try badOwner(raw).lease.publish { _ in _ = action(context); _ = action(context); return 0 } }
                    catch { return UInt32(KL_STALE_EPOCH) }
                }
                return 0 // Deliberately false acknowledgment; must be rejected.
            },io_denied:{ raw in badOwner(raw).lease.notePermissionDenied() })
            return try lease.withDescriptor { fd in
                entry.withUnsafeBufferPointer { e in payload.withUnsafeBytes { json in
                    kl_local_edit(host,handle,KlLocalScope(descriptor:fd,reserved:0,callbacks:callbacks, selected_file: nil),e.baseAddress,e.count,json.bindMemory(to:UInt8.self).baseAddress,json.count)
                } }
            }
        }
        try check(code != KL_OK && title(host,token,id) != "synthetic-refused")
        var state = KlLocalState(); try check(kl_local_state(host,handle,&state) == KL_OK && state.phase == 0 && state.revision == 0)
        let recovered = try rAccess.withDirectory(r) { lease in try withLocalDirectoryScope(lease) { scope in identity.withUnsafeBytes { kl_local_draft_recover(scope,$0.bindMemory(to:UInt8.self).baseAddress) } } }
        try check(recovered == KL_OK && probe(rAccess,r,identity,original) == 0)
    }
}
private final class Gate: @unchecked Sendable {
    let reached = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var paused = false
    private let host: UInt64
    private let context: UInt64
    private let phase: UInt32

    init(host: UInt64, context: UInt64, phase: UInt32) {
        self.host = host
        self.context = context
        self.phase = phase
    }

    func check() {
        lock.lock()
        var state = KlLocalState()
        let pause = !paused && kl_local_state(host, context, &state) == KL_OK && state.phase == phase
        if pause { paused = true }
        lock.unlock()
        if pause {
            reached.signal()
            _ = resume.wait(timeout: .now() + 10)
        }
    }
}
private final class GateOwner {
    let lease: NativeWriteDirectoryLease
    let gate: Gate
    init(_ lease: NativeWriteDirectoryLease, _ gate: Gate) { self.lease = lease; self.gate = gate }
}
private func gateOwner(_ pointer: UnsafeMutableRawPointer?) -> GateOwner { Unmanaged<GateOwner>.fromOpaque(pointer!).takeUnretainedValue() }
private func gatedScope<T>(_ lease: NativeWriteDirectoryLease, _ gate: Gate, _ body: (KlLocalScope) throws -> T) throws -> T {
    let owner = GateOwner(lease, gate); defer { withExtendedLifetime(owner) {} }
    let callbacks = KlLocalCallbacks(context: Unmanaged.passUnretained(owner).toOpaque(), check: { raw in
        do { try gateOwner(raw).lease.withDescriptor { _ in () }; gateOwner(raw).gate.check(); return 0 }
        catch { return UInt32(KL_STALE_EPOCH) }
    }, publish: { raw, action, context in
        guard let action else { return UInt32(KL_INVALID_ARGUMENT) }
        do { return try gateOwner(raw).lease.publish { _ in action(context) } } catch { return UInt32(KL_STALE_EPOCH) }
    }, io_denied: { raw in gateOwner(raw).lease.notePermissionDenied() })
    return try lease.withDescriptor { try body(KlLocalScope(descriptor: $0, reserved: 0, callbacks: callbacks, selected_file: nil)) }
}
private final class CodeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var code: UInt32 = UInt32(KL_INTERNAL)
    func set(_ value: UInt32) { lock.lock(); code = value; lock.unlock() }
    func get() -> UInt32 { lock.lock(); defer { lock.unlock() }; return code }
}
private func concurrentCancellation(_ original: Data) throws {
    for saving in [false, true] { for action in 0...2 {
        let root = try directory(), recoveryRoot = try directory()
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: recoveryRoot) }
        let file = root.appendingPathComponent("vault.kdbx"); try original.write(to: file)
        let vAccess = NativeWriteDirectoryAccess(backend: Scope(root)), rAccess = NativeWriteDirectoryAccess(backend: Scope(recoveryRoot))
        defer { vAccess.shutdown(); rAccess.shutdown() }
        let v = try vAccess.openBookmark(bookmark()), r = try rAccess.openBookmark(bookmark()), identity = Data(repeating: 61, count: 32)
        let host = try host(), source = try source(host, original), token = try unlock(host, source, 0), id = try entry(host, token)
        defer { _ = kl_host_destroy(host) }
        var context: UInt64 = 0, authority: UInt64 = 0
        let name = Array("vault.kdbx".utf8)
        let bound = try vAccess.withDirectory(v) { vl in try rAccess.withDirectory(r) { rl in
            try withLocalDirectoryScope(vl) { vs in try withLocalDirectoryScope(rl) { rs in
                name.withUnsafeBufferPointer { n in identity.withUnsafeBytes { key in kl_local_bind(host,token,vs,rs,n.baseAddress,n.count,key.bindMemory(to:UInt8.self).baseAddress,&context,&authority) } }
            } }
        } }
        try check(bound == KL_OK)
        let handle = context
        defer { _ = kl_local_close(host,handle) }
        let entry = Array(id.utf8), payload = try fields("synthetic-inflight")
        if saving {
            let code = try rAccess.withDirectory(r) { lease in try withLocalDirectoryScope(lease) { rs in entry.withUnsafeBufferPointer { e in payload.withUnsafeBytes { json in
                kl_local_edit(host,handle,rs,e.baseAddress,e.count,json.bindMemory(to:UInt8.self).baseAddress,json.count)
            } } } }
            try check(code == KL_OK)
        }
        // Gate outside Core/Native publication locks. Assert actual Rust phase
        // before cancellation, so the test does not merely cancel initial IO.
        let gate = Gate(host: host, context: handle, phase: saving ? 4 : 2), done = DispatchSemaphore(value: 0), result = CodeBox()
        DispatchQueue.global().async {
            defer { done.signal() }
            do {
                let code: UInt32
                if saving {
                    code = try vAccess.withDirectory(v) { vl in try rAccess.withDirectory(r) { rl in
                        try gatedScope(vl,gate) { vs in try withLocalDirectoryScope(rl) { rs in kl_local_save(host,handle,vs,rs) } }
                    } }
                } else {
                    code = try rAccess.withDirectory(r) { rl in try gatedScope(rl,gate) { rs in entry.withUnsafeBufferPointer { e in payload.withUnsafeBytes { json in
                        kl_local_edit(host,handle,rs,e.baseAddress,e.count,json.bindMemory(to:UInt8.self).baseAddress,json.count)
                    } } } }
                }
                result.set(code)
            } catch { result.set(UInt32(KL_INTERNAL)) }
        }
        let reached = gate.reached.wait(timeout: .now() + 10) == .success
        if !reached { gate.resume.signal(); _ = done.wait(timeout: .now() + 10); throw Failed.invariant(#line) }
        var state = KlLocalState()
        let code = kl_local_state(host,handle,&state)
        if code != KL_OK || state.phase != (saving ? 4 : 2) {
            fputs("Cancellation gate phase \(state.phase), status \(code), saving \(saving)\n", stderr)
            gate.resume.signal(); _ = done.wait(timeout: .now() + 10); throw Failed.invariant(#line)
        }
        let cancelled = DispatchSemaphore(value: 0), cancelCode = CodeBox()
        DispatchQueue.global().async {
            switch action { case 0: cancelCode.set(kl_host_lock_all(host)); case 1: cancelCode.set(kl_local_close(host,handle)); default: cancelCode.set(kl_host_destroy(host)) }
            cancelled.signal()
        }
        let nonblocking = cancelled.wait(timeout: .now() + 2) == .success
        gate.resume.signal()
        let completed = done.wait(timeout: .now() + 10) == .success
        try check(nonblocking && completed && cancelCode.get() == KL_OK && result.get() != KL_OK)
        try check(Data(contentsOf: file) == original)
        if action == 1 { try check(title(host,token,id) != "synthetic-inflight" || saving) }
        try check(probe(rAccess,r,identity,original) == (saving ? 1 : 0))
    } }
}
private func interop(_ work: URL, _ mode: Int) throws {
    try check(Data(contentsOf: work.appendingPathComponent(".keeplune-interop-fixture")) == Data("synthetic-only-v1\n".utf8))
    let original = try Data(contentsOf: work.appendingPathComponent("input.kdbx"))
    try check(original.count <= 32 * 1024 * 1024)
    let root = try directory(), recoveryRoot = try directory()
    defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: recoveryRoot) }
    let name = "合成 密码🌙.kdbx", file = root.appendingPathComponent("合成 密码🌙.kdbx")
    try original.write(to: file, options: .withoutOverwriting)
    let vAccess = NativeWriteDirectoryAccess(backend: Scope(root)), rAccess = NativeWriteDirectoryAccess(backend: Scope(recoveryRoot))
    defer { vAccess.shutdown(); rAccess.shutdown() }
    let v = try vAccess.openBookmark(bookmark()), r = try rAccess.openBookmark(bookmark()), identity = Data(repeating: 42, count: 32)
    let first = try host(), firstSource = try source(first, original), token = try unlock(first, firstSource, mode), id = try entry(first, token)
    var binding: NativeLocalWriteBinding? = try NativeLocalWriteBinding.bindLegacy(host: first, token: token, name: name, sourceID: identity, vaultAccess: vAccess, vault: v, recoveryAccess: rAccess, recovery: r)
    let changes: [[String: Any]] = [("Title","SYNTHETIC_EDITED_TITLE"),("UserName","SYNTHETIC_EDITED_USERNAME"),("Password","SYNTHETIC_EDITED_PASSWORD"),("URL","https://synthetic.invalid/edited"),("Notes","合成修改\n第二行"),("Synthetic edit custom","SYNTHETIC_EDITED_CUSTOM")].map { name, value in
        ["name":name,"value":value,"protected": name == "Synthetic edit custom" ? true : NSNull()]
    }
    try binding!.edit(entry: id, fields: JSONSerialization.data(withJSONObject: changes))
    try check(Data(contentsOf: file) == original)
    try check(kl_host_lock_all(first) == KL_OK); binding = nil; try check(kl_host_destroy(first) == KL_OK)
    let fresh = try host(); defer { _ = kl_host_destroy(fresh) }
    let freshSource = try source(fresh, original), (password,keyfile) = credentials(mode)
    let (restored,_) = try NativeLocalWriteBinding.restore(host: fresh, source: freshSource, name: name, sourceID: identity,
        password: password, keyfile: keyfile, vaultAccess: vAccess, vault: v, recoveryAccess: rAccess, recovery: r)
    try restored.save(); try check(restored.state().phase == 0)
    let edited = try Data(contentsOf: file)
    try edited.write(to: work.appendingPathComponent("rust-edited.kdbx"), options: .withoutOverwriting)
    let envelopes = try FileManager.default.contentsOfDirectory(at: recoveryRoot, includingPropertiesForKeys: nil).filter { $0.pathExtension == "klr" }
    try check(envelopes.count == 1)
    try Data(contentsOf: envelopes[0]).write(to: work.appendingPathComponent("synthetic-recovery.klr"), options: .withoutOverwriting)
    try check(Data(contentsOf: work.appendingPathComponent("input.kdbx")) == original)
}
@main
struct LocalProductSmoke {
    static func main() {
        do {
            try check(kl_abi_version() == 32 && kl_local_abi_version() == 2)
            if CommandLine.arguments.count == 4 && CommandLine.arguments[1] == "interop" {
                let modes = ["password":0,"combo":1,"keyfile":2,"empty-combo":3]
                guard let mode = modes[CommandLine.arguments[3]] else { throw Failed.invariant(#line) }
                try interop(URL(fileURLWithPath: CommandLine.arguments[2]), mode)
                print("PASS: formal Native synthetic independent-client output")
                return
            }
            try check(CommandLine.arguments.count == 5)
            let inputs = try CommandLine.arguments.dropFirst().map { try Data(contentsOf: URL(fileURLWithPath: $0)) }
            try scopedSelection(inputs[0])
            try revokeBeforeNativeCleanup(inputs[0])
            try systemLockRetiresAllHosts(inputs[0])
            for mode in 0...3 { try roundtrip(inputs[mode], mode) }
            try permissionAndConflict(inputs[0])
            try postSaveRevocation(inputs[0])
            try saveScopePorts(inputs[0])
            try callbackRefusal(inputs[0])
            try concurrentCancellation(inputs[0])
            print("PASS: formal local ABI2, four credential disk-recovery/save cycles, readonly refusal, Native permissions/regrant, scoped callbacks and ordinary bounded reopen")
        } catch {
            if case Failed.invariant(let line) = error { fputs("Formal local product invariant failed at line \(line)\n", stderr) }
            else if let code = error as? NativeCoreFailure { fputs("Formal local product status \(code.status)\n", stderr) }
            else { fputs("Formal local product probe failed\n", stderr) }
            exit(1)
        }
    }
}
