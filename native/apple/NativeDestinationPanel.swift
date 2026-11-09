import AppKit
import Foundation

// One system directory selection plus its native filename accessory. The
// resulting authority is explicitly directory-scoped; never upgraded from a
// file bookmark. Rust still owns filename/business validation and publication.
struct NativeDestinationSelection {
    let url: URL
    let access: NativeWriteDirectoryAccess
    let capability: WriteDirectoryCapability
    let bookmark: DirectoryWriteBookmark
}

@MainActor enum NativeDestinationPanel {
    private final class Delegate: NSObject, NSOpenSavePanelDelegate {
        let filename: NSTextField
        let isCurrent: @MainActor () -> Bool
        init(filename: NSTextField, isCurrent: @escaping @MainActor () -> Bool) {
            self.filename = filename; self.isCurrent = isCurrent
        }
        func panel(_ sender: Any, validate url: URL) throws {
            guard isCurrent() else { throw FileAccessFailure.revoked }
            // This protects the selected-directory capability from path escape;
            // no extension, overwrite or vault-format decisions live here.
            guard Self.isSingleFilename(filename.stringValue) else {
                throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteInvalidFileNameError,
                    userInfo: [NSLocalizedDescriptionKey: "请输入有效的文件名，不能包含路径分隔符。"])
            }
        }
        static func isSingleFilename(_ name: String) -> Bool {
            !name.isEmpty && name != "." && name != ".." &&
                !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || $0 == "/" || $0 == "\\" }
        }
    }
    nonisolated static func choose(suggestedFilename: String, title: String, message: String,
                       isCurrent: @escaping @MainActor () -> Bool) throws -> NativeDestinationSelection? {
        guard Thread.isMainThread else { throw FileAccessFailure.revoked }
        return try MainActor.assumeIsolated {
            try chooseOnMain(suggestedFilename: suggestedFilename, title: title,
                             message: message, isCurrent: isCurrent)
        }
    }
    private static func chooseOnMain(suggestedFilename: String, title: String, message: String,
                       isCurrent: @escaping @MainActor () -> Bool) throws -> NativeDestinationSelection? {
        guard isCurrent() else { throw FileAccessFailure.revoked }
        let panel = NSOpenPanel()
        panel.title = title; panel.message = message; panel.prompt = "保存"
        panel.canChooseFiles = false; panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false; panel.canCreateDirectories = true
        let field = NSTextField(string: suggestedFilename)
        field.setAccessibilityLabel("文件名")
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 320).isActive = true
        let label = NSTextField(labelWithString: "文件名：")
        let accessory = NSStackView(views: [label, field])
        accessory.orientation = .horizontal; accessory.alignment = .firstBaseline; accessory.spacing = 8
        accessory.edgeInsets = NSEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        panel.accessoryView = accessory
        panel.isAccessoryViewDisclosed = true
        panel.initialFirstResponder = field
        let delegate = Delegate(filename: field, isCurrent: isCurrent)
        panel.delegate = delegate
        let response = withExtendedLifetime(delegate) { panel.runModal() }
        guard isCurrent() else { throw FileAccessFailure.revoked }
        guard response == .OK else { return nil }
        guard let directory = panel.url else { throw FileAccessFailure.unavailable }
        guard directory.isFileURL, Delegate.isSingleFilename(field.stringValue) else { throw FileAccessFailure.invalidGrant }
        let target = directory.appendingPathComponent(field.stringValue, isDirectory: false)
        guard target.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL else { throw FileAccessFailure.invalidGrant }
        let access = NativeWriteDirectoryAccess()
        do {
            let bookmark = try DirectoryWriteBookmark.forSelectedDirectory(directory)
            let capability = try access.openBookmark(bookmark)
            guard isCurrent(), access.isCurrent(capability) else { throw FileAccessFailure.revoked }
            return NativeDestinationSelection(url: target, access: access, capability: capability, bookmark: bookmark)
        } catch { access.shutdown(); throw error }
    }
}
