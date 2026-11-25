import AppKit

enum NativeWebsiteFailure: Error {
    case invalidAddress, stale, launchFailed
}

protocol NativeWebsiteOpening {
    func open(_ url: URL) -> Bool
}

struct AppKitWebsiteOpener: NativeWebsiteOpening {
    func open(_ url: URL) -> Bool { NSWorkspace.shared.open(url) }
}

enum NativeWebsiteLink {
    // The address comes from the Rust one-shot ticket consumer.
    static func openValidated(_ address: String, isCurrent: () throws -> Bool,
                     launch: (URL) -> Bool) throws {
        guard Thread.isMainThread else { throw NativeWebsiteFailure.stale }
        guard let url = URLComponents(string: address)?.url else {
            throw NativeWebsiteFailure.invalidAddress
        }
        guard try isCurrent() else { throw NativeWebsiteFailure.stale }
        guard launch(url) else { throw NativeWebsiteFailure.launchFailed }
    }
}
