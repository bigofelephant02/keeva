import AppKit
import Foundation

enum NativeSelectionTarget {
    case file
    case directory
}

protocol NativeFilePicking {
    func choose(_ target: NativeSelectionTarget, title: String, message: String,
                initialDirectory: URL?) throws -> URL?
    func chooseDestination(suggestedFilename: String, title: String, message: String) throws -> NativeDestinationSelection?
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

    func chooseDestination(suggestedFilename: String, title: String, message: String) throws -> NativeDestinationSelection? {
        try NativeDestinationPanel.choose(suggestedFilename: suggestedFilename, title: title,
                                          message: message)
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
        init(filename: NSTextField) { self.filename = filename }
        func panel(_ sender: Any, validate url: URL) throws {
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
    nonisolated static func choose(suggestedFilename: String, title: String, message: String) throws -> NativeDestinationSelection? {
        guard Thread.isMainThread else { throw FileAccessFailure.revoked }
        return try MainActor.assumeIsolated {
            try chooseOnMain(suggestedFilename: suggestedFilename, title: title,
                             message: message)
        }
    }
    private static func chooseOnMain(suggestedFilename: String, title: String, message: String) throws -> NativeDestinationSelection? {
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
        let delegate = Delegate(filename: field)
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
    func choose(in window: NSWindow, initialURL: URL?,
                completion: @escaping (Result<URL?, FileAccessFailure>) -> Void)
    func cancel()
}

final class AppKitBackupDirectoryPicker: BackupDirectoryPicking {
    private var panel: NSOpenPanel?

    func choose(in window: NSWindow, initialURL: URL?,
                completion: @escaping (Result<URL?, FileAccessFailure>) -> Void) {
        guard Thread.isMainThread else { completion(.failure(.revoked)); return }
        guard panel == nil else { completion(.failure(.conflict)); return }
        let picker = NSOpenPanel()
        panel = picker
        picker.title = "选择自动备份位置"
        picker.message = "自动备份将保存在所选文件夹。现有备份会保留在原位置。"
        picker.prompt = "使用此文件夹"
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
