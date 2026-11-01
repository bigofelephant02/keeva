import AppKit
import Foundation
import Darwin

// Internal synthetic-only App Sandbox experiment. Never part of Keeplune.
@MainActor final class Probe: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private var status: NSTextField!
    private var started = false
    private let expected = URL(fileURLWithPath: "/Users/taicheng/dev/source/taicheng/keeplune/target/ui-acceptance/single-selection-metadata-probe/selected-output.bin")
    func applicationDidFinishLaunching(_ notification: Notification) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 180), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Synthetic Single Selection Probe"
        let content = NSStackView(); content.orientation = .vertical; content.spacing = 16
        content.translatesAutoresizingMaskIntoConstraints = false
        status = NSTextField(labelWithString: "Synthetic-only: one Save panel, no folder authorization.")
        let run = NSButton(title: "Run synthetic probe", target: self, action: #selector(runProbe))
        let quit = NSButton(title: "Quit", target: self, action: #selector(quitProbe))
        content.addArrangedSubview(status); content.addArrangedSubview(run); content.addArrangedSubview(quit)
        window.contentView!.addSubview(content)
        NSLayoutConstraint.activate([content.centerXAnchor.constraint(equalTo: window.contentView!.centerXAnchor), content.centerYAnchor.constraint(equalTo: window.contentView!.centerYAnchor)])
        window.center(); window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    @objc private func quitProbe() { NSApp.terminate(nil) }
    private func report(_ values: [String: Any]) {
        do {
            let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let directory = root.appendingPathComponent("SingleSelectionProbe", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let output = directory.appendingPathComponent("result.json")
            guard !FileManager.default.fileExists(atPath: output.path) else { status.stringValue = "Receipt already exists; preserved."; return }
            let data = try JSONSerialization.data(withJSONObject: values, options: [.sortedKeys, .prettyPrinted])
            try data.write(to: output, options: .withoutOverwriting)
            status.stringValue = "Probe finished. Receipt retained in sandbox Application Support."
        } catch { status.stringValue = "Receipt could not be written; existing files preserved." }
    }
    @objc private func runProbe() {
        guard !started else { return }; started = true
        var receipt: [String: Any] = ["synthetic_only": true, "save_panels": 1, "folder_panels": 0]
        let panel = NSSavePanel()
        panel.title = "Save synthetic probe output"
        panel.directoryURL = expected.deletingLastPathComponent()
        panel.nameFieldStringValue = expected.lastPathComponent
        panel.canCreateDirectories = false
        guard panel.runModal() == .OK, let target = panel.url else { receipt["cancelled"] = true; report(receipt); return }
        guard target.standardizedFileURL == expected.standardizedFileURL else { receipt["wrong_target_refused"] = true; report(receipt); return }
        let accessing = target.startAccessingSecurityScopedResource()
        receipt["explicit_scope_started"] = accessing
        defer { if accessing { target.stopAccessingSecurityScopedResource() } }
        var coordinatedError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: target, options: [], error: &coordinatedError) { coordinated in
            receipt["coordinator_entered"] = true
            guard coordinated.standardizedFileURL == expected.standardizedFileURL else { receipt["coordinator_target_refused"] = true; return }
            do {
                let replacement = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: coordinated, create: true)
                receipt["replacement_directory_created"] = true
                // Only our exclusively created scratch files are removed. Target is retained.
                defer { try? FileManager.default.removeItem(at: replacement) }
                let payload: [UInt8] = [83, 89, 78, 0, 253, 42]
                func stage(_ name: String) throws -> URL {
                    let url = replacement.appendingPathComponent(name)
                    let fd = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
                    guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
                    defer { Darwin.close(fd) }
                    let written = payload.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
                    guard written == payload.count, Darwin.fsync(fd) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
                    return url
                }
                let first = try stage("first-stage.bin")
                var a = stat(), b = stat()
                receipt["stage_matches_replacement_volume"] = lstat(first.path, &a) == 0 && lstat(replacement.path, &b) == 0 && a.st_dev == b.st_dev
                let published = renamex_np(first.path, coordinated.path, UInt32(RENAME_EXCL))
                let firstErrno = published == 0 ? 0 : errno
                receipt["publish_errno"] = Int(firstErrno)
                receipt["published"] = published == 0
                guard published == 0 else { return }
                let original = try Data(contentsOf: coordinated)
                var targetInfo = stat()
                receipt["bytes_match"] = original == Data(payload)
                receipt["mode_0600"] = lstat(coordinated.path, &targetInfo) == 0 && targetInfo.st_mode & 0o777 == 0o600
                receipt["stage_same_volume_as_target"] = a.st_dev == targetInfo.st_dev
                let parentFD = Darwin.open(coordinated.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
                receipt["parent_open_errno"] = parentFD < 0 ? Int(errno) : 0
                if parentFD >= 0 {
                    let synced = Darwin.fsync(parentFD)
                    receipt["parent_fsync_errno"] = synced == 0 ? 0 : Int(errno)
                    receipt["parent_fsync_succeeded"] = synced == 0
                    Darwin.close(parentFD)
                }
                if false {
                    let targetFD = Darwin.open(coordinated.path, O_RDWR | O_CLOEXEC | O_NOFOLLOW)
                    receipt["volume_target_open_errno"] = targetFD < 0 ? Int(errno) : 0
                    if targetFD >= 0 {
                        let start = ProcessInfo.processInfo.systemUptime
                        let code = fsync_volume_np(targetFD, SYNC_VOLUME_FULLSYNC | SYNC_VOLUME_WAIT)
                        receipt["volume_fullsync_return_code"] = Int(code)
                        receipt["volume_fullsync_succeeded"] = code == 0
                        receipt["volume_fullsync_seconds"] = ProcessInfo.processInfo.systemUptime - start
                        Darwin.close(targetFD)
                        receipt["post_volume_sync_bytes_match"] = try Data(contentsOf: coordinated) == original
                    }
                }
                if true {
                    receipt["metadata_probe"] = true
                    let metadataFD = Darwin.open(coordinated.deletingLastPathComponent().path,
                        O_EVTONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
                    receipt["metadata_parent_open_errno"] = metadataFD < 0 ? Int(errno) : 0
                    if metadataFD >= 0 {
                        defer { Darwin.close(metadataFD) }
                        var metadataInfo = stat()
                        receipt["metadata_parent_is_directory"] = fstat(metadataFD, &metadataInfo) == 0 && metadataInfo.st_mode & S_IFMT == S_IFDIR
                        let flags = fcntl(metadataFD, F_GETFL)
                        receipt["metadata_event_only_flag"] = flags >= 0 && flags & O_EVTONLY != 0
                        let start = ProcessInfo.processInfo.systemUptime
                        let synced = Darwin.fsync(metadataFD)
                        receipt["metadata_parent_fsync_errno"] = synced == 0 ? 0 : Int(errno)
                        receipt["metadata_parent_fsync_succeeded"] = synced == 0
                        receipt["metadata_parent_fsync_seconds"] = ProcessInfo.processInfo.systemUptime - start
                        let fullStart = ProcessInfo.processInfo.systemUptime
                        let fullySynced = fcntl(metadataFD, F_FULLFSYNC, 0)
                        receipt["metadata_parent_fullfsync_errno"] = fullySynced == 0 ? 0 : Int(errno)
                        receipt["metadata_parent_fullfsync_succeeded"] = fullySynced == 0
                        receipt["metadata_parent_fullfsync_seconds"] = ProcessInfo.processInfo.systemUptime - fullStart
                        var byte: UInt8 = 0
                        let bytesRead = Darwin.read(metadataFD, &byte, 1)
                        receipt["metadata_parent_read_return"] = Int(bytesRead)
                        receipt["metadata_parent_read_errno"] = bytesRead < 0 ? Int(errno) : 0
                        // Test actual directory enumeration without recording names.
                        let duplicate = Darwin.dup(metadataFD)
                        if duplicate >= 0 {
                            errno = 0
                            if let directory = fdopendir(duplicate) {
                                errno = 0
                                let entry = readdir(directory)
                                receipt["metadata_parent_enumeration_has_entry"] = entry != nil
                                receipt["metadata_parent_enumeration_errno"] = entry == nil ? Int(errno) : 0
                                closedir(directory)
                            } else {
                                receipt["metadata_parent_fdopendir_errno"] = Int(errno)
                                Darwin.close(duplicate)
                            }
                        } else { receipt["metadata_parent_dup_errno"] = Int(errno) }
                        let siblingFD = Darwin.openat(metadataFD, "metadata-unauthorized-sibling.bin",
                            O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
                        let siblingError = siblingFD < 0 ? errno : 0
                        receipt["metadata_openat_sibling_errno"] = Int(siblingError)
                        receipt["metadata_openat_sibling_denied"] = siblingFD < 0 && (siblingError == EPERM || siblingError == EACCES || siblingError == EBADF)
                        if siblingFD >= 0 { Darwin.close(siblingFD) }
                        receipt["metadata_post_sync_bytes_match"] = try Data(contentsOf: coordinated) == original
                    }
                }
                let second = try stage("second-stage.bin")
                let repeated = renamex_np(second.path, coordinated.path, UInt32(RENAME_EXCL))
                let secondErrno = repeated == 0 ? 0 : errno
                receipt["second_publish_errno"] = Int(secondErrno)
                receipt["existing_target_refused"] = repeated == -1 && secondErrno == EEXIST
                receipt["existing_target_unchanged"] = try Data(contentsOf: coordinated) == original
                let sibling = coordinated.deletingLastPathComponent().appendingPathComponent("unauthorized-sibling.bin")
                let siblingFD = Darwin.open(sibling.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
                let siblingErrno = siblingFD >= 0 ? 0 : errno
                receipt["sibling_errno"] = Int(siblingErrno)
                receipt["sibling_denied"] = siblingFD == -1 && (siblingErrno == EPERM || siblingErrno == EACCES)
                // Unexpected created sibling is preserved as evidence, never unlinked.
                if siblingFD >= 0 { Darwin.close(siblingFD) }
            } catch let error as NSError {
                receipt["operation_error_domain"] = error.domain
                receipt["operation_error_code"] = error.code
            }
        }
        if let error = coordinatedError { receipt["coordination_error_domain"] = error.domain; receipt["coordination_error_code"] = error.code }
        report(receipt)
    }
}
@main struct Main {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = Probe(); app.delegate = delegate
        app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(delegate) {}
    }
}
