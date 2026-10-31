import AppKit

enum NativeWebsiteFailure: Error {
    case invalidAddress, unsupportedScheme, credentials, tooLong, stale, launchFailed
}

enum NativeWebsiteLink {
    static func parse(_ value: String) throws -> URL {
        guard value.utf8.count <= 8192 else { throw NativeWebsiteFailure.tooLong }
        guard !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw NativeWebsiteFailure.invalidAddress
        }
        let address = value.trimmingCharacters(in: .whitespaces)
        guard !address.isEmpty, let parts = URLComponents(string: address),
              let scheme = parts.scheme?.lowercased() else { throw NativeWebsiteFailure.invalidAddress }
        guard scheme == "https" || scheme == "http" else { throw NativeWebsiteFailure.unsupportedScheme }
        guard parts.user == nil, parts.password == nil else { throw NativeWebsiteFailure.credentials }
        guard let host = parts.host, !host.isEmpty,
              !host.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }),
              parts.port.map({ (1...65535).contains($0) }) ?? true,
              let url = parts.url else { throw NativeWebsiteFailure.invalidAddress }
        return url
    }

    // Reject a newer authoritative value rather than launching an address
    // the user has not observed in the inspector. The final open gate still
    // checks that this same revision remains current.
    static func parseObserved(_ value: String, observedRevision: UInt64,
                              actualRevision: UInt64) throws -> URL {
        guard observedRevision == actualRevision else { throw NativeWebsiteFailure.stale }
        return try parse(value)
    }

    // The caller revalidates the Rust session and exact read revision here, on
    // the UI thread, immediately before handing the explicit user action to OS.
    static func open(_ url: URL, isCurrent: () throws -> Bool,
                     launch: (URL) -> Bool = { NSWorkspace.shared.open($0) }) throws {
        guard Thread.isMainThread else { throw NativeWebsiteFailure.stale }
        let allowed = try parse(url.absoluteString)
        guard try isCurrent() else { throw NativeWebsiteFailure.stale }
        guard launch(allowed) else { throw NativeWebsiteFailure.launchFailed }
    }
}
