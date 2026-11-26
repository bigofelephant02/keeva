import AppKit

protocol NativeWebsiteOpening {
    func open(_ url: URL) -> Bool
}

struct AppKitWebsiteOpener: NativeWebsiteOpening {
    func open(_ url: URL) -> Bool { NSWorkspace.shared.open(url) }
}
