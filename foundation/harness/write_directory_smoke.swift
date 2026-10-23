import Foundation
import Dispatch
import Darwin

private enum TestFailure: Error { case failed(String) }
private func check(_ value: @autoclosure () -> Bool, _ label: String) throws {
    if !value() { throw TestFailure.failed(label) }
}
private func refuses<T>(_ expected: FileAccessFailure, _ body: () throws -> T) throws {
    do { _ = try body(); throw TestFailure.failed("expected refusal") }
    catch let error as FileAccessFailure { try check(error == expected, "safe failure category") }
}
private final class Outcomes: @unchecked Sendable {
    private let mutex = NSLock()
    private var values: [FileAccessFailure?] = []
    func add(_ value: FileAccessFailure?) { mutex.lock(); values.append(value); mutex.unlock() }
    func matches(_ expected: FileAccessFailure?, count: Int = 1) -> Bool {
        mutex.lock(); defer { mutex.unlock() }; return values.count == count && values.allSatisfy { $0 == expected }
    }
}
private final class SyntheticWriteScopes: DirectoryWriteScopeBackend, @unchecked Sendable {
    let url: URL
    let stale: Bool
    let denied: Bool
    let resolved: DispatchSemaphore?
    let resume: DispatchSemaphore?
    private let mutex = NSLock()
    private var starts = 0, stops = 0
    init(_ url: URL, stale: Bool = false, denied: Bool = false, resolved: DispatchSemaphore? = nil, resume: DispatchSemaphore? = nil) {
        self.url = url; self.stale = stale; self.denied = denied; self.resolved = resolved; self.resume = resume
    }
    func resolveWrite(_ bookmark: Data) throws -> (url: URL, stale: Bool) {
        resolved?.signal(); resume?.wait(); return (url, stale)
    }
    func startWrite(_ url: URL) -> Bool {
        if denied { return false }
        mutex.lock(); starts += 1; mutex.unlock(); return true
    }
    func stopWrite(_ url: URL) { mutex.lock(); stops += 1; mutex.unlock() }
    var balanced: Bool { mutex.lock(); defer { mutex.unlock() }; return starts == stops }
}
private func fixtureBookmark() throws -> DirectoryWriteBookmark {
    try .restore(Data("keeplune-directory-write-v1\0synthetic-fixture".utf8))
}
private func stage(_ descriptor: Int32, name: String) throws {
    let file = Darwin.openat(descriptor, name, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard file >= 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
    defer { Darwin.close(file) }
    let data = Data("synthetic-directory-fixture-v1\n".utf8)
    let written = data.withUnsafeBytes { Darwin.write(file, $0.baseAddress, $0.count) }
    guard written == data.count, fsync(file) == 0 else { throw FileAccessFailure.unavailable }
}
private func publish(_ descriptor: Int32, from: String, to: String) throws {
    guard renameat(descriptor, from, descriptor, to) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
}
private func outcome(_ result: Outcomes, _ body: () throws -> Void) {
    do { try body(); result.add(nil) }
    catch let error as FileAccessFailure { result.add(error) }
    catch { result.add(.unavailable) }
}

@main
struct WriteDirectorySmoke {
    static func heldWriter(_ directory: URL) throws {
        let marker = try Data(contentsOf: directory.appendingPathComponent(".synthetic-write-directory"))
        try check(marker == Data("synthetic-directory-v1\n".utf8), "child fixture marker")
        var error: NSError?, entered = false
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: directory, options: [], error: &error) { _ in
            entered = true
            FileHandle.standardOutput.write(Data("READY\n".utf8))
            _ = try? FileHandle.standardInput.read(upToCount: 1)
        }
        try check(entered && error == nil, "child coordinated directory writer")
    }
    static func checkPermissionRevocation(_ parent: URL, bookmark: DirectoryWriteBookmark) throws {
        // Actual POSIX permission failures on fresh script-owned directories.
        // Include a throwing namespace action while the publication fence is held;
        // observers must run only after the fence/lease/scope have unwound.
        for mode in 0..<3 {
            let url = parent.appendingPathComponent("permission-" + String(mode), isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { _ = chmod(url.path, 0o700) }
            let scopes = SyntheticWriteScopes(url)
            let access = NativeWriteDirectoryAccess(backend: scopes)
            let grant = try access.openBookmark(bookmark)
            let unrelated = try access.openBookmark(bookmark)
            let notified = Outcomes()
            _ = try access.observeRevocation(grant) { notified.add(scopes.balanced ? nil : .unavailable) }
            if mode == 0 {
                try check(chmod(url.path, 0) == 0, "deny synthetic directory open")
                try refuses(.permissionDenied) { try access.withDirectory(grant) { _ in throw TestFailure.failed("denied directory reached accessor") } }
            } else {
                try refuses(.permissionDenied) {
                    try access.withDirectory(grant) { lease in
                        if mode == 2 { try lease.withDescriptor { try stage($0, name: "blocked.new") } }
                        try check(chmod(url.path, 0o500) == 0, "deny synthetic namespace mutation")
                        if mode == 1 { try lease.withDescriptor { try stage($0, name: "blocked.new") } }
                        else { try lease.publish { try publish($0, from: "blocked.new", to: "blocked.bin") } }
                    }
                }
            }
            try check(notified.matches(nil) && scopes.balanced, "permission observer after scope cleanup")
            try refuses(.revoked) { try access.withDirectory(grant) { _ in () } }
            access.revoke(grant)
            try check(notified.matches(nil), "permission observer exactly once")
            try check(chmod(url.path, 0o700) == 0, "restore synthetic directory permission")
            try access.withDirectory(unrelated) { _ in () }
            let fresh = try access.openBookmark(bookmark)
            try access.withDirectory(fresh) { lease in try lease.withDescriptor { try stage($0, name: "fresh.new") } }
            try refuses(.revoked) { try access.withDirectory(grant) { _ in () } }
            try check(scopes.balanced, "fresh directory permission balances scopes")
        }
    }

    static func run() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("keeplune-write-synthetic-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("synthetic-directory-v1\n".utf8).write(to: directory.appendingPathComponent(".synthetic-write-directory"))
        let bookmark = try fixtureBookmark()
        try checkPermissionRevocation(directory, bookmark: bookmark)
        try refuses(.invalidGrant) { try DirectoryWriteBookmark.restore(Data("read-only-bookmark".utf8)) }
        try refuses(.resourceLimit) { try DirectoryWriteBookmark.restore(Data(repeating: 0, count: NativeWriteDirectoryAccess.maxBookmarkBytes + 1)) }
        let scopes = SyntheticWriteScopes(directory)
        let access = NativeWriteDirectoryAccess(backend: scopes)
        let grant = try access.openBookmark(bookmark)
        let expired = try access.withDirectory(grant) { lease in
            try lease.withDescriptor { try stage($0, name: "initial.new") }
            try lease.publish { try publish($0, from: "initial.new", to: "initial.bin") }
            return lease
        }
        try refuses(.revoked) { try expired.withDescriptor { _ in () } }
        try refuses(.revoked) { try expired.publish { _ in () } }
        try check(FileManager.default.fileExists(atPath: directory.appendingPathComponent("initial.bin").path), "actual relative stage and publish")
        try check(scopes.balanced, "successful scopes balanced")
        access.revoke(grant)
        try refuses(.revoked) { try access.withDirectory(grant) { _ in () } }
        let next = try access.openBookmark(bookmark)
        access.shutdown()
        try refuses(.revoked) { try access.withDirectory(next) { _ in () } }
        try refuses(.revoked) { try access.openBookmark(bookmark) }
        try refuses(.staleBookmark) { try NativeWriteDirectoryAccess(backend: SyntheticWriteScopes(directory, stale: true)).openBookmark(bookmark) }
        let denied = SyntheticWriteScopes(directory, denied: true)
        try refuses(.permissionDenied) { try NativeWriteDirectoryAccess(backend: denied).openBookmark(bookmark) }
        try check(denied.balanced, "denied scope not stopped")

        let resolvingEntered = DispatchSemaphore(value: 0), resolvingResume = DispatchSemaphore(value: 0)
        let resolvingScopes = SyntheticWriteScopes(directory, resolved: resolvingEntered, resume: resolvingResume)
        let resolving = NativeWriteDirectoryAccess(backend: resolvingScopes)
        let resolveGroup = DispatchGroup(), resolution = Outcomes()
        for _ in 0..<NativeWriteDirectoryAccess.maxInFlight {
            resolveGroup.enter()
            DispatchQueue.global().async { outcome(resolution) { _ = try resolving.openBookmark(bookmark) }; resolveGroup.leave() }
        }
        for _ in 0..<NativeWriteDirectoryAccess.maxInFlight { try check(resolvingEntered.wait(timeout: .now() + 5) == .success, "bounded resolutions admitted") }
        try refuses(.resourceLimit) { try resolving.openBookmark(bookmark) }
        resolving.revokeAll()
        for _ in 0..<NativeWriteDirectoryAccess.maxInFlight { resolvingResume.signal() }
        try check(resolveGroup.wait(timeout: .now() + 5) == .success && resolution.matches(.revoked, count: 4) && resolvingScopes.balanced, "resolution publication revoked")

        let caps = NativeWriteDirectoryAccess(backend: scopes)
        for _ in 0..<NativeWriteDirectoryAccess.maxGrants { _ = try caps.openBookmark(bookmark) }
        try refuses(.resourceLimit) { try caps.openBookmark(bookmark) }
        caps.revokeAll(); _ = try caps.openBookmark(bookmark)

        // Observer delivery is synchronous, once-only, and bounded. Removed
        // observers do not fire; registration on an expired grant invalidates
        // the joining Core immediately rather than silently missing the event.
        let observed = NativeWriteDirectoryAccess(backend: scopes)
        let observedGrant = try observed.openBookmark(bookmark)
        let deliveries = Outcomes(), removedDeliveries = Outcomes()
        let removedID = try observed.observeRevocation(observedGrant) { removedDeliveries.add(nil) }
        observed.removeRevocationObserver(removedID)
        for _ in 0..<64 { _ = try observed.observeRevocation(observedGrant) { deliveries.add(nil) } }
        try refuses(.resourceLimit) { try observed.observeRevocation(observedGrant) {} }
        observed.revoke(observedGrant); observed.revoke(observedGrant); observed.revokeAll()
        try check(deliveries.matches(nil, count: 64) && removedDeliveries.matches(nil, count: 0), "observer delivery once and removal")
        let expiredDelivery = Outcomes()
        try refuses(.revoked) { try observed.observeRevocation(observedGrant) { expiredDelivery.add(nil) } }
        try check(expiredDelivery.matches(nil), "expired observer invalidates synchronously")
        let allGrant = try observed.openBookmark(bookmark), allDelivery = Outcomes()
        _ = try observed.observeRevocation(allGrant) { allDelivery.add(nil) }
        observed.revokeAll(); observed.shutdown()
        try check(allDelivery.matches(nil), "revokeAll notification once")
        let closing = NativeWriteDirectoryAccess(backend: scopes)
        let closingGrant = try closing.openBookmark(bookmark), closingDelivery = Outcomes()
        _ = try closing.observeRevocation(closingGrant) { closingDelivery.add(nil) }
        closing.shutdown(); closing.shutdown()
        try check(closingDelivery.matches(nil), "shutdown notification once")

        // A second revoker must not return while the first has removed the
        // observer but has not yet finished Core invalidation.
        let overlapping = NativeWriteDirectoryAccess(backend: scopes)
        let overlappingGrant = try overlapping.openBookmark(bookmark)
        let observerEntered = DispatchSemaphore(value: 0), observerResume = DispatchSemaphore(value: 0)
        let firstRevokeDone = DispatchSemaphore(value: 0), secondRevokeStarted = DispatchSemaphore(value: 0), secondRevokeDone = DispatchSemaphore(value: 0)
        _ = try overlapping.observeRevocation(overlappingGrant) { observerEntered.signal(); observerResume.wait() }
        DispatchQueue.global().async { overlapping.revoke(overlappingGrant); firstRevokeDone.signal() }
        try check(observerEntered.wait(timeout: .now() + 5) == .success, "observer pending Core invalidation")
        DispatchQueue.global().async { secondRevokeStarted.signal(); overlapping.revokeAll(); secondRevokeDone.signal() }
        try check(secondRevokeStarted.wait(timeout: .now() + 5) == .success, "overlapping revoker scheduled")
        try check(secondRevokeDone.wait(timeout: .now() + 0.1) == .timedOut, "overlapping revoke waits for Core invalidation")
        observerResume.signal()
        try check(firstRevokeDone.wait(timeout: .now() + 5) == .success && secondRevokeDone.wait(timeout: .now() + 5) == .success, "overlapping revokes finish after observer")

        // Revoke does not wait for bulk IO, and the later rename is forbidden.
        let stageAccess = NativeWriteDirectoryAccess(backend: scopes)
        let stageGrant = try stageAccess.openBookmark(bookmark)
        let staged = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        let stagedResult = Outcomes()
        DispatchQueue.global().async {
            outcome(stagedResult) {
                try stageAccess.withDirectory(stageGrant) { lease in
                    try lease.withDescriptor { descriptor in
                        try stage(descriptor, name: "revoked.new"); staged.signal(); resume.wait()
                    }
                    try lease.publish { try publish($0, from: "revoked.new", to: "revoked.bin") }
                }
            }
            done.signal()
        }
        try check(staged.wait(timeout: .now() + 5) == .success, "actual staging paused")
        stageAccess.revoke(stageGrant)
        resume.signal()
        try check(done.wait(timeout: .now() + 5) == .success && stagedResult.matches(.revoked), "staging can exit after revoke")
        try check(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("revoked.bin").path), "revoke prevents later publication")
        try check(scopes.balanced, "revoked staging scope released")

        // Publication already in progress finishes before revoke linearizes.
        let publishAccess = NativeWriteDirectoryAccess(backend: scopes)
        let publishGrant = try publishAccess.openBookmark(bookmark)
        let publishing = DispatchSemaphore(value: 0), releasePublish = DispatchSemaphore(value: 0), publishDone = DispatchSemaphore(value: 0)
        let revokeStarted = DispatchSemaphore(value: 0), revokeDone = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            _ = try? publishAccess.withDirectory(publishGrant) { lease in
                try lease.withDescriptor { try stage($0, name: "critical.new") }
                try lease.publish { descriptor in
                    publishing.signal(); releasePublish.wait()
                    try publish(descriptor, from: "critical.new", to: "critical.bin")
                }
            }
            publishDone.signal()
        }
        try check(publishing.wait(timeout: .now() + 5) == .success, "publication fence entered")
        DispatchQueue.global().async { revokeStarted.signal(); publishAccess.revoke(publishGrant); revokeDone.signal() }
        try check(revokeStarted.wait(timeout: .now() + 5) == .success, "revoker scheduled")
        try check(revokeDone.wait(timeout: .now() + 0.1) == .timedOut, "revoke waits on short publication fence")
        releasePublish.signal()
        try check(publishDone.wait(timeout: .now() + 5) == .success && revokeDone.wait(timeout: .now() + 5) == .success, "fence and revoke complete")
        try check(FileManager.default.fileExists(atPath: directory.appendingPathComponent("critical.bin").path), "earlier publication is not rolled back")
        try refuses(.revoked) { try publishAccess.withDirectory(publishGrant) { _ in () } }

        // A directory at the same name with another inode is not the grant.
        let identityURL = directory.appendingPathComponent("identity", isDirectory: true)
        try FileManager.default.createDirectory(at: identityURL, withIntermediateDirectories: false)
        let identityScopes = SyntheticWriteScopes(identityURL)
        let identityAccess = NativeWriteDirectoryAccess(backend: identityScopes)
        let identityGrant = try identityAccess.openBookmark(bookmark)
        try FileManager.default.moveItem(at: identityURL, to: directory.appendingPathComponent("old-identity", isDirectory: true))
        try FileManager.default.createDirectory(at: identityURL, withIntermediateDirectories: false)
        try refuses(.conflict) { try identityAccess.withDirectory(identityGrant) { _ in () } }
        try check(identityScopes.balanced, "identity conflict releases scope")
        let link = directory.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: identityURL)
        try refuses(.invalidGrant) { try NativeWriteDirectoryAccess(backend: SyntheticWriteScopes(link)).openBookmark(bookmark) }
        let fifo = directory.appendingPathComponent("fifo")
        try check(mkfifo(fifo.path, 0o600) == 0, "create synthetic FIFO")
        try refuses(.invalidGrant) { try NativeWriteDirectoryAccess(backend: SyntheticWriteScopes(fifo)).openBookmark(bookmark) }

        let batchEntered = DispatchSemaphore(value: 0), batchResume = DispatchSemaphore(value: 0)
        let batch = NativeWriteDirectoryAccess(backend: scopes, afterAccess: { batchEntered.signal(); batchResume.wait() })
        let batchGrant = try batch.openBookmark(bookmark), group = DispatchGroup(), batchResults = Outcomes()
        for _ in 0..<NativeWriteDirectoryAccess.maxInFlight {
            group.enter()
            DispatchQueue.global().async { outcome(batchResults) { try batch.withDirectory(batchGrant) { _ in () } }; group.leave() }
        }
        for _ in 0..<NativeWriteDirectoryAccess.maxInFlight { try check(batchEntered.wait(timeout: .now() + 5) == .success, "active access limit filled") }
        try refuses(.resourceLimit) { try batch.withDirectory(batchGrant) { _ in () } }
        batch.revokeAll()
        for _ in 0..<NativeWriteDirectoryAccess.maxInFlight { batchResume.signal() }
        try check(group.wait(timeout: .now() + 5) == .success && batchResults.matches(.revoked, count: 4), "in-flight results revoked")
        try check(scopes.balanced, "all scopes balanced")

        let child = Process(), ready = Pipe(), control = Pipe()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.arguments = ["--held-directory-writer", directory.path]
        child.standardOutput = ready; child.standardInput = control; child.standardError = FileHandle.nullDevice
        try child.run()
        defer { if child.isRunning { child.terminate(); child.waitUntilExit() } }
        let readyLine = try ready.fileHandleForReading.read(upToCount: 6)
        try check(readyLine == Data("READY\n".utf8), "actual child coordinator entered")
        let waiting = NativeWriteDirectoryAccess(backend: scopes), waitResult = Outcomes(), waitDone = DispatchSemaphore(value: 0)
        let waitingGrant = try waiting.openBookmark(bookmark)
        DispatchQueue.global().async { outcome(waitResult) { try waiting.withDirectory(waitingGrant) { _ in () } }; waitDone.signal() }
        try check(waitDone.wait(timeout: .now() + 0.15) == .timedOut, "directory accessor waits for other-process writer")
        waiting.revokeAll()
        try check(waitDone.wait(timeout: .now() + 5) == .success && waitResult.matches(.revoked), "cancel actual directory coordination wait")
        control.fileHandleForWriting.write(Data([1])); try control.fileHandleForWriting.close(); child.waitUntilExit()
        try check(child.terminationStatus == 0 && scopes.balanced, "child exits and cancellation scope balanced")
        print("PASS: directory write capability, borrowed FD lifetime, limits, staging revocation, publication fence, observed permission denial, identity and real cross-process coordination cancellation")
    }
    static func main() {
        do {
            if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--held-directory-writer" {
                try heldWriter(URL(fileURLWithPath: CommandLine.arguments[2])); return
            }
            try run()
        } catch let TestFailure.failed(label) { fputs("Directory capability test failed: \(label)\n", stderr); exit(1) }
        catch { fputs("Directory capability test failed (safe diagnostic)\n", stderr); exit(1) }
    }
}
