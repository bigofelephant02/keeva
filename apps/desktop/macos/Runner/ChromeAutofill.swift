import Darwin
import Foundation
import Security
#if CHROME_AUTOFILL_RELAY
import AppKit
#endif
#if !CHROME_AUTOFILL_RELAY
import KeepluneNative
#endif

private enum ChromeWire {
    static let helperID = "dev.keeplune.chrome.autofill"
    static let chromeRequirement = """
        anchor apple generic and certificate leaf[subject.OU] = "EQHXZ8M8AV" and identifier "com.google.Chrome"
        """
    static let maxRequest = 16 * 1024
    static let maxReply = 256 * 1024

    struct Registration {
        let team: String
        let application: String
        let extensionOrigin: String
        let directory: URL

        init?(_ bundle: Bundle) {
            guard let application = bundle.bundleIdentifier,
                  application.range(of: #"^[a-zA-Z0-9.-]+$"#, options: .regularExpression) != nil,
                  let group = bundle.object(forInfoDictionaryKey: "KeeluneChromeAppGroup") as? String,
                  group.range(of: #"^[A-Z0-9]{10}\.klfill[a-z0-9]{0,8}$"#, options: .regularExpression) != nil,
                  let extensionID = bundle.object(forInfoDictionaryKey: "KeeluneChromeExtension") as? String,
                  extensionID.range(of: #"^[a-p]{32}$"#, options: .regularExpression) != nil,
                  ChromeWire.ownTeam() == String(group.prefix(10)),
                  let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
            else { return nil }
            self.application = application
            self.team = String(group.prefix(10))
            self.extensionOrigin = "chrome-extension://\(extensionID)/"
            self.directory = directory
        }

        var endpoint: URL { directory.appendingPathComponent("chrome.sock") }

        func requirement(_ identifier: String) -> String {
            """
            anchor apple generic and certificate leaf[subject.OU] = "\(team)" and identifier "\(identifier)"
            """
        }
    }

    static func ownTeam() -> String? {
        var current: SecCode?
        var code: SecStaticCode?
        var details: CFDictionary?
        guard SecCodeCopySelf([], &current) == errSecSuccess, let current,
              SecCodeCopyStaticCode(current, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: UInt32(kSecCSSigningInformation)),
                                            &details) == errSecSuccess,
              let details = details as? [String: Any]
        else { return nil }
        return details[kSecCodeInfoTeamIdentifier as String] as? String
    }

    static func signed(_ attributes: [String: Any], matching text: String) -> Bool {
        var guest: SecCode?
        var requirement: SecRequirement?
        guard SecCodeCopyGuestWithAttributes(nil, attributes as CFDictionary, [], &guest) == errSecSuccess,
              let guest,
              SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess,
              let requirement
        else { return false }
        return SecCodeCheckValidity(guest, [], requirement) == errSecSuccess
    }

    static func authenticate(_ fd: Int32, matching requirement: String) -> Bool {
        var token = audit_token_t()
        var size = socklen_t(MemoryLayout.size(ofValue: token))
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) == 0,
              size == MemoryLayout.size(ofValue: token)
        else { return false }
        let data = withUnsafeBytes(of: token) { Data($0) }
        return signed([kSecGuestAttributeAudit as String: data], matching: requirement)
    }

    static func openSocket() -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return -1 }
        if fcntl(fd, F_SETFD, FD_CLOEXEC) < 0 {
            close(fd)
            return -1
        }
        return fd
    }

    static func configurePeer(_ fd: Int32) -> Bool {
        var enabled: Int32 = 1
        var timeout = timeval(tv_sec: 40, tv_usec: 0)
        return fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 &&
            fcntl(fd, F_SETFL, 0) == 0 &&
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout.size(ofValue: enabled))) == 0 &&
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout))) == 0 &&
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout))) == 0
    }

    static func address(_ url: URL, _ operation: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        let path = url.path.utf8CString
        var address = sockaddr_un()
        guard path.count <= MemoryLayout.size(ofValue: address.sun_path) else { return -1 }
        address.sun_family = sa_family_t(AF_UNIX)
        let length = MemoryLayout<sockaddr_un>.size
        address.sun_len = UInt8(length)
        withUnsafeMutableBytes(of: &address.sun_path) { destination in
            path.withUnsafeBytes { destination.copyBytes(from: $0) }
        }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { operation($0, socklen_t(length)) }
        }
    }

    static func readAll(_ fd: Int32, _ bytes: UnsafeMutableRawBufferPointer) -> Bool {
        guard let base = bytes.baseAddress else { return false }
        var offset = 0
        while offset < bytes.count {
            let received = Darwin.read(fd, base.advanced(by: offset), bytes.count - offset)
            if received < 0 && errno == EINTR { continue }
            guard received > 0 else { return false }
            offset += received
        }
        return true
    }

    static func readFrame(_ fd: Int32, limit: Int) -> [UInt8]? {
        var length: UInt32 = 0
        guard withUnsafeMutableBytes(of: &length, { readAll(fd, $0) }),
              length > 0, length <= limit else { return nil }
        var bytes = [UInt8](repeating: 0, count: Int(length))
        if bytes.withUnsafeMutableBytes({ readAll(fd, $0) }) { return bytes }
        clear(&bytes)
        return nil
    }

    static func clear(_ bytes: inout [UInt8]) {
        bytes.withUnsafeMutableBytes {
            if let start = $0.baseAddress { _ = memset_s(start, $0.count, 0, $0.count) }
        }
    }

    // The credential handoff runs under the Rust session lock. Use one
    // nonblocking send and drop the connection rather than queue a stale frame.
    static func sendReply(_ fd: Int32, _ bytes: UnsafePointer<UInt8>, _ count: Int) -> Bool {
        var size = UInt32(count)
        return withUnsafeMutablePointer(to: &size) { header in
            var parts = [
                iovec(iov_base: header, iov_len: 4),
                iovec(iov_base: UnsafeMutableRawPointer(mutating: bytes), iov_len: count),
            ]
            return parts.withUnsafeMutableBufferPointer {
                var message = msghdr()
                message.msg_iov = $0.baseAddress
                message.msg_iovlen = 2
                return sendmsg(fd, &message, MSG_DONTWAIT) == 4 + count
            }
        }
    }

    #if CHROME_AUTOFILL_RELAY
    static func writeAll(_ fd: Int32, _ bytes: UnsafeRawBufferPointer) -> Bool {
        guard let base = bytes.baseAddress else { return false }
        var offset = 0
        while offset < bytes.count {
            let written = Darwin.write(fd, base.advanced(by: offset), bytes.count - offset)
            if written < 0 && errno == EINTR { continue }
            guard written > 0 else { return false }
            offset += written
        }
        return true
    }

    static func forward(_ bytes: inout [UInt8], to fd: Int32) -> Bool {
        defer { clear(&bytes) }
        var size = UInt32(bytes.count)
        return withUnsafeBytes(of: &size) { writeAll(fd, $0) } &&
            bytes.withUnsafeBytes { writeAll(fd, $0) }
    }
    #endif
}

#if CHROME_AUTOFILL_RELAY
@main
enum KeeluneChromeNativeHost {
    private static func fail(_ reason: String) -> Never {
        FileHandle.standardError.write(Data("Keelune Chrome: \(reason)\n".utf8))
        exit(EXIT_FAILURE)
    }

    private static func reply(_ status: String) {
        guard var data = (try? JSONEncoder().encode(["status": status])).map({ Array($0) }),
              ChromeWire.forward(&data, to: STDOUT_FILENO)
        else { fail("browser reply unavailable") }
    }

    static func main() {
        guard CommandLine.arguments.count == 2,
              let executable = Bundle.main.executableURL?.resolvingSymlinksInPath(),
              let app = Bundle(url: executable.deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()),
              let registration = ChromeWire.Registration(app)
        else { fail("signed registration unavailable") }
        guard CommandLine.arguments[1] == registration.extensionOrigin
        else { fail("extension identity refused") }
        guard fcntl(STDIN_FILENO, F_SETFL, 0) == 0, fcntl(STDOUT_FILENO, F_SETFL, 0) == 0
        else { fail("browser pipes unavailable") }
        guard ChromeWire.signed([kSecGuestAttributePid as String: getppid()],
                                matching: ChromeWire.chromeRequirement)
        else { reply("browserUnverified"); return }
        guard var first = ChromeWire.readFrame(STDIN_FILENO, limit: ChromeWire.maxRequest)
        else { return }
        if first == Array(#"{"action":"wake"}"#.utf8) {
            reply(NSWorkspace.shared.open(app.bundleURL) ? "waking" : "unavailable")
            return
        }
        let peer = ChromeWire.openSocket()
        guard peer >= 0 else { fail("local connection unavailable") }
        defer { close(peer) }
        var hello: UInt8 = 0
        guard ChromeWire.configurePeer(peer),
              ChromeWire.address(registration.endpoint, { connect(peer, $0, $1) }) == 0
        else { fail("Keelune connection unavailable") }
        guard read(peer, &hello, 1) == 1, hello == 1,
              ChromeWire.authenticate(peer, matching: registration.requirement(registration.application))
        else { fail("Keelune peer authentication failed") }
        repeat {
            guard ChromeWire.forward(&first, to: peer),
                  var response = ChromeWire.readFrame(peer, limit: ChromeWire.maxReply),
                  ChromeWire.forward(&response, to: STDOUT_FILENO)
            else { fail("connection ended") }
            guard let next = ChromeWire.readFrame(STDIN_FILENO, limit: ChromeWire.maxRequest)
            else { return }
            first = next
        } while true
    }
}
#else
protocol NativeBrowserSessionRouting {
    func publish(host: UInt64, token: KlSessionToken?)
}

final class MacosChromeAutofill: NativeBrowserSessionRouting {
    private let session: ChromeAutofillSession
    private let listener: ChromeAutofillListener?

    init() {
        let session = ChromeAutofillSession()
        self.session = session
        listener = ChromeAutofillListener(session: session)
    }

    func publish(host: UInt64, token: KlSessionToken?) {
        session.replace(host: host, token: token)
    }
}

// Mirrors only the already published Core routing token. No vault state or
// secret is stored in the platform adapter.
private final class ChromeAutofillSession: @unchecked Sendable {
    struct Snapshot {
        var host: UInt64 = 0
        var token = KlSessionToken()
    }
    private let lock = NSLock()
    private var value = Snapshot()

    func replace(host: UInt64, token: KlSessionToken?) {
        lock.lock()
        value = Snapshot(host: host, token: token ?? KlSessionToken())
        lock.unlock()
    }

    func snapshot() -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    /// Rust decides whether the token captured for this request is still the
    /// session the window presents; the platform keeps no generation.
    func whileCurrent(_ captured: Snapshot, _ operation: () -> Bool) -> Bool {
        guard lock.try() else { return false }
        defer { lock.unlock() }
        return kl_window_session_is(captured.host, captured.token) == KL_OK && operation()
    }
}

private final class ChromeAutofillListener {
    private let source: DispatchSourceRead

    init?(session: ChromeAutofillSession) {
        guard let registration = ChromeWire.Registration(.main) else { return nil }
        let expectedPeer = registration.requirement(ChromeWire.helperID)
        let lockURL = registration.directory.appendingPathComponent("chrome.lock")
        let owner = open(lockURL.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard owner >= 0 else { return nil }
        guard flock(owner, LOCK_EX | LOCK_NB) == 0 else { close(owner); return nil }
        let endpoint = registration.endpoint
        var file = stat()
        if lstat(endpoint.path, &file) == 0 {
            guard file.st_mode & S_IFMT == S_IFSOCK, file.st_uid == geteuid(),
                  unlink(endpoint.path) == 0 else { close(owner); return nil }
        } else if errno != ENOENT {
            close(owner)
            return nil
        }
        let listener = ChromeWire.openSocket()
        guard listener >= 0 else { close(owner); return nil }
        guard fcntl(listener, F_SETFL, O_NONBLOCK) == 0,
              ChromeWire.address(endpoint, { bind(listener, $0, $1) }) == 0
        else { close(listener); close(owner); return nil }
        guard chmod(endpoint.path, 0o600) == 0, listen(listener, 4) == 0
        else { unlink(endpoint.path); close(listener); close(owner); return nil }

        let slots = DispatchSemaphore(value: 4)
        source = DispatchSource.makeReadSource(fileDescriptor: listener,
            queue: DispatchQueue(label: "dev.keeplune.chrome.accept"))
        source.setEventHandler {
            let fd = accept(listener, nil, nil)
            guard fd >= 0 else { return }
            guard slots.wait(timeout: .now()) == .success else { close(fd); return }
            DispatchQueue.global(qos: .userInitiated).async {
                defer { close(fd); slots.signal() }
                guard ChromeWire.configurePeer(fd),
                      ChromeWire.authenticate(fd, matching: expectedPeer)
                else { return }
                var hello: UInt8 = 1
                guard send(fd, &hello, 1, MSG_DONTWAIT) == 1 else { return }
                Self.serve(fd, session: session)
            }
        }
        source.setCancelHandler {
            unlink(endpoint.path)
            close(listener)
            close(owner)
        }
        source.resume()
    }

    deinit { source.cancel() }

    private struct ReplyContext {
        let fd: Int32
        let session: ChromeAutofillSession
        let captured: ChromeAutofillSession.Snapshot
    }

    private static func serve(_ fd: Int32, session: ChromeAutofillSession) {
        guard let connection = kl_chrome_fill_connection() else { return }
        defer { kl_chrome_fill_close(connection) }
        while let request = ChromeWire.readFrame(fd, limit: ChromeWire.maxRequest) {
            let now = session.snapshot()
            var context = ReplyContext(fd: fd, session: session, captured: now)
            let result = withUnsafeMutablePointer(to: &context) { pointer in
                request.withUnsafeBufferPointer { bytes in
                    kl_chrome_fill_request(connection, now.host, now.token, bytes.baseAddress,
                        bytes.count, { raw, data, count in
                            guard let raw, let data else { return false }
                            let context = raw.assumingMemoryBound(to: ReplyContext.self).pointee
                            return context.session.whileCurrent(context.captured) {
                                ChromeWire.sendReply(context.fd, data, count)
                            }
                        }, UnsafeMutableRawPointer(pointer))
                }
            }
            if result != UInt32(KL_OK) { return }
        }
    }
}
#endif
