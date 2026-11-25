import AppKit
import Foundation

enum NativeSelectionTarget {
    case file
    case directory
}

/// Panel text supplied by the UI; the platform shows it unchanged.
struct NativePanelPrompt {
    var title = "", message = "", button = "", fieldLabel = "", invalidName = ""
    init(_ raw: [String: Any]? = nil) {
        func text(_ key: String) -> String { raw?[key] as? String ?? "" }
        title = text("title"); message = text("message"); button = text("button")
        fieldLabel = text("fieldLabel"); invalidName = text("invalidName")
    }
}

protocol NativeFilePicking {
    func choose(_ target: NativeSelectionTarget, title: String, message: String,
                initialDirectory: URL?) throws -> URL?
    func chooseDestination(suggestedFilename: String, prompt: NativePanelPrompt) throws -> NativeDestinationSelection?
}

struct AppKitFilePicker: NativeFilePicking {
    func choose(_ target: NativeSelectionTarget, title: String, message: String,
                initialDirectory: URL?) throws -> URL? {
        guard Thread.isMainThread else { throw FileAccessFailure.revoked }
        let panel = NSOpenPanel()
        panel.title = title
        panel.message = message
        panel.canChooseFiles = target == .file
        panel.canChooseDirectories = target == .directory
        panel.allowsMultipleSelection = false
        if let initialDirectory { panel.directoryURL = initialDirectory }
        guard panel.runModal() == .OK else { return nil }
        guard let url = panel.url else { throw FileAccessFailure.unavailable }
        return url
    }

    func chooseDestination(suggestedFilename: String, prompt: NativePanelPrompt) throws -> NativeDestinationSelection? {
        try NativeDestinationPanel.choose(suggestedFilename: suggestedFilename, prompt: prompt)
    }
}

// The panel reports the chosen directory and the filename entered in its accessory.
struct NativeDestinationSelection {
    let directory: URL
    let filename: String
}

@MainActor enum NativeDestinationPanel {
    private final class Delegate: NSObject, NSOpenSavePanelDelegate {
        let filename: NSTextField
        let invalidName: String
        init(filename: NSTextField, invalidName: String) { self.filename = filename; self.invalidName = invalidName }
        func panel(_ sender: Any, validate url: URL) throws {
            // This protects the selected-directory capability from path escape;
            // no extension, overwrite or vault-format decisions live here.
            guard Self.isSingleFilename(filename.stringValue) else {
                throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteInvalidFileNameError,
                    userInfo: [NSLocalizedDescriptionKey: invalidName])
            }
        }
        static func isSingleFilename(_ name: String) -> Bool {
            !name.isEmpty && name != "." && name != ".." &&
                !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || $0 == "/" || $0 == "\\" }
        }
    }
    nonisolated static func choose(suggestedFilename: String, prompt: NativePanelPrompt) throws -> NativeDestinationSelection? {
        guard Thread.isMainThread else { throw FileAccessFailure.revoked }
        return try MainActor.assumeIsolated {
            try chooseOnMain(suggestedFilename: suggestedFilename, prompt: prompt)
        }
    }
    private static func chooseOnMain(suggestedFilename: String, prompt: NativePanelPrompt) throws -> NativeDestinationSelection? {
        let panel = NSOpenPanel()
        panel.title = prompt.title; panel.message = prompt.message
        if !prompt.button.isEmpty { panel.prompt = prompt.button }
        panel.canChooseFiles = false; panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false; panel.canCreateDirectories = true
        let field = NSTextField(string: suggestedFilename)
        field.setAccessibilityLabel(prompt.fieldLabel)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 320).isActive = true
        let label = NSTextField(labelWithString: prompt.fieldLabel)
        let accessory = NSStackView(views: [label, field])
        accessory.orientation = .horizontal; accessory.alignment = .firstBaseline; accessory.spacing = 8
        accessory.edgeInsets = NSEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        panel.accessoryView = accessory
        panel.isAccessoryViewDisclosed = true
        panel.initialFirstResponder = field
        let delegate = Delegate(filename: field, invalidName: prompt.invalidName)
        panel.delegate = delegate
        let response = withExtendedLifetime(delegate) { panel.runModal() }
        guard response == .OK else { return nil }
        guard let directory = panel.url else { throw FileAccessFailure.unavailable }
        guard directory.isFileURL, Delegate.isSingleFilename(field.stringValue) else { throw FileAccessFailure.invalidGrant }
        let target = directory.appendingPathComponent(field.stringValue, isDirectory: false)
        guard target.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL else { throw FileAccessFailure.invalidGrant }
        return NativeDestinationSelection(directory: directory, filename: field.stringValue)
    }
}


protocol BackupDirectoryPicking {
    func choose(in window: NSWindow, initialURL: URL?, prompt: NativePanelPrompt,
                completion: @escaping (Result<URL?, FileAccessFailure>) -> Void)
    func cancel()
}

final class AppKitBackupDirectoryPicker: BackupDirectoryPicking {
    private var panel: NSOpenPanel?

    func choose(in window: NSWindow, initialURL: URL?, prompt: NativePanelPrompt,
                completion: @escaping (Result<URL?, FileAccessFailure>) -> Void) {
        guard Thread.isMainThread else { completion(.failure(.revoked)); return }
        guard panel == nil else { completion(.failure(.conflict)); return }
        let picker = NSOpenPanel()
        panel = picker
        picker.title = prompt.title
        picker.message = prompt.message
        if !prompt.button.isEmpty { picker.prompt = prompt.button }
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.allowsMultipleSelection = false
        picker.canCreateDirectories = true
        if let initialURL { picker.directoryURL = initialURL }
        picker.beginSheetModal(for: window) { [weak self] response in
            guard self?.panel === picker else { completion(.success(nil)); return }
            self?.panel = nil
            guard response == .OK else { completion(.success(nil)); return }
            guard let url = picker.url else { completion(.failure(.unavailable)); return }
            completion(.success(url))
        }
    }

    func cancel() {
        let picker = panel
        panel = nil
        picker?.cancel(nil)
    }
}
