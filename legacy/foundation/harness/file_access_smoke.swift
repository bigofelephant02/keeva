import Foundation
import Dispatch
import Darwin
import KeepluneNative

// This unsandboxed harness exercises real bookmark resolution and coordination.
// Scope grant/denial is injected; it does NOT prove an App Sandbox extension grant.
final class FixtureScopes: BookmarkScopeBackend, @unchecked Sendable {
    private let mutex = NSLock()
    var allow = true
    var stale = false
    private var starts = 0
    private var stops = 0
    private let fixedURL: URL?
    private let started: DispatchSemaphore?
    init(fixedURL: URL? = nil, started: DispatchSemaphore? = nil) {
        self.fixedURL = fixedURL; self.started = started
    }
    func resolve(_ bookmark: Data) throws -> (url: URL, stale: Bool) {
        if let fixedURL { return (fixedURL, stale) }
        var old = false
        let url = try URL(resolvingBookmarkData: bookmark, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &old)
        return (url, old || stale)
    }
    func start(_ url: URL) -> Bool {
        mutex.lock(); defer { mutex.unlock() }
        if allow { starts += 1; started?.signal() }
        return allow
    }
    func stop(_ url: URL) { mutex.lock(); stops += 1; mutex.unlock() }
    var balanced: Bool { mutex.lock(); defer { mutex.unlock() }; return starts == stops }
}

final class ResultBox: @unchecked Sendable {
    private let mutex = NSLock()
    private var value: Result<EncryptedFileRead, FileAccessFailure>?
    func set(_ newValue: Result<EncryptedFileRead, FileAccessFailure>) { mutex.lock(); value = newValue; mutex.unlock() }
    func get() -> Result<EncryptedFileRead, FileAccessFailure>? { mutex.lock(); defer { mutex.unlock() }; return value }
}

final class SourceResultBox: @unchecked Sendable {
    private let mutex = NSLock()
    private var value: Result<Void, FileAccessFailure>?
    func set(_ value: Result<Void, FileAccessFailure>) { mutex.lock(); self.value = value; mutex.unlock() }
    func get() -> Result<Void, FileAccessFailure>? { mutex.lock(); defer { mutex.unlock() }; return value }
}

func require(_ condition: @autoclosure () -> Bool, _ label: String) throws {
    if !condition() { throw HarnessFailure.failed(label) }
}
enum HarnessFailure: Error { case failed(String) }

func rejected<T>(_ expected: FileAccessFailure, _ operation: () throws -> T) throws {
    do { _ = try operation(); throw HarnessFailure.failed("expected refusal") }
    catch let error as FileAccessFailure { try require(error == expected, "safe error mapping") }
}

func bookmark(_ url: URL) throws -> Data {
    try url.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil)
}

@main
struct FileAccessSmoke {
    static func checkRust(_ bytes: Data) throws {
        var host: UInt64 = 0
        try require(kl_host_create(&host) == KL_OK, "Rust host create")
        defer { _ = kl_host_destroy(host) }
        let password = Array("fixture-only".utf8)
        var token = KlSessionToken(handle: 0, epoch: 0)
        let unlocked = bytes.withUnsafeBytes { encrypted in
            password.withUnsafeBufferPointer { secret in
                kl_vault_unlock(host, encrypted.bindMemory(to: UInt8.self).baseAddress, bytes.count,
                                secret.baseAddress, secret.count, &token)
            }
        }
        try require(unlocked == KL_OK, "coordinated encrypted read unlocks in Rust")
        var length = 0
        try require(kl_entries_page(host, token, 0, 1, nil, 0, &length) == KL_BUFFER_TOO_SMALL,
                    "Rust bounded page after native file read")
        var status = KlSessionStatus(epoch: 0, unlocked: 0, reserved: 0)
        try require(kl_session_lock(host, token.handle, &status) == KL_OK, "Rust lock after native file read")
        try require(kl_entries_page(host, token, 0, 1, nil, 0, &length) == KL_STALE_EPOCH, "Rust epoch revoked")
        try require(kl_session_close(host, token.handle) == KL_OK, "Rust close after native file read")
    }

    static func checkSourceBinding(_ savedBookmark: Data) throws {
        var host: UInt64 = 0
        try require(kl_host_create(&host) == KL_OK, "source host create")
        defer { _ = kl_host_destroy(host) }
        let password = Data("fixture-only".utf8)
        for mode in 0..<4 {
            let access = NativeFileAccess(backend: FixtureScopes())
            let grant = try access.openBookmark(savedBookmark)
            let binding = try NativeReadSourceBinding(host: host, access: access, capability: grant)
            let first = try binding.refresh()
            let token = try binding.unlock(password: password)
            var length = 0
            try require(kl_entries_page(host, token, 0, 1, nil, 0, &length) == KL_BUFFER_TOO_SMALL, "source snapshot unlock/page")
            if mode == 0 { access.revoke(grant) }
            if mode == 1 { access.revokeAll() }
            if mode == 2 { access.shutdown() }
            if mode == 3 { let next = try binding.refresh(); try require(next != first, "refresh gets new Rust version") }
            var status = KlSessionStatus(epoch: 0, unlocked: 0, reserved: 0)
            try require(kl_session_status(host, token.handle, &status) == KL_INVALID_HANDLE, "grant revoke/refresh drops Rust session")
            if mode != 3 {
                do { _ = try binding.unlock(password: password); throw HarnessFailure.failed("revoked source unlock accepted") }
                catch let error as NativeCoreFailure { try require(error.status == KL_INVALID_HANDLE, "revoked Rust source") }
            }
        }
        // Concurrent repeated revocations must also wait for the first callback.
        let serialAccess = NativeFileAccess(backend: FixtureScopes())
        let serialGrant = try serialAccess.openBookmark(savedBookmark)
        let callbackEntered = DispatchSemaphore(value: 0), callbackResume = DispatchSemaphore(value: 0)
        let firstDone = DispatchSemaphore(value: 0), secondStarted = DispatchSemaphore(value: 0), secondDone = DispatchSemaphore(value: 0)
        _ = try serialAccess.observeRevocation(serialGrant) { callbackEntered.signal(); callbackResume.wait() }
        DispatchQueue.global().async { serialAccess.revoke(serialGrant); firstDone.signal() }
        try require(callbackEntered.wait(timeout: .now() + 5) == .success, "revoke callback paused")
        DispatchQueue.global().async { secondStarted.signal(); serialAccess.revokeAll(); secondDone.signal() }
        try require(secondStarted.wait(timeout: .now() + 5) == .success, "second revoke started")
        try require(secondDone.wait(timeout: .now() + 0.1) == .timedOut, "repeated revoke waits for source invalidation")
        callbackResume.signal()
        try require(firstDone.wait(timeout: .now() + 5) == .success && secondDone.wait(timeout: .now() + 5) == .success,
                    "concurrent revocations finish after callback")
        // Drop releases Rust registration; observers do not retain the binding.
        let access = NativeFileAccess(backend: FixtureScopes())
        let grant = try access.openBookmark(savedBookmark)
        var binding: NativeReadSourceBinding? = try NativeReadSourceBinding(host: host, access: access, capability: grant)
        let source = binding!.source
        binding = nil
        var ticket = KlSourceReadTicket(source: 9, request: 9)
        try require(kl_source_read_begin(host, source, &ticket) == KL_INVALID_HANDLE && ticket.source == 0 && ticket.request == 0,
                    "binding drop revokes source; failed ticket zeroed")
        access.revokeAll()
        do { _ = try NativeReadSourceBinding(host: host, access: access, capability: grant); throw HarnessFailure.failed("revoked binding installed") }
        catch FileAccessFailure.revoked {}

        // Hold native IO after bytes were read. Revoke must also invalidate a Rust
        // session already opened through the same source before the late read exits.
        let entered = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        let raceAccess = NativeFileAccess(backend: FixtureScopes(), afterRead: { entered.signal(); resume.wait() })
        let raceGrant = try raceAccess.openBookmark(savedBookmark)
        let raceBinding = try NativeReadSourceBinding(host: host, access: raceAccess, capability: raceGrant)
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { defer { group.leave() }; _ = try? raceBinding.refresh() }
        try require(entered.wait(timeout: .now() + 5) == .success, "source initial read paused")
        resume.signal()
        try require(group.wait(timeout: .now() + 5) == .success, "source initial read published")
        let raceToken = try raceBinding.unlock(password: password)
        let outcome = SourceResultBox()
        DispatchQueue.global().async {
            do { _ = try raceBinding.refresh(); outcome.set(.success(())) }
            catch let error as FileAccessFailure { outcome.set(.failure(error)) }
            catch { outcome.set(.failure(.unavailable)) }
            done.signal()
        }
        try require(entered.wait(timeout: .now() + 5) == .success, "source refresh paused")
        raceAccess.revoke(raceGrant)
        var status = KlSessionStatus(epoch: 0, unlocked: 0, reserved: 0)
        try require(kl_session_status(host, raceToken.handle, &status) == KL_INVALID_HANDLE, "revocation reaches Rust before IO resumes")
        resume.signal()
        try require(done.wait(timeout: .now() + 5) == .success, "revoked source read finishes")
        if case .failure(.revoked)? = outcome.get() {} else { throw HarnessFailure.failed("late native read published") }
    }
    static func child(_ directory: URL) throws {
        let marker = try Data(contentsOf: directory.appendingPathComponent(".synthetic-file-access"))
        try require(marker == Data("synthetic-only-v1\n".utf8), "child synthetic marker")
        let url = directory.appendingPathComponent("synthetic.kdbx")
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var failure: NSError?
        var entered = false
        coordinator.coordinate(writingItemAt: url, options: [], error: &failure) { _ in
            entered = true
            FileHandle.standardOutput.write(Data("READY\n".utf8))
            _ = try? FileHandle.standardInput.read(upToCount: 1)
        }
        try require(entered && failure == nil, "child actual coordinated writer")
    }

    static func checkPermissionRevocation(_ url: URL, savedBookmark: Data) throws {
        // Only this harness's private synthetic copy is chmod'ed. Scope denial
        // is separately injected; neither case claims a TCC notification test.
        for scopeDenied in [true, false] {
            var host: UInt64 = 0
            try require(kl_host_create(&host) == KL_OK, "permission host create")
            defer { _ = kl_host_destroy(host) }
            let scopes = FixtureScopes()
            let access = NativeFileAccess(backend: scopes)
            let grant = try access.openBookmark(savedBookmark)
            let unrelated = try access.openBookmark(savedBookmark)
            let binding = try NativeReadSourceBinding(host: host, access: access, capability: grant)
            _ = try binding.refresh()
            let token = try binding.unlock(password: Data("fixture-only".utf8))
            let delivered = DispatchSemaphore(value: 0)
            _ = try access.observeRevocation(grant) { delivered.signal() }
            defer { _ = chmod(url.path, 0o600) }
            if scopeDenied { scopes.allow = false }
            else { try require(chmod(url.path, 0) == 0, "remove synthetic read permission") }
            try rejected(.permissionDenied) { try binding.refresh() }
            try require(delivered.wait(timeout: .now()) == .success && scopes.balanced,
                        "denial synchronously revokes after IO cleanup")
            var status = KlSessionStatus(epoch: 0, unlocked: 0, reserved: 0)
            try require(kl_session_status(host, token.handle, &status) == KL_INVALID_HANDLE,
                        "observed permission denial invalidates cached Rust session")
            do { _ = try binding.unlock(password: Data("fixture-only".utf8)); throw HarnessFailure.failed("denied cached unlock accepted") }
            catch let error as NativeCoreFailure { try require(error.status == KL_INVALID_HANDLE, "denied source cannot reuse cache") }
            try rejected(.revoked) { try access.read(grant) }
            access.revoke(grant)
            try require(delivered.wait(timeout: .now()) == .timedOut, "permission observer exactly once")
            scopes.allow = true
            try require(chmod(url.path, 0o600) == 0, "restore synthetic read permission")
            _ = try access.read(unrelated)
            let fresh = try access.openBookmark(savedBookmark)
            _ = try access.read(fresh)
            try rejected(.revoked) { try access.read(grant) }
            try require(scopes.balanced, "fresh read permission balances scopes")
        }
        let direct = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)
        let nested = NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError,
                             userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))])
        try require(FileAccessFailure.coordination(direct) == .permissionDenied &&
                    FileAccessFailure.coordination(nested) == .permissionDenied &&
                    FileAccessFailure.coordination(NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError)) == .unavailable,
                    "coordination safe permission classification")
    }

    static func run(_ fixture: URL) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("keeplune-file-access-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("synthetic-only-v1\n".utf8).write(to: directory.appendingPathComponent(".synthetic-file-access"))
        let url = directory.appendingPathComponent("synthetic.kdbx")
        let encrypted = try Data(contentsOf: fixture)
        try require(encrypted.count >= 12 && encrypted.count < NativeFileAccess.maxSnapshotBytes, "bounded synthetic seed")
        try encrypted.write(to: url)
        let savedBookmark = try bookmark(url)
        let scopes = FixtureScopes()
        let access = NativeFileAccess(backend: scopes)
        let token = try access.openBookmark(savedBookmark)
        let first = try access.read(token)
        try require(first.bytes == encrypted && scopes.balanced, "real bookmark resolve and coordinated read")
        try checkRust(first.bytes)
        try checkSourceBinding(savedBookmark)
        let second = try access.read(token)
        try require(first.observation == second.observation, "unchanged encrypted observation")
        try checkPermissionRevocation(url, savedBookmark: savedBookmark)
        access.revoke(token)
        try rejected(.revoked) { try access.read(token) }
        let fresh = try access.openBookmark(savedBookmark)
        try require(fresh != token, "grant identity not reused")
        access.revokeAll()
        try rejected(.revoked) { try access.read(fresh) }
        access.shutdown()
        try rejected(.revoked) { try access.openBookmark(savedBookmark) }

        let deniedScopes = FixtureScopes(); deniedScopes.allow = false
        let denied = NativeFileAccess(backend: deniedScopes)
        let deniedToken = try denied.openBookmark(savedBookmark)
        try rejected(.permissionDenied) { try denied.read(deniedToken) }
        try rejected(.revoked) { try denied.read(deniedToken) }
        try require(deniedScopes.balanced, "denied scope is never stopped")
        let staleScopes = FixtureScopes(); staleScopes.stale = true
        try rejected(.staleBookmark) { try NativeFileAccess(backend: staleScopes).openBookmark(savedBookmark) }
        try rejected(.invalidGrant) { try NativeFileAccess().openBookmark(Data([1, 2, 3])) }
        try rejected(.resourceLimit) { try NativeFileAccess().openBookmark(Data(repeating: 0, count: NativeFileAccess.maxBookmarkBytes + 1)) }

        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        let raceScopes = FixtureScopes()
        let race = NativeFileAccess(backend: raceScopes, afterRead: { entered.signal(); release.wait() })
        let racing = try race.openBookmark(savedBookmark)
        let result = ResultBox()
        DispatchQueue.global().async {
            do { result.set(.success(try race.read(racing))) }
            catch let error as FileAccessFailure { result.set(.failure(error)) }
            catch { result.set(.failure(.unavailable)) }
            done.signal()
        }
        try require(entered.wait(timeout: .now() + 5) == .success, "in-flight read reached publication")
        race.shutdown()
        release.signal()
        try require(done.wait(timeout: .now() + 5) == .success, "revoked read completed")
        if case .failure(.revoked)? = result.get() {} else { throw HarnessFailure.failed("shutdown cannot publish in-flight bytes") }
        try require(raceScopes.balanced, "in-flight scope released exactly once")

        let batchEntered = DispatchSemaphore(value: 0), batchRelease = DispatchSemaphore(value: 0)
        let group = DispatchGroup()
        let admittedScopes = FixtureScopes()
        let admitted = NativeFileAccess(backend: admittedScopes, afterRead: { batchEntered.signal(); batchRelease.wait() })
        let admittedToken = try admitted.openBookmark(savedBookmark)
        for _ in 0..<NativeFileAccess.maxInFlight {
            group.enter()
            DispatchQueue.global().async { _ = try? admitted.read(admittedToken); group.leave() }
        }
        for _ in 0..<NativeFileAccess.maxInFlight {
            try require(batchEntered.wait(timeout: .now() + 5) == .success, "bounded admission filled")
        }
        try rejected(.resourceLimit) { try admitted.read(admittedToken) }
        admitted.revokeAll()
        for _ in 0..<NativeFileAccess.maxInFlight { batchRelease.signal() }
        try require(group.wait(timeout: .now() + 5) == .success && admittedScopes.balanced, "admitted scopes released")

        let capped = NativeFileAccess(backend: scopes)
        for _ in 0..<NativeFileAccess.maxGrants { _ = try capped.openBookmark(savedBookmark) }
        try rejected(.resourceLimit) { try capped.openBookmark(savedBookmark) }
        capped.revokeAll()
        _ = try capped.openBookmark(savedBookmark)

        let large = directory.appendingPathComponent("large.kdbx")
        try require(FileManager.default.createFile(atPath: large.path, contents: nil), "create synthetic sparse file")
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: UInt64(NativeFileAccess.maxSnapshotBytes + 1)); try handle.close()
        let bounded = NativeFileAccess(backend: scopes)
        let largeToken = try bounded.openBookmark(bookmark(large))
        try rejected(.resourceLimit) { try bounded.read(largeToken) }
        try require(scopes.balanced, "oversize read released scope")

        let link = directory.appendingPathComponent("link.kdbx")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        let linkScopes = FixtureScopes(fixedURL: link)
        let linkAccess = NativeFileAccess(backend: linkScopes)
        let linkToken = try linkAccess.openBookmark(savedBookmark)
        try rejected(.invalidGrant) { try linkAccess.read(linkToken) }
        try require(linkScopes.balanced, "symbolic-link refusal releases scope")
        let fifo = directory.appendingPathComponent("fifo.kdbx")
        try require(mkfifo(fifo.path, 0o600) == 0, "synthetic FIFO creation")
        let fifoScopes = FixtureScopes(fixedURL: fifo)
        let fifoAccess = NativeFileAccess(backend: fifoScopes)
        let fifoToken = try fifoAccess.openBookmark(savedBookmark)
        try rejected(.invalidGrant) { try fifoAccess.read(fifoToken) }
        try require(fifoScopes.balanced, "FIFO refusal releases scope without blocking")

        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.arguments = ["--held-writer", directory.path]
        let ready = Pipe(), control = Pipe()
        child.standardOutput = ready; child.standardInput = control; child.standardError = FileHandle.nullDevice
        try child.run()
        defer { if child.isRunning { child.terminate(); child.waitUntilExit() } }
        let line = try ready.fileHandleForReading.read(upToCount: 6)
        try require(line == Data("READY\n".utf8), "real child writer entered coordination")
        let coordinatorRead = NativeFileAccess(backend: scopes)
        let waiting = try coordinatorRead.openBookmark(savedBookmark)
        let completed = DispatchSemaphore(value: 0)
        let coordinated = ResultBox()
        DispatchQueue.global().async {
            do { coordinated.set(.success(try coordinatorRead.read(waiting))) }
            catch let error as FileAccessFailure { coordinated.set(.failure(error)) }
            catch { coordinated.set(.failure(.unavailable)) }
            completed.signal()
        }
        try require(completed.wait(timeout: .now() + 0.2) == .timedOut, "coordinated reader waits for other process writer")
        let cancellingStarted = DispatchSemaphore(value: 0), cancellingDone = DispatchSemaphore(value: 0)
        let cancellingScopes = FixtureScopes(started: cancellingStarted)
        let cancellingAccess = NativeFileAccess(backend: cancellingScopes)
        let cancellingToken = try cancellingAccess.openBookmark(savedBookmark)
        let cancelled = ResultBox()
        DispatchQueue.global().async {
            do { cancelled.set(.success(try cancellingAccess.read(cancellingToken))) }
            catch let error as FileAccessFailure { cancelled.set(.failure(error)) }
            catch { cancelled.set(.failure(.unavailable)) }
            cancellingDone.signal()
        }
        try require(cancellingStarted.wait(timeout: .now() + 5) == .success, "cancellable read admitted")
        try require(cancellingDone.wait(timeout: .now() + 0.2) == .timedOut, "cancellable read waits on writer")
        cancellingAccess.revokeAll()
        try require(cancellingDone.wait(timeout: .now() + 5) == .success, "revoke cancels actual coordination wait")
        if case .failure(.revoked)? = cancelled.get() {} else { throw HarnessFailure.failed("cancelled coordination publishes no snapshot") }
        try require(cancellingScopes.balanced, "cancelled waiting read releases scope")
        try require(completed.wait(timeout: .now() + 0.1) == .timedOut, "other coordinated reader still waits")
        control.fileHandleForWriting.write(Data([1])); try control.fileHandleForWriting.close()
        try require(completed.wait(timeout: .now() + 10) == .success, "coordinated reader resumes")
        child.waitUntilExit()
        try require(child.terminationStatus == 0, "coordinated writer child exits")
        if case .success(let snapshot)? = coordinated.get() { try require(snapshot.bytes == encrypted, "resumed read keeps encrypted bytes") }
        else { throw HarnessFailure.failed("coordinated read result") }
        try require(scopes.balanced, "coordinated scope balance")
        let unchanged = try Data(contentsOf: url)
        try require(unchanged == encrypted, "synthetic source unchanged")
        let observed = NativeFileAccess(backend: scopes)
        let observedToken = try observed.openBookmark(savedBookmark)
        let previous = try observed.read(observedToken)
        try encrypted.write(to: url, options: [.atomic])
        let replaced = try observed.read(observedToken)
        try require(replaced.bytes == encrypted && replaced.observation != previous.observation,
                    "actual external atomic replacement changes observation even with identical encrypted bytes")
        print("PASS: native file bookmark/read, StorageProvider binding/revoke/refresh, Rust unlock/epoch, revocation, admission/size limits, observed permission denial/Core invalidation, scope lifecycle injection and actual cross-process NSFileCoordinator")
    }

    static func main() {
        do {
            if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--held-writer" {
                try child(URL(fileURLWithPath: CommandLine.arguments[2])); return
            }
            guard CommandLine.arguments.count == 2 else { throw HarnessFailure.failed("synthetic fixture argument") }
            try run(URL(fileURLWithPath: CommandLine.arguments[1]))
        } catch let HarnessFailure.failed(label) {
            fputs("File capability harness failed: \(label)\n", stderr); exit(1)
        } catch {
            fputs("File capability harness failed (safe diagnostic)\n", stderr); exit(1)
        }
    }
}
