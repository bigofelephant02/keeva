import Cocoa
import FlutterMacOS
import KeepluneNative

// Platform transport only. Rust owns source, sessions, epochs and lifecycle state.
// Main thread owns the channel/capability mapping; crypto and file IO run off it.
private enum BackupFailure: Error { case failed }

class CoreBridge {
    private let host: UInt64
    private let queue = DispatchQueue(label: "dev.keeplune.core", qos: .userInitiated)
    private var channel: FlutterMethodChannel?
    private let revokeInputs: () -> Void
    var inputPrivacyContext: String { clipboardContext }
    private var access: NativeFileAccess?
    private var binding: NativeReadSourceBinding?
    private var workspace: NativeRecoveryWorkspace?
    private var detachedRecoveryName: String?
    private var recoveryListing: [Data: String] = [:]
    private var sourceID: Data?
    private var selectionID: String?
    private var vaultURL: URL?
    private var readCapability: FileCapability?
    private var readBookmark: Data?
    private var writeAccess: NativeWriteDirectoryAccess?
    private var writeCapability: WriteDirectoryCapability?
    private let preferencesStore = NativePreferencesStore()
    private let navigationStore = NativeNavigationStore()
    private var preferences = NativeAppPreferences()
    var currentPreferences: NativeAppPreferences { preferences }
    func updatePreferences(_ value: NativeAppPreferences) throws {
        try preferencesStore.save(value)
        if !value.restoreNavigation { navigationStore.clear() }
        if value.clipboardSeconds != preferences.clipboardSeconds { clearClipboard() }
        preferences = value
        applyAppearance()
        channel?.invokeMethod("preferencesChanged", arguments: value.transport)
    }
    private var activeSession: KlSessionToken?
    private var idlePolicy = NativeIdleLockPolicy(now: ProcessInfo.processInfo.systemUptime)
    private var idleTimer: Timer?
    private var activityMonitor: Any?
    private var editableToken: KlSessionToken?
    private var local: NativeLocalWriteBinding?
    private var discardChoice: (ticket: String, observation: NativeRecoveryRetirementObservation)?
    private var closePending = false
    private var interfaceBlocked = false
    private var draftSaveAvailable = false
    // Window presentation only. Rust owns the history, its cursor and commands.
    private var historyUndoAvailable = false
    private var historyRedoAvailable = false
    private var historyUndoTitle = "撤销"
    private var historyRedoTitle = "重做"
    private var historyMenuContext = "blocked"
    private var creationKeyfile: (access: NativeFileAccess, capability: FileCapability, name: String, url: URL)?
    private var creatingRequest: NativeNewVaultRequest?
    private struct NewLocation { let url: URL; let access: NativeWriteDirectoryAccess; let capability: WriteDirectoryCapability; let bookmark: DirectoryWriteBookmark }
    private var creationLocation: NewLocation?
    private var pendingRecoveryCopy: NativeRecoverySaveAsRequest?
    private var savingAsIsBackup = false
    private var savingAs: NativeSaveAsBinding?
    private var saveAsLocation: NewLocation?
    private var savedCopyBookmark: Data?
    private struct RecoveryListItem { let id: Data; let name: String; let unavailable: Bool }
    private struct RecoveryPage { let items: [RecoveryListItem]; let next: Int? }
    private struct OpenPayload {
        let workspace: NativeRecoveryWorkspace?
        let id: Data?
        let recovery: UInt32
        var readOnlyNotice: String? {
            workspace == nil ? "当前以只读方式打开，暂时无法检查此前未保存的修改。请检查本机存储空间与权限，然后重新打开以恢复编辑。" : nil
        }
    }
    private struct UnlockPayload { let token: KlSessionToken; let editable: Bool; let local: NativeLocalWriteBinding?; let vaultName: String? }
    private struct SavedLocationPresentation { let bookmark: Data?; let vaultName: String? }
    private struct WebsitePayload { let url: URL; let revision: UInt64 }
    private var generation: UInt64 = 0
    private var displayVaultName: String?
    private var screenLockObserver: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?
    private var terminationObserver: NSObjectProtocol?
    private var inactiveObserver: NSObjectProtocol?
    private var attachmentRead: NativeFileAccess?
    private var attachmentExportAccess: NativeWriteDirectoryAccess?
    private struct StagedAttachment { let name: String; let data: Data }
    private var stagedAttachments: [String: StagedAttachment] = [:]
    private var pending = 0
    private var keyfile: (access: NativeFileAccess, capability: FileCapability)?
    private let clipboard = NativeProtectedClipboard()
    private var clipboardContext = UUID().uuidString
    private var lastEntryPointerModifiers: NSEvent.ModifierFlags = []
    private func clearClipboard() { clipboard.clear() }

    init(messenger: FlutterBinaryMessenger, revokeInputs: @escaping () -> Void = {}) {
        self.revokeInputs = revokeInputs
        var created: UInt64 = 0
        _ = kl_host_create(&created)
        host = created
        preferences = preferencesStore.load()
        applyAppearance()
        channel = FlutterMethodChannel(name: "dev.keeplune/core", binaryMessenger: messenger)
        screenLockObserver = NativeSystemLockEvents.observe(center: DistributedNotificationCenter.default(), name: NSNotification.Name("com.apple.screenIsLocked")) { [weak self] in self?.systemLock() }
        terminationObserver = NativeSystemLockEvents.observe(center: NotificationCenter.default, name: NSApplication.willTerminateNotification) { [weak self] in self?.reset() }
        inactiveObserver = NativeSystemLockEvents.observe(center: NSWorkspace.shared.notificationCenter, name: NSWorkspace.sessionDidResignActiveNotification) { [weak self] in self?.systemLock() }
        sleepObserver = NativeSystemLockEvents.observe(center: NSWorkspace.shared.notificationCenter, name: NSWorkspace.willSleepNotification) { [weak self] in self?.systemLock() }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.checkIdleLock() }
        RunLoop.main.add(timer, forMode: .common); idleTimer = timer
        activityMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .mouseMoved, .leftMouseDragged, .rightMouseDragged]) { [weak self] event in
            self?.idlePolicy.activity(at: ProcessInfo.processInfo.systemUptime)
            if event.type == .leftMouseDown {
                self?.lastEntryPointerModifiers = event.modifierFlags
            }
            return event
        }
        channel?.setMethodCallHandler { [weak self] call, result in
            guard let self else { result(FlutterError(code: "closed", message: "应用已关闭", details: nil)); return }
            self.handle(call, result)
        }
    }
    deinit {
        revokeInputs()
        idleTimer?.invalidate()
        if let activityMonitor { NSEvent.removeMonitor(activityMonitor) }
        if let screenLockObserver { DistributedNotificationCenter.default().removeObserver(screenLockObserver) }
        if let sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver) }
        if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) }
        if let inactiveObserver { NSWorkspace.shared.notificationCenter.removeObserver(inactiveObserver) }
        clearClipboard()
        attachmentRead?.shutdown(); attachmentExportAccess?.shutdown()
        pendingRecoveryCopy?.cancel()
        savingAs?.cancel(); saveAsLocation?.access.shutdown()
        creatingRequest?.cancel(); creationKeyfile?.access.shutdown(); creationLocation?.access.shutdown()
        access?.shutdown(); keyfile?.access.shutdown(); writeAccess?.shutdown(); workspace?.recoveryAccess.shutdown(); _ = kl_host_destroy(host)
    }
    private func applyAppearance() {
        switch preferences.appearance {
        case .system: NSApp?.appearance = nil
        case .light: NSApp?.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp?.appearance = NSAppearance(named: .darkAqua)
        }
    }
    private func checkIdleLock() {
        guard let token = activeSession else { return }
        var status = KlSessionStatus()
        guard kl_session_status(host, token.handle, &status) == KL_OK, status.unlocked == 1, status.epoch == token.epoch else {
            systemLock(); return
        }
        if idlePolicy.expired(at: ProcessInfo.processInfo.systemUptime, minutes: preferences.idleMinutes) { systemLock() }
    }
    private static func savedLocationState(_ local: NativeLocalWriteBinding, host: UInt64,
                                           handle: UInt64, epoch: UInt64, revision: UInt64) throws -> KlLocalState {
        guard local.acceptsSession(handle: handle, epoch: epoch) else { throw FileAccessFailure.revoked }
        var session = KlSessionStatus()
        let code = kl_session_status(host, handle, &session)
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        guard session.unlocked == 1, session.epoch == epoch else { throw FileAccessFailure.revoked }
        let state = try local.state()
        guard state.phase == 0, state.revision == revision, state.saved_revision == revision else {
            throw FileAccessFailure.conflict
        }
        return state
    }

    // Atomic replacement changes the file identity behind the read bookmark.
    // This only renews platform location metadata under the existing write grant.
    private static func refreshSavedBookmark(_ local: NativeLocalWriteBinding, host: UInt64,
        handle: UInt64, epoch: UInt64, revision: UInt64, workspace: NativeRecoveryWorkspace?,
        identity: Data?, url: URL?, writes: NativeWriteDirectoryAccess?, grant: WriteDirectoryCapability?) throws -> Data {
        _ = try savedLocationState(local, host: host, handle: handle, epoch: epoch, revision: revision)
        guard let workspace, let identity, let url, let writes, let grant else { throw FileAccessFailure.unavailable }
        let bookmark = try writes.withDirectory(grant) { lease in try lease.withDescriptor { _ in
            guard let previous = try workspace.location(sourceID: identity),
                  previous.location.filename == url.lastPathComponent,
                  try workspace.sourceIdentity(forVaultAt: url) == identity else { throw FileAccessFailure.conflict }
            let currentURL = URL(fileURLWithPath: url.path)
            let bookmark = try SecurityScopedBookmarks.bookmarkForReadSelection(currentURL)
            let resolved = try SecurityScopedBookmarks().resolve(bookmark)
            guard !resolved.stale, resolved.url.standardizedFileURL == url.standardizedFileURL else {
                throw FileAccessFailure.staleBookmark
            }
            _ = try savedLocationState(local, host: host, handle: handle, epoch: epoch, revision: revision)
            try workspace.rememberSelection(.init(sourceID: identity, filename: url.lastPathComponent,
                readBookmark: bookmark, writeDirectoryBookmark: previous.location.writeDirectoryBookmark,
                lastOpened: previous.location.lastOpened), replacing: previous.version)
            return bookmark
        } }
        _ = try savedLocationState(local, host: host, handle: handle, epoch: epoch, revision: revision)
        return bookmark
    }

    private func backupVaultID() -> String? {
        guard let sourceID, sourceID.count >= 8 else { return nil }
        return sourceID.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Mandatory protection for the remaining legacy high-risk mutation routes.
    /// Normal saves and daily backup admission run through typed Rust safe_save.
    private func createHighRiskSnapshot(bytes: Data) throws {
        guard let vault = backupVaultID() else { throw BackupFailure.failed }
        let vaultBytes = Array(vault.utf8)
        let limit = UInt32(preferences.backupLimit)
        let now = UInt64(Date().timeIntervalSince1970)
        var name = [UInt8](repeating: 0, count: 256)
        var length = 0
        do {
            let status = try NativeBackupDirectory.withSelectedDirectory { access, capability in
                try access.withDirectory(capability) { lease in
                    try withLocalDirectoryScope(lease) { scope in
                        vaultBytes.withUnsafeBufferPointer { identity in
                            bytes.withUnsafeBytes { payload in
                                kl_backup_scope_create(scope, identity.baseAddress, identity.count,
                                    limit, now, 1,
                                    payload.bindMemory(to: UInt8.self).baseAddress, payload.count,
                                    &name, name.count, &length)
                            }
                        }
                    }
                }
            }
            guard status == KL_OK, length > 0, length <= name.count else { throw BackupFailure.failed }
        } catch {
            // A backup-only publication can be uncertain without any original
            // vault mutation. Preserve the existing protection-failure result.
            throw BackupFailure.failed
        }
    }

    private func createHighRiskBackup() throws {
        guard let access, let readCapability else { throw BackupFailure.failed }
        let current = try access.read(readCapability).bytes
        try createHighRiskSnapshot(bytes: current)
    }

    private func backupVerifyJSON(name: String, password: String) throws -> String {
        guard let vault = backupVaultID() else { throw BackupFailure.failed }
        let vaultBytes = Array(vault.utf8)
        let nameBytes = Array(name.utf8)
        var passwordData = Data(password.utf8)
        defer { passwordData.resetBytes(in: 0..<passwordData.count) }
        let outcome: Result<String, Error> = try NativeBackupDirectory.withSelectedDirectory { access, capability in
            try access.withDirectory(capability) { lease in
                try withLocalDirectoryScope(lease) { scope in
                    Result {
                        try self.json(capacity: 2048) { out, capacity, length in
                            vaultBytes.withUnsafeBufferPointer { identity in
                                nameBytes.withUnsafeBufferPointer { entry in
                                    passwordData.withUnsafeBytes { secret in
                                        kl_backup_scope_verify(scope, identity.baseAddress, identity.count,
                                            UInt32(preferences.backupLimit), entry.baseAddress, entry.count,
                                            secret.bindMemory(to: UInt8.self).baseAddress,
                                            secret.count, out, capacity, length)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        // Keep Rust business errors out of the directory coordinator's error
        // conversion; platform grant failures still throw while scopes unwind.
        return try outcome.get()
    }

    private func backupListJSON() throws -> String {
        guard let vault = backupVaultID() else { return "[]" }
        let vaultBytes = Array(vault.utf8)
        let outcome: Result<String, Error> = try NativeBackupDirectory.withSelectedDirectory { access, capability in
            try access.withDirectory(capability) { lease in
                try withLocalDirectoryScope(lease) { scope in
                    Result {
                        try self.json(capacity: 64 * 1024) { out, capacity, length in
                            vaultBytes.withUnsafeBufferPointer { identity in
                                kl_backup_scope_list(scope, identity.baseAddress, identity.count,
                                    UInt32(preferences.backupLimit), out, capacity, length)
                            }
                        }
                    }
                }
            }
        }
        return try outcome.get()
    }

    private var favoritesKey: String? {
        guard let sourceID else { return nil }
        return "KeepluneFavorites.v1." + sourceID.map { String(format: "%02x", $0) }.joined()
    }

    private func favoriteIDs() -> [String] {
        guard let key = favoritesKey,
              let values = UserDefaults.standard.array(forKey: key) as? [String] else { return [] }
        return values.filter { !$0.isEmpty && $0.utf8.count <= 64 }.prefix(4096).map { $0 }
    }

    private func toggleFavorite(_ id: String) throws -> [String] {
        guard let key = favoritesKey else { throw FileAccessFailure.revoked }
        guard !id.isEmpty, id.utf8.count <= 64 else { throw FileAccessFailure.invalidGrant }
        var values = favoriteIDs()
        if let index = values.firstIndex(of: id) {
            values.remove(at: index)
        } else {
            guard values.count < 4096 else { throw FileAccessFailure.resourceLimit }
            values.append(id)
        }
        UserDefaults.standard.set(values, forKey: key)
        return values
    }

    private func setFavorites(_ ids: [String], favorited: Bool) throws -> [String] {
        guard let key = favoritesKey else { throw FileAccessFailure.revoked }
        guard !ids.isEmpty, ids.count <= 100,
              Set(ids).count == ids.count,
              ids.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 64 }) else {
            throw FileAccessFailure.invalidGrant
        }
        var values = favoriteIDs()
        if favorited {
            let known = Set(values)
            let additions = ids.filter { !known.contains($0) }
            guard values.count + additions.count <= 4096 else {
                throw FileAccessFailure.resourceLimit
            }
            values.append(contentsOf: additions)
        } else {
            let removed = Set(ids)
            values.removeAll { removed.contains($0) }
        }
        UserDefaults.standard.set(values, forKey: key)
        return values
    }

    private var recentEntriesKey: String? {
        guard let sourceID else { return nil }
        return "KeepluneRecentEntries.v1." + sourceID.map { String(format: "%02x", $0) }.joined()
    }

    private func recentEntryIDs() -> [String] {
        guard let key = recentEntriesKey,
              let values = UserDefaults.standard.array(forKey: key) as? [String] else { return [] }
        return values.filter { !$0.isEmpty && $0.utf8.count <= 64 }.prefix(50).map { $0 }
    }

    private func recordRecentEntry(_ id: String) throws -> [String] {
        guard let key = recentEntriesKey else { throw FileAccessFailure.revoked }
        guard !id.isEmpty, id.utf8.count <= 64 else { throw FileAccessFailure.invalidGrant }
        var values = recentEntryIDs()
        values.removeAll { $0 == id }
        values.insert(id, at: 0)
        values = Array(values.prefix(50))
        UserDefaults.standard.set(values, forKey: key)
        return values
    }


    private func systemLock() { sessionLock(); channel?.invokeMethod("locked", arguments: nil) }

    private func failure(_ error: Error) -> FlutterError {
        if error is BackupFailure {
            return FlutterError(code: "backup", message: "无法创建安全备份，操作已取消。请检查备份位置的权限和磁盘空间后重试", details: nil)
        }
        if let error = error as? NativeFieldInputFailure {
            let message: String
            switch error {
            case .nameTooLong: message = "字段名称太长，请缩短名称后重试"
            case .valueTooLong: message = "字段内容太长，请精简后再应用。输入内容已保留，没有被截断。"
            case .invalidInput: message = "无法识别字段内容，请重新打开编辑器后重试"
            case .displayTooLarge: message = "此字段超出当前显示大小限制，内容没有被截断。请使用其他客户端查看或精简后重试。"
            }
            return FlutterError(code: "field_limit", message: message, details: nil)
        }
        if let error = error as? NativeWebsiteFailure {
            let message: String
            switch error {
            case .invalidAddress: message = "请先填写完整有效的 http:// 或 https:// 网址"
            case .unsupportedScheme: message = "仅支持打开 http:// 或 https:// 网址"
            case .credentials: message = "网址不能包含用户名或密码，请使用条目的登录字段"
            case .tooLong: message = "网址内容超出当前处理限制，请缩短网址或稍后重试"
            case .stale: message = "密码库已锁定或条目已改变，请重新打开条目"
            case .launchFailed: message = "无法打开网址，请检查默认浏览器设置后重试"
            }
            return FlutterError(code: "website", message: message, details: nil)
        }
        if error is CredentialKeyfileFailure { return FlutterError(code: "keyfile", message: "密钥文件不能使用当前密码库或应用使用的备份、临时文件。请选择其他文件。", details: nil) }
        if let e = error as? NativeCoreFailure {
            let messages: [UInt32: String] = [1: "参数无效", 2: "数据库已关闭，请重新打开", 3: "数据库已锁定",
                4: "操作已失效，请重试", 5: "无法用该主密码解锁。请确认主密码和密码库文件；当前版本不支持密钥文件或复合凭据。", 6: "数据库损坏或格式无效",
                7: "暂不支持此数据库格式", 9: "数据库超过当前资源限制", 10: "文件状态已改变，请重新打开",
                11: "未找到数据库", 12: "密钥文件无效",
                13: "无法写入文件，请检查存储空间与权限", 14: "发现未完成的文件操作，请重新打开并恢复",
                15: "文件可能已更新，请重新授权并检查保存结果"]
            return FlutterError(code: "core_\(e.status)", message: messages[e.status] ?? "无法完成操作", details: nil)
        }
        if let e = error as? FileAccessFailure {
            let message: String
            switch e {
            case .permissionDenied: message = "文件权限不足，请重新选择文件或重新授权目录"
            case .staleBookmark: message = "文件授权已过期，请重新选择"
            case .resourceLimit: message = "文件超过当前资源限制"
            case .conflict: message = "文件读取期间发生变化，请重新打开"
            case .revoked: message = "文件授权已撤销，请重新授权"
            case .invalidGrant: message = "请重新选择密码库文件或其所在文件夹"
            default: message = "无法访问所选文件，请重新选择"
            }
            return FlutterError(code: "file_access", message: message, details: nil)
        }
        return FlutterError(code: "unavailable", message: "无法完成操作", details: nil)
    }

    private func reset() {
        generation += 1
        clipboardContext = UUID().uuidString
        revokeInputs()
        channel?.invokeMethod("clipboardContextChanged", arguments: nil)
        interfaceBlocked = false
        draftSaveAvailable = false
        clearHistoryPresentation()
        detachedRecoveryName = nil; recoveryListing = [:]
        editableToken = nil; activeSession = nil
        displayVaultName = nil
        pendingRecoveryCopy?.cancel(); pendingRecoveryCopy = nil
        savingAs?.cancel(); savingAs = nil; savingAsIsBackup = false
        saveAsLocation?.access.shutdown(); saveAsLocation = nil; savedCopyBookmark = nil
        attachmentRead?.shutdown(); attachmentRead = nil
        attachmentExportAccess?.shutdown(); attachmentExportAccess = nil
        for (_, staged) in stagedAttachments { var data = staged.data; data.resetBytes(in: 0..<data.count) }
        stagedAttachments.removeAll()
        creatingRequest?.cancel(); creatingRequest = nil
        creationKeyfile?.access.shutdown(); creationKeyfile = nil
        creationLocation?.access.shutdown(); creationLocation = nil
        clearClipboard()
        keyfile?.access.shutdown(); keyfile = nil
        access?.shutdown(); access = nil; binding = nil
        writeAccess?.shutdown(); writeAccess = nil; writeCapability = nil
        workspace?.recoveryAccess.shutdown(); workspace = nil; sourceID = nil
        vaultURL = nil; readCapability = nil; readBookmark = nil; local = nil; discardChoice = nil; selectionID = nil
        _ = kl_host_lock_all(host)
    }

    // Locking hides the session but keeps the selected source, read bookmark,
    // keyfile capability and write authorization available for a same-file
    // unlock. Closing the library uses reset() instead.
    private func sessionLock() {
        generation += 1
        clipboardContext = UUID().uuidString
        revokeInputs()
        channel?.invokeMethod("clipboardContextChanged", arguments: nil)
        interfaceBlocked = false
        draftSaveAvailable = false
        clearHistoryPresentation()
        detachedRecoveryName = nil; recoveryListing = [:]
        editableToken = nil; activeSession = nil
        displayVaultName = nil
        pendingRecoveryCopy?.cancel(); pendingRecoveryCopy = nil
        savingAs?.cancel(); savingAs = nil; savingAsIsBackup = false
        saveAsLocation?.access.shutdown(); saveAsLocation = nil; savedCopyBookmark = nil
        attachmentRead?.shutdown(); attachmentRead = nil
        attachmentExportAccess?.shutdown(); attachmentExportAccess = nil
        for (_, staged) in stagedAttachments { var data = staged.data; data.resetBytes(in: 0..<data.count) }
        stagedAttachments.removeAll()
        creatingRequest?.cancel(); creatingRequest = nil
        creationKeyfile?.access.shutdown(); creationKeyfile = nil
        creationLocation?.access.shutdown(); creationLocation = nil
        clearClipboard()
        local = nil; discardChoice = nil
        _ = kl_host_lock_sessions(host)
    }

    private enum DeferredResult { case pending }
    private func work(_ result: @escaping FlutterResult, publish: ((Any) throws -> Any)? = nil, _ action: @escaping () throws -> Any) {
        guard pending < 4 else { result(FlutterError(code: "busy", message: "请等待当前操作完成", details: nil)); return }
        pending += 1
        let started = generation
        queue.async {
            let value: Result<Any, Error>
            do { value = .success(try action()) } catch { value = .failure(error) }
            DispatchQueue.main.async {
                self.pending -= 1
                guard started == self.generation else {
                    result(FlutterError(code: "cancelled", message: "操作已取消", details: nil)); return
                }
                switch value {
                case .success(let payload):
                    do {
                        let value = try publish?(payload) ?? payload
                        if !(value is DeferredResult) { result(value) }
                    } catch { result(self.failure(error)) }
                case .failure(let error): result(self.failure(error))
                }
            }
        }
    }

    private func json(capacity: Int = 2 * 1024 * 1024, _ query: (UnsafeMutablePointer<UInt8>?, Int, UnsafeMutablePointer<Int>?) -> UInt32) throws -> String {
        // All lifecycle responses and pages are bounded. No decoding/logging here.
        var bytes = [UInt8](repeating: 0, count: capacity)
        defer { _ = bytes.withUnsafeMutableBytes { $0.initializeMemory(as: UInt8.self, repeating: 0) } }
        var length = 0
        let code = bytes.withUnsafeMutableBufferPointer { query($0.baseAddress, $0.count, &length) }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        return String(decoding: bytes.prefix(length), as: UTF8.self)
    }
    private func unlockPayload(_ token: KlSessionToken, editable: Bool, local: NativeLocalWriteBinding?) -> UnlockPayload {
        let encoded = try? json(capacity: 32768) { kl_session_vault_name(host, token, $0, $1, $2) }
        let name = encoded.flatMap { try? JSONDecoder().decode(String?.self, from: Data($0.utf8)) } ?? nil
        return UnlockPayload(token: token, editable: editable, local: local, vaultName: name)
    }

    private func select(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard args["selection"] as? String == selectionID else { result(FlutterError(code: "stale", message: "操作已失效，请重试", details: nil)); return }
        do {
            let started = generation
            let panel = NSOpenPanel()
            panel.title = "打开密码库"
            panel.message = "选择 KDBX 密码库。"
            panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
            guard panel.runModal() == .OK, let url = panel.url else { result(nil); return }
            guard started == generation else { throw FileAccessFailure.revoked }
            let bookmark = try SecurityScopedBookmarks.bookmarkForReadSelection(url)
            openLocation(url: url, bookmark: bookmark, result: result)
        } catch { result(failure(error)) }
    }

    private func openLocation(url: URL, bookmark: Data, expectedSource: Data? = nil, selectedWrites: NewLocation? = nil, result: @escaping FlutterResult) {
        do {
            reset()
            let selection = UUID().uuidString; selectionID = selection
            channel?.invokeMethod("sourceChanging", arguments: selection)
            let fileAccess = NativeFileAccess(backend: SecurityScopedBookmarks())
            let capability = try fileAccess.openBookmark(bookmark)
            let source = try NativeReadSourceBinding(host: host, access: fileAccess, capability: capability)
            access = fileAccess; binding = source; readCapability = capability
            vaultURL = url; readBookmark = bookmark; writeAccess = selectedWrites?.access ?? NativeWriteDirectoryAccess()
            writeCapability = selectedWrites?.capability
            work(result, publish: { payload in
                guard let value = payload as? OpenPayload else { throw FileAccessFailure.unavailable }
                self.workspace = value.workspace; self.sourceID = value.id
                var opened: [String: Any] = ["name": url.lastPathComponent, "recovery": value.recovery, "selection": selection]
                if let notice = value.readOnlyNotice { opened["readOnlyNotice"] = notice }
                return opened
            }) {
                _ = try source.refresh()
                // File errors stay file errors. Only app-private metadata may
                // degrade an explicit selection to the ordinary reader.
                let observed = try fileAccess.read(capability).bytes
                do {
                    let workspace = try NativeRecoveryWorkspace.openForCurrentApplication()
                    let id = try workspace.sourceIdentity(forVaultAt: url)
                    if let expectedSource, expectedSource != id { throw FileAccessFailure.conflict }
                    let previous = try workspace.location(sourceID: id)
                    try workspace.rememberSelection(.init(sourceID: id, filename: url.lastPathComponent, readBookmark: bookmark,
                        writeDirectoryBookmark: selectedWrites?.bookmark.storedData() ?? previous?.location.writeDirectoryBookmark, lastOpened: Date()), replacing: previous?.version)
                    let observation = try NativeLocalWriteBinding.inspectRecovery(sourceID: id, observed: observed,
                        access: workspace.recoveryAccess, capability: workspace.recovery)
                    return OpenPayload(workspace: workspace, id: id, recovery: observation.disposition)
                } catch {
                    // A recent-item identity check must never be bypassed.
                    if expectedSource != nil { throw error }
                    return OpenPayload(workspace: nil, id: nil, recovery: 0)
                }
            }
        } catch { result(failure(error)) }
    }

    private func editingState(_ state: KlLocalState) -> [String: Any] {
        ["dirty": state.revision != state.saved_revision || state.phase == 7, "authorized": state.phase < 5, "needsRecovery": state.phase >= 5, "revision": state.revision]
    }
    var representedVaultName: String? {
        guard activeSession != nil else { return nil }
        if let name = displayVaultName, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return name
        }
        let fallback = vaultURL?.deletingPathExtension().lastPathComponent ?? ""
        return fallback.isEmpty ? "密码库" : fallback
    }
    var canSaveWorkspace: Bool { draftSaveAvailable && canSaveAs }
    var canUseCommands: Bool { !interfaceBlocked }
    var canSearch: Bool {
        guard let token = activeSession else { return false }
        return attachmentSessionIsCurrent(token.handle, token.epoch)
    }
    var canSaveAs: Bool {
        guard let token = editableToken else { return false }
        return attachmentSessionIsCurrent(token.handle, token.epoch)
    }
    var hasDirtyEdits: Bool {
        guard let state = try? local?.state() else { return false }
        return state.revision != state.saved_revision || state.phase == 7
    }
    func requestEditingCommand(_ name: String) {
        channel?.invokeMethod("editingCommand", arguments: ["action": name, "context": clipboardContext])
    }
    private func clearHistoryPresentation() {
        historyUndoAvailable = false; historyRedoAvailable = false
        historyUndoTitle = "撤销"; historyRedoTitle = "重做"
        historyMenuContext = "blocked"
    }
    func historyMenuEnabled(redo: Bool) -> Bool {
        historyMenuContext != "blocked" && (redo ? historyRedoAvailable : historyUndoAvailable)
    }
    func historyMenuTitle(redo: Bool) -> String { redo ? historyRedoTitle : historyUndoTitle }
    func requestHistoryCommand(redo: Bool) {
        guard historyMenuEnabled(redo: redo) else { return }
        var stamp: [String: Any] = ["selection": NSNull(), "handle": NSNull(), "epoch": NSNull()]
        if let selectionID { stamp["selection"] = selectionID }
        if let activeSession { stamp["handle"] = activeSession.handle; stamp["epoch"] = activeSession.epoch }
        channel?.invokeMethod(redo ? "redoRequested" : "undoRequested", arguments: stamp)
    }
    func requestAction(_ name: String) { channel?.invokeMethod(name, arguments: nil) }
    func lockNow() { systemLock() }
    func requestClose(_ completion: @escaping (Bool) -> Void) {
        guard !closePending else { completion(false); return }
        if local == nil { reset(); completion(true); return }
        closePending = true
        channel?.invokeMethod("requestClose", arguments: nil) { value in
            self.closePending = false
            let allowed = value as? Bool == true
            if allowed { self.reset() }
            completion(allowed)
        }
    }
    private func authorizeEditing(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard args["selection"] as? String == selectionID else { result(FlutterError(code: "stale", message: "密码库已切换，请重试", details: nil)); return }
        guard let url = vaultURL, let workspace, let sourceID, let readBookmark, let writes = writeAccess else {
            result(FlutterError(code: "closed", message: "请重新打开密码库", details: nil)); return
        }
        if let local {
            guard let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
                  local.acceptsSession(handle: handle, epoch: epoch) else {
                result(FlutterError(code: "stale", message: "操作已失效，请重新解锁密码库", details: nil)); return
            }
        }
        let started = generation
        let panel = NSOpenPanel()
        panel.title = "允许保存密码库"
        panel.message = "选择密码库所在文件夹，以便安全保存文件并保留备份。"
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.directoryURL = url.deletingLastPathComponent()
        guard panel.runModal() == .OK, let selected = panel.url else { result(false); return }
        do {
            guard started == generation, selected.standardizedFileURL == url.deletingLastPathComponent().standardizedFileURL else {
                throw FileAccessFailure.invalidGrant
            }
            let bookmark = try DirectoryWriteBookmark.forSelectedDirectory(selected)
            let capability = try writes.openBookmark(bookmark), previousBinding = local
            let handle = args["handle"] as? UInt64, epoch = args["epoch"] as? UInt64
            work(result, publish: { payload in
                let old = self.writeCapability
                self.writeCapability = capability
                if let old, old != capability { writes.revoke(old) }
                if let local = payload as? NativeLocalWriteBinding { self.local = local }
                return true
            }) {
                do {
                let previous = try workspace.location(sourceID: sourceID)
                try workspace.rememberSelection(.init(sourceID: sourceID, filename: url.lastPathComponent,
                    readBookmark: readBookmark, writeDirectoryBookmark: bookmark.storedData(), lastOpened: Date()), replacing: previous?.version)
                if let previousBinding {
                    return try previousBinding.reauthorized(vaultAccess: writes, vault: capability,
                        recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
                }
                if let handle, let epoch {
                    return try NativeLocalWriteBinding(host: self.host, token: KlSessionToken(handle: handle, epoch: epoch), name: url.lastPathComponent,
                        sourceID: sourceID, vaultAccess: writes, vault: capability, recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
                }
                return true
                } catch { writes.revoke(capability); throw error }
            }
        } catch { result(failure(error)) }
    }

    private func activateCreated(_ location: NewLocation, bookmark: Data, _ result: @escaping FlutterResult) {
        // All file work succeeded under the complete writer accessor. Switch
        // sources only now; old queued projections are canceled by generation.
        let chosenKey = creationKeyfile
        creationKeyfile = nil; creationLocation = nil; creatingRequest = nil
        reset()
        creationKeyfile = nil
        if let chosenKey { keyfile = (chosenKey.access, chosenKey.capability) }
        let selection = UUID().uuidString; selectionID = selection
        channel?.invokeMethod("sourceChanging", arguments: selection)
        do {
            let reads = NativeFileAccess()
            let grant = try reads.openBookmark(bookmark)
            let source = try NativeReadSourceBinding(host: host, access: reads, capability: grant)
            access = reads; binding = source; readCapability = grant; readBookmark = bookmark
            vaultURL = location.url; writeAccess = location.access; writeCapability = location.capability
            work(result, publish: { payload in
                guard let payload = payload as? OpenPayload else { throw FileAccessFailure.unavailable }
                self.workspace = payload.workspace; self.sourceID = payload.id
                return ["name": location.url.lastPathComponent, "selection": selection, "recovery": payload.recovery,
                        "keyfile": chosenKey?.name ?? ""]
            }) {
                _ = try source.refresh()
                let workspace = try NativeRecoveryWorkspace.openForCurrentApplication()
                let identity = try workspace.sourceIdentity(forVaultAt: location.url)
                let previous = try workspace.location(sourceID: identity)
                try workspace.rememberSelection(.init(sourceID: identity, filename: location.url.lastPathComponent,
                    readBookmark: bookmark, writeDirectoryBookmark: location.bookmark.storedData(), lastOpened: Date()), replacing: previous?.version)
                return OpenPayload(workspace: workspace, id: identity, recovery: 0)
            }
        } catch { result(FlutterError(code: "created_not_opened", message: "密码库已创建，请使用“打开密码库”重新打开它", details: nil)) }
    }
    private func createVault(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard args["selection"] as? String == selectionID, let title = args["name"] as? String else {
            result(FlutterError(code: "stale", message: "当前窗口已改变，请重试", details: nil)); return
        }
        let started = generation
        let panel = NSSavePanel(); panel.title = "新建密码库"; panel.message = "创建新的密码库文件。现有文件不会被覆盖。"
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = String(title.prefix(80)).replacingOccurrences(of: "/", with: "-") + ".kdbx"
        guard panel.runModal() == .OK, let url = panel.url else { result(nil); return }
        guard started == generation else { result(failure(FileAccessFailure.revoked)); return }
        let directory = NSOpenPanel(); directory.title = "允许保存密码库"
        directory.message = "选择新密码库所在文件夹，以便安全创建文件和保存备份。"
        directory.canChooseFiles = false; directory.canChooseDirectories = true; directory.allowsMultipleSelection = false
        directory.directoryURL = url.deletingLastPathComponent()
        guard directory.runModal() == .OK, let selected = directory.url else { result(nil); return }
        do {
            guard started == generation, selected.standardizedFileURL == url.deletingLastPathComponent().standardizedFileURL else { throw FileAccessFailure.invalidGrant }
            let writes = NativeWriteDirectoryAccess(), bookmark = try DirectoryWriteBookmark.forSelectedDirectory(selected)
            let grant = try writes.openBookmark(bookmark)
            let location = NewLocation(url: url, access: writes, capability: grant, bookmark: bookmark)
            creationLocation?.access.shutdown(); creationLocation = location
            let request = try NativeNewVaultRequest(host: host)
            creatingRequest = request
            if args["useKeyfile"] as? Bool != true { creationKeyfile?.access.shutdown(); creationKeyfile = nil }
            let chosenKey = args["useKeyfile"] as? Bool == true ? creationKeyfile : nil
            if args["useKeyfile"] as? Bool == true && chosenKey == nil { throw FileAccessFailure.invalidGrant }
            if let chosenKey, !NativeCredentialKeyfilePolicy.isSafeLocation(keyfile: chosenKey.url, vault: url) { throw CredentialKeyfileFailure.managedFile }
            let completion: FlutterResult = { value in
                if let bookmark = value as? Data { self.activateCreated(location, bookmark: bookmark, result) }
                else { result(value) }
            }
            work(completion) {
                var secret = (args["password"] as? String).map { Data($0.utf8) }
                var key: Data?
                defer { if secret != nil { secret!.resetBytes(in: 0..<secret!.count) }; if key != nil { key!.resetBytes(in: 0..<key!.count) } }
                if let chosenKey { key = try chosenKey.access.read(chosenKey.capability).bytes }
                try request.create(name: url.lastPathComponent, title: title, password: secret, keyfile: key, access: writes, capability: grant)
                return try writes.withDirectory(grant) { lease in try lease.withDescriptor { _ in
                    try SecurityScopedBookmarks.bookmarkForReadSelection(url)
                } }
            }
        } catch { result(failure(error)) }
    }
    private func recoverCreation(_ result: @escaping FlutterResult) {
        guard let previous = creationLocation else { result(FlutterError(code: "closed", message: "请重新选择要检查的密码库", details: nil)); return }
        let started = generation
        let panel = NSOpenPanel(); panel.title = "检查创建结果"; panel.message = "重新选择所创建密码库的文件夹，检查并恢复文件。"
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.allowsMultipleSelection = false
        panel.directoryURL = previous.url.deletingLastPathComponent()
        guard panel.runModal() == .OK, let directory = panel.url else { result(nil); return }
        do {
            guard started == generation, directory.standardizedFileURL == previous.url.deletingLastPathComponent().standardizedFileURL else { throw FileAccessFailure.invalidGrant }
            let writes = NativeWriteDirectoryAccess(), bookmark = try DirectoryWriteBookmark.forSelectedDirectory(directory)
            let capability = try writes.openBookmark(bookmark)
            let location = NewLocation(url: previous.url, access: writes, capability: capability, bookmark: bookmark)
            previous.access.shutdown(); creationLocation = location
            let completion: FlutterResult = { value in
                if let bookmark = value as? Data { self.activateCreated(location, bookmark: bookmark, result) } else { result(value) }
            }
            work(completion) {
                let name = Array(location.url.lastPathComponent.utf8)
                let code = try writes.withDirectory(capability) { lease in try withLocalDirectoryScope(lease) { scope in
                    name.withUnsafeBufferPointer { kl_local_file_recover(scope, $0.baseAddress, $0.count) }
                } }
                guard code == KL_OK else { throw NativeCoreFailure(status: code) }
                return try writes.withDirectory(capability) { lease in try lease.withDescriptor { _ in
                    guard FileManager.default.fileExists(atPath: location.url.path) else { throw FileAccessFailure.notFound }
                    return try SecurityScopedBookmarks.bookmarkForReadSelection(location.url)
                } }
            }
        } catch { result(failure(error)) }
    }

    private func chooseSaveAsLocation(backup: Bool = false) throws -> NewLocation? {
        guard let filename = vaultURL?.lastPathComponent ?? detachedRecoveryName else { throw FileAccessFailure.invalidGrant }
        let started = generation
        let panel = NSSavePanel(); panel.title = backup ? "手动备份密码库" : "密码库另存为"; panel.canCreateDirectories = true
        panel.message = "保存当前内容到新文件。原文件保持不变，现有文件不会被覆盖。"
        panel.nameFieldStringValue = (filename as NSString).deletingPathExtension + (backup ? " 备份.kdbx" : " 副本.kdbx")
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        guard started == generation else { throw FileAccessFailure.revoked }
        let directory = NSOpenPanel(); directory.title = "允许保存密码库"
        directory.message = "选择新密码库所在文件夹，以便安全保存文件和备份。"
        directory.canChooseFiles = false; directory.canChooseDirectories = true; directory.allowsMultipleSelection = false
        directory.directoryURL = url.deletingLastPathComponent()
        guard directory.runModal() == .OK, let selected = directory.url else { return nil }
        guard started == generation, selected.standardizedFileURL == url.deletingLastPathComponent().standardizedFileURL else { throw FileAccessFailure.invalidGrant }
        let writes = NativeWriteDirectoryAccess(), bookmark = try DirectoryWriteBookmark.forSelectedDirectory(selected)
        let grant = try writes.openBookmark(bookmark)
        return NewLocation(url: url, access: writes, capability: grant, bookmark: bookmark)
    }
    private func prepareRecoveryCopy(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard args["selection"] as? String == selectionID, let choice = discardChoice,
              args["ticket"] as? String == choice.ticket, let workspace,
              (binding != nil || detachedRecoveryName != nil), local == nil, savingAs == nil, pendingRecoveryCopy == nil else {
            result(FlutterError(code: "stale", message: "恢复选择已失效，请重新打开密码库", details: nil)); return
        }
        let chosenKey = keyfile, source = binding?.source
        work(result, publish: { payload in
            guard let request = payload as? NativeRecoverySaveAsRequest else { throw FileAccessFailure.unavailable }
            self.pendingRecoveryCopy = request
            return true
        }) {
            var password = (args["password"] as? String).map { Data($0.utf8) }
            var key: Data?
            defer {
                let passwordSize = password?.count ?? 0, keySize = key?.count ?? 0
                password?.resetBytes(in: 0..<passwordSize); key?.resetBytes(in: 0..<keySize)
            }
            if let chosenKey { key = try chosenKey.access.read(chosenKey.capability).bytes }
            return try NativeRecoverySaveAsRequest.prepare(host: self.host, source: source, observation: choice.observation,
                password: password, keyfile: key, recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
        }
    }
    private func saveRecoveryCopy(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard args["selection"] as? String == selectionID, let request = pendingRecoveryCopy, savingAs == nil else {
            result(FlutterError(code: "stale", message: "恢复操作已结束，请重新验证解锁凭据", details: nil)); return
        }
        do {
            guard let location = try chooseSaveAsLocation() else {
                request.cancel(); pendingRecoveryCopy = nil; result(nil); return
            }
            saveAsLocation = location
            let completion: FlutterResult = { value in
                if value is FlutterError {
                    request.cancel()
                    if self.pendingRecoveryCopy === request { self.pendingRecoveryCopy = nil }
                    if self.saveAsLocation?.access === location.access { self.saveAsLocation = nil }
                    location.access.shutdown()
                }
                result(value)
            }
            work(completion, publish: { payload in
                guard let binding = payload as? NativeSaveAsBinding else { throw FileAccessFailure.unavailable }
                self.savingAs = binding; self.pendingRecoveryCopy = nil
                self.completeSaveAs(binding, location: location, result)
                return DeferredResult.pending
            }) { try request.destination(access: location.access, capability: location.capability, name: location.url.lastPathComponent) }
        } catch {
            request.cancel(); if pendingRecoveryCopy === request { pendingRecoveryCopy = nil }
            saveAsLocation?.access.shutdown(); saveAsLocation = nil; result(failure(error))
        }
    }

    private func saveAs(_ args: [String: Any], _ result: @escaping FlutterResult, backup: Bool = false) {
        guard args["selection"] as? String == selectionID, savingAs == nil,
              let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
              attachmentSessionIsCurrent(handle, epoch), vaultURL != nil, pendingRecoveryCopy == nil else {
            result(FlutterError(code: "stale", message: "请先解锁密码库，或完成当前另存操作", details: nil)); return
        }
        do {
            if backup && hasDirtyEdits {
                result(FlutterError(code: "dirty", message: "请先保存或放弃当前修改，再创建备份", details: nil)); return
            }
            guard let location = try chooseSaveAsLocation(backup: backup) else { result(nil); return }
            if backup && hasDirtyEdits { location.access.shutdown(); throw NativeCoreFailure(status: UInt32(KL_CONFLICT)) }
            savingAsIsBackup = backup
            let writes = location.access, grant = location.capability
            saveAsLocation = location
            let prepared: FlutterResult = { payload in
                if payload is FlutterError, self.savingAs == nil {
                    self.savingAsIsBackup = false
                    if self.saveAsLocation?.access === writes { self.saveAsLocation = nil }
                    writes.shutdown()
                }
                result(payload)
            }
            work(prepared, publish: { payload in
                guard let request = payload as? NativeSaveAsBinding else { throw FileAccessFailure.unavailable }
                self.savingAs = request
                self.completeSaveAs(request, location: location, result)
                return DeferredResult.pending
            }) {
                var revision: UInt64 = 0
                let code = kl_session_revision(self.host, KlSessionToken(handle: handle, epoch: epoch), &revision)
                guard code == KL_OK else { throw NativeCoreFailure(status: code) }
                return try NativeSaveAsBinding.prepare(host: self.host, token: KlSessionToken(handle: handle, epoch: epoch), revision: revision,
                    access: writes, capability: grant, name: location.url.lastPathComponent)
            }
        } catch { savingAsIsBackup = false; saveAsLocation?.access.shutdown(); saveAsLocation = nil; result(failure(error)) }
    }
    private func pendingSaveAsFailure(_ error: FlutterError) -> FlutterError {
        if savingAsIsBackup {
            return FlutterError(code: "save_as_pending", message: "备份结果尚未确认。请检查同一位置的文件；原密码库保持不变。", details: nil)
        }
        if savedCopyBookmark != nil {
            return FlutterError(code: "save_as_saved", message: "副本已保存，暂时无法完成切换。可以打开副本继续使用，原库的未保存修改仍会保留。", details: nil)
        }
        return FlutterError(code: "save_as_pending", message: "另存尚未完成。请检查同一位置的保存结果。\n" + (error.message ?? "请检查文件权限与可用空间。"), details: nil)
    }
    private func openSavedCopy(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard args["selection"] as? String == selectionID, savingAs != nil,
              let bookmark = savedCopyBookmark, let location = saveAsLocation else {
            result(FlutterError(code: "stale", message: "请使用“打开密码库”重新选择副本", details: nil)); return
        }
        savingAs = nil; savingAsIsBackup = false; saveAsLocation = nil; savedCopyBookmark = nil
        openLocation(url: location.url, bookmark: bookmark, selectedWrites: location, result: result)
    }
    private func completeSaveAs(_ request: NativeSaveAsBinding, location: NewLocation, _ result: @escaping FlutterResult) {
        if savingAsIsBackup {
            let completion: FlutterResult = { payload in
                if let error = payload as? FlutterError { result(self.pendingSaveAsFailure(error)) }
                else { result(payload) }
            }
            work(completion, publish: { _ in
                request.cancel()
                self.savingAs = nil; self.savingAsIsBackup = false
                self.saveAsLocation = nil; location.access.shutdown()
                return ["backedUp": true]
            }) {
                if try request.state() == 0 { try request.create() }
                guard try request.state() == 4 else { throw NativeCoreFailure(status: UInt32(KL_COMMIT_UNCERTAIN)) }
                return true
            }
            return
        }
        guard let workspace else { result(FlutterError(code: "closed", message: "请重新打开密码库", details: nil)); return }
        let completion: FlutterResult = { payload in
            if let bookmark = payload as? Data {
                self.savingAs = nil; self.savingAsIsBackup = false; self.saveAsLocation = nil; self.savedCopyBookmark = nil
                self.openLocation(url: location.url, bookmark: bookmark, selectedWrites: location) { value in
                    if var opened = value as? [String: Any] { opened["savedAs"] = true; result(opened) }
                    else if value is FlutterError { result(FlutterError(code: "saved_not_opened", message: "副本已写入，但未能打开。请检查所选文件，或使用“打开密码库”重新打开它。", details: nil)) }
                    else { result(value) }
                }
            } else if let error = payload as? FlutterError {
                result(self.pendingSaveAsFailure(error))
            } else { result(payload) }
        }
        work(completion, publish: { payload in
            guard let bookmark = payload as? Data else { throw FileAccessFailure.unavailable }
            self.savedCopyBookmark = bookmark
            self.channel?.invokeMethod("sessionRevoked", arguments: nil)
            self.work(completion) {
                try request.finish(recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
                return bookmark
            }
            return DeferredResult.pending
        }) {
            if try request.state() == 0 { try request.create() }
            guard try request.state() == 4 else { throw NativeCoreFailure(status: UInt32(KL_COMMIT_UNCERTAIN)) }
            let bookmark = try location.access.withDirectory(location.capability) { lease in try lease.withDescriptor { _ in
                try SecurityScopedBookmarks.bookmarkForReadSelection(location.url)
            } }
            return bookmark
        }
    }
    private func checkSaveAs(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard args["selection"] as? String == selectionID, let request = savingAs, let previous = saveAsLocation else {
            result(FlutterError(code: "stale", message: "另存操作已结束，请重新打开所保存的密码库", details: nil)); return
        }
        do {
            if try request.state() == 4 { completeSaveAs(request, location: previous, result); return }
            let started = generation, panel = NSOpenPanel()
            panel.title = savingAsIsBackup ? "检查备份结果" : "检查另存结果"; panel.message = "选择刚才保存的文件夹。已有文件不会被覆盖。"
            panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.allowsMultipleSelection = false
            panel.directoryURL = previous.url.deletingLastPathComponent()
            guard panel.runModal() == .OK, let directory = panel.url else { result(nil); return }
            guard started == generation, directory.standardizedFileURL == previous.url.deletingLastPathComponent().standardizedFileURL else { throw FileAccessFailure.invalidGrant }
            let writes = NativeWriteDirectoryAccess(), bookmark = try DirectoryWriteBookmark.forSelectedDirectory(directory)
            let grant = try writes.openBookmark(bookmark)
            let location = NewLocation(url: previous.url, access: writes, capability: grant, bookmark: bookmark)
            let checked: FlutterResult = { value in
                if let error = value as? FlutterError { result(self.pendingSaveAsFailure(error)) }
                else { result(value) }
            }
            work(checked, publish: { payload in
                guard let refreshed = payload as? NativeSaveAsBinding else { throw FileAccessFailure.unavailable }
                self.savingAs = refreshed; self.saveAsLocation = location
                previous.access.shutdown()
                self.completeSaveAs(refreshed, location: location, result)
                return DeferredResult.pending
            }) { try request.reauthorized(access: writes, capability: grant) }
        } catch { result(pendingSaveAsFailure(failure(error))) }
    }

    private func fieldJSON(_ token: KlSessionToken, _ args: [String: Any]) throws -> String {
        let id = Array((args["id"] as? String ?? "").utf8), field = Array((args["field"] as? String ?? "").utf8)
        do { return try id.withUnsafeBufferPointer { identity in try field.withUnsafeBufferPointer { name in
            try self.json { kl_entry_field(self.host, token, identity.baseAddress, identity.count, name.baseAddress, name.count, $0, $1, $2) }
        } } } catch let error as NativeCoreFailure where error.status == KL_RESOURCE_LIMIT {
            throw NativeFieldInputFailure.displayTooLarge
        }
    }

    private func totpJSON(_ token: KlSessionToken, id: String, unixSeconds: UInt64) throws -> String {
        let id = Array(id.utf8)
        return try id.withUnsafeBufferPointer { identity in
            try self.json(capacity: 1024) {
                kl_entry_totp(self.host, token, identity.baseAddress, identity.count,
                              unixSeconds, $0, $1, $2)
            }
        }
    }

    private func attachmentSessionIsCurrent(_ handle: UInt64, _ epoch: UInt64) -> Bool {
        var status = KlSessionStatus()
        return kl_session_status(host, handle, &status) == KL_OK && status.unlocked == 1 && status.epoch == epoch
    }
    private func stageAttachment(_ result: @escaping FlutterResult) {
        guard stagedAttachments.count < 1024 else {
            result(failure(FileAccessFailure.resourceLimit)); return
        }
        let started = generation
        let panel = NSOpenPanel()
        panel.title = "添加附件"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "选择要随本次编辑保存的文件。大附件会增加密码库体积和保存时间。"
        guard panel.runModal() == .OK, let url = panel.url else { result(nil); return }
        guard started == generation else { result(nil); return }
        let reads = NativeFileAccess()
        defer { reads.shutdown() }
        do {
            let grant = try reads.openBookmark(SecurityScopedBookmarks.bookmarkForReadSelection(url))
            var data = try reads.read(grant).bytes
            defer { data.resetBytes(in: 0..<data.count) }
            guard started == generation else { throw FileAccessFailure.revoked }
            // Share the platform snapshot envelope across all staged files;
            // Rust separately admits the resulting model/payload/work charges.
            let used = stagedAttachments.values.reduce(0) { $0 + $1.data.count }
            guard used <= NativeFileAccess.maxSnapshotBytes,
                  data.count <= NativeFileAccess.maxSnapshotBytes - used else { throw FileAccessFailure.resourceLimit }
            let token = UUID().uuidString
            stagedAttachments[token] = StagedAttachment(name: url.lastPathComponent, data: data)
            result(["token": token, "name": url.lastPathComponent, "bytes": data.count])
        } catch {
            result(failure(error))
        }
    }

    private func addAttachment(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard let local, let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
              local.acceptsSession(handle: handle, epoch: epoch), attachmentSessionIsCurrent(handle, epoch), let id = args["id"] as? String,
              let revision = args["revision"] as? UInt64, attachmentRead == nil else {
            result(FlutterError(code: "authorization", message: "请先授权编辑此密码库", details: nil)); return
        }
        let started = generation, panel = NSOpenPanel()
        panel.title = "添加附件"; panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        panel.message = "选择要保存在条目中的文件。大附件会增加密码库体积和保存时间。"
        guard panel.runModal() == .OK, let url = panel.url else { result(nil); return }
        do {
            guard started == generation else { throw FileAccessFailure.revoked }
            let reads = NativeFileAccess(), grant = try reads.openBookmark(SecurityScopedBookmarks.bookmarkForReadSelection(url))
            attachmentRead = reads
            let completion: FlutterResult = { payload in
                if self.attachmentRead === reads { self.attachmentRead = nil }
                if let error = payload as? FlutterError, error.code == "core_10" {
                    result(FlutterError(code: error.code, message: "条目已改变，或已有同名附件。请刷新列表并为新文件换名。", details: nil))
                } else if let error = payload as? FlutterError, error.code == "core_1" {
                    result(FlutterError(code: error.code, message: "附件名称无法使用，请缩短名称并避免特殊字符。", details: nil))
                } else { result(payload) }
            }
            work(completion) {
                defer { reads.shutdown() }
                var bytes = try reads.read(grant).bytes
                defer { bytes.resetBytes(in: 0..<bytes.count) }
                try local.addAttachment(entry: id, name: url.lastPathComponent, data: bytes, revision: revision)
                return self.editingState(try local.state())
            }
        } catch { attachmentRead?.shutdown(); attachmentRead = nil; result(failure(error)) }
    }
    private func exportAttachment(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
              let id = args["id"] as? String, let name = args["name"] as? String,
              let revision = args["revision"] as? UInt64, attachmentSessionIsCurrent(handle, epoch), attachmentExportAccess == nil else {
            result(FlutterError(code: "stale", message: "条目已改变，请刷新附件列表", details: nil)); return
        }
        let started = generation, panel = NSSavePanel()
        panel.title = "导出附件"; panel.message = "导出的附件不再受密码库加密保护。保存为新文件，现有文件不会被覆盖。"; panel.canCreateDirectories = true
        panel.nameFieldStringValue = String(name.prefix(255)).replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "\\", with: "_")
        guard panel.runModal() == .OK, let url = panel.url else { result(false); return }
        guard started == generation else { result(failure(FileAccessFailure.revoked)); return }
        let directory = NSOpenPanel(); directory.title = "允许导出附件"
        directory.message = "选择导出文件所在文件夹，允许Keeplune保存附件。"
        directory.canChooseFiles = false; directory.canChooseDirectories = true; directory.allowsMultipleSelection = false
        directory.directoryURL = url.deletingLastPathComponent()
        guard directory.runModal() == .OK, let selected = directory.url else { result(false); return }
        do {
            guard started == generation, selected.standardizedFileURL == url.deletingLastPathComponent().standardizedFileURL else { throw FileAccessFailure.invalidGrant }
            let writes = NativeWriteDirectoryAccess(), bookmark = try DirectoryWriteBookmark.forSelectedDirectory(selected)
            let grant = try writes.openBookmark(bookmark)
            attachmentExportAccess = writes
            let completion: FlutterResult = { payload in
                if self.attachmentExportAccess === writes { self.attachmentExportAccess = nil }
                if let error = payload as? FlutterError, error.code == "core_10" {
                    result(FlutterError(code: error.code, message: "目标文件已存在，或条目已改变。请使用新文件名；条目改变时刷新附件列表。", details: nil))
                } else if let error = payload as? FlutterError, error.code == "core_1" {
                    result(FlutterError(code: error.code, message: "无法使用此文件名，请缩短名称并避免路径字符。", details: nil))
                } else { result(payload) }
            }
            work(completion) {
                defer { writes.shutdown() }
                try NativeLocalWriteBinding.exportAttachment(host: self.host, token: KlSessionToken(handle: handle, epoch: epoch), entry: id,
                    name: name, revision: revision, access: writes, capability: grant, filename: url.lastPathComponent)
                return true
            }
        } catch { attachmentExportAccess?.shutdown(); attachmentExportAccess = nil; result(failure(error)) }
    }

    private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        guard host != 0, kl_abi_version() == 10 else { result(FlutterError(code: "unavailable", message: "无法启动，请重新打开应用", details: nil)); return }
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "systemAccent":
            let color = NSColor.controlAccentColor.usingColorSpace(.deviceRGB) ?? NSColor.systemBlue.usingColorSpace(.deviceRGB)!
            let red = Int((color.redComponent * 255).rounded())
            let green = Int((color.greenComponent * 255).rounded())
            let blue = Int((color.blueComponent * 255).rounded())
            result((255 << 24) | (red << 16) | (green << 8) | blue)
        case "interfaceState":
            guard args["selection"] as? String == selectionID, let blocked = args["blocked"] as? Bool else { result(false); return }
            interfaceBlocked = blocked
            draftSaveAvailable = args["draftSaveAvailable"] as? Bool ?? false
            clearHistoryPresentation()
            if args["handle"] as? UInt64 == activeSession?.handle,
               args["epoch"] as? UInt64 == activeSession?.epoch,
               let context = args["undoContext"] as? String,
               ["input", "draft", "vault"].contains(context),
               context == "input" || activeSession != nil {
                historyMenuContext = context
                historyUndoAvailable = args["undoAvailable"] as? Bool ?? false
                historyRedoAvailable = args["redoAvailable"] as? Bool ?? false
                // Localized action names only; never accept unbounded content.
                if let title = args["undoTitle"] as? String, !title.isEmpty,
                   title.utf8.count <= 96, !title.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
                    historyUndoTitle = title
                }
                if let title = args["redoTitle"] as? String, !title.isEmpty,
                   title.utf8.count <= 96, !title.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
                    historyRedoTitle = title
                }
            }
            result(true)
        case "pointerModifiers":
            result(["meta": lastEntryPointerModifiers.contains(.command),
                    "shift": lastEntryPointerModifiers.contains(.shift)])
        case "clipboardContext": result(clipboardContext)
        case "copyText":
            guard args["context"] as? String == clipboardContext, let text = args["text"] as? String else { result(false); return }
            if let token = activeSession, !attachmentSessionIsCurrent(token.handle, token.epoch) {
                systemLock(); result(false); return
            }
            do { try clipboard.write(text, seconds: preferences.clipboardSeconds); result(true) }
            catch { result(false) }
        case "navigationLocation", "rememberNavigation":
            guard let sourceID, let handle = args["handle"] as? UInt64,
                  let epoch = args["epoch"] as? UInt64,
                  let session = activeSession, session.handle == handle, session.epoch == epoch,
                  attachmentSessionIsCurrent(handle, epoch) else {
                result(FlutterError(code: "stale", message: "请重新解锁密码库", details: nil)); return
            }
            guard preferences.restoreNavigation else { result(nil); return }
            if call.method == "navigationLocation" {
                result(navigationStore.load(source: sourceID)?.transport)
            } else {
                guard let raw = args["location"] as? [String: Any],
                      let location = NativeNavigationLocation(transport: raw) else {
                    result(FlutterError(code: "invalid", message: "浏览位置无效", details: nil)); return
                }
                do { try navigationStore.save(location, source: sourceID); result(true) }
                catch { result(false) }
            }
        case "preferences": result(preferences.transport)
        case "showSettingsWindow":
            (NSApp.delegate as? AppDelegate)?.showPreferences(nil)
            result(true)
        case "setPreferences":
            guard let value = NativeAppPreferences(transport: args) else {
                result(FlutterError(code: "preferences", message: "设置无效，请重新选择", details: nil)); return
            }
            do {
                try updatePreferences(value)
                result(value.transport)
            } catch { result(FlutterError(code: "preferences", message: "无法保存设置，请重试", details: nil)) }
        case "open": select(args, result)
        case "lockedRecovery":
            guard args["selection"] as? String == selectionID, local == nil else {
                result(FlutterError(code: "stale", message: "密码库已切换，请重新打开文件", details: nil)); return
            }
            guard let workspace, let sourceID, let access, let readCapability else {
                result(0); return
            }
            work(result) {
                let observed = try access.read(readCapability).bytes
                return try NativeLocalWriteBinding.inspectRecovery(sourceID: sourceID, observed: observed,
                    access: workspace.recoveryAccess, capability: workspace.recovery).disposition
            }
        case "reload":
            guard args["selection"] as? String == selectionID, local == nil, let url = vaultURL, let bookmark = readBookmark else {
                result(FlutterError(code: "stale", message: "密码库已切换，请重新打开文件", details: nil)); return
            }
            if let writes = writeAccess, let grant = writeCapability {
                // An independent client may atomically replace the file. The
                // old file bookmark then names the retired object. Borrow only
                // the already selected directory authority for a fresh reader.
                work(result, publish: { payload in
                    guard let fresh = payload as? Data else { throw FileAccessFailure.unavailable }
                    self.openLocation(url: url, bookmark: fresh, result: result)
                    return DeferredResult.pending
                }) {
                    try writes.withDirectory(grant) { lease in try lease.withDescriptor { _ in
                        let currentURL = URL(fileURLWithPath: url.path)
                        let fresh = try SecurityScopedBookmarks.bookmarkForReadSelection(currentURL)
                        let resolved = try SecurityScopedBookmarks().resolve(fresh)
                        guard !resolved.stale, resolved.url.standardizedFileURL == url.standardizedFileURL else {
                            throw FileAccessFailure.staleBookmark
                        }
                        return fresh
                    } }
                }
            } else {
                openLocation(url: url, bookmark: bookmark, result: result)
            }
        case "recentEntries":
            result(self.recentEntryIDs())
        case "recordRecentEntry":
            guard let id = args["id"] as? String else {
                result(FlutterError(code: "invalid", message: "条目无效", details: nil)); return
            }
            work(result) { try self.recordRecentEntry(id) }
        case "favorites":
            result(self.favoriteIDs())
        case "toggleFavorite":
            guard let id = args["id"] as? String else {
                result(FlutterError(code: "invalid", message: "条目无效", details: nil)); return
            }
            work(result) { try self.toggleFavorite(id) }
        case "setFavorites":
            guard let ids = args["ids"] as? [String], let favorited = args["favorited"] as? Bool else {
                result(FlutterError(code: "invalid", message: "条目无效", details: nil)); return
            }
            do { result(try setFavorites(ids, favorited: favorited)) }
            catch { result(failure(error)) }
        case "backupList":
            work(result) { try self.backupListJSON() }
        case "backupVerify":
            guard let name = args["name"] as? String, !name.isEmpty,
                  let password = args["password"] as? String else {
                result(FlutterError(code: "invalid", message: "请输入备份密码", details: nil)); return
            }
            work(result) { try self.backupVerifyJSON(name: name, password: password) }
        case "backupRestore":
            guard let local, self.sourceID != nil, let vault = backupVaultID(),
                  let name = args["name"] as? String, !name.isEmpty,
                  let password = args["password"] as? String else {
                let message = self.sourceID == nil ? "密码库已关闭，请重新解锁" : "请输入备份密码"
                result(FlutterError(code: "invalid", message: message, details: nil)); return
            }
            guard let url = vaultURL else {
                result(FlutterError(code: "backup", message: "无法访问备份目录", details: nil)); return
            }
            let limit = UInt32(preferences.backupLimit)
            let finish: FlutterResult = { [weak self] value in
                if let error = value as? FlutterError, error.code == "core_15" {
                    self?.reset()
                    self?.channel?.invokeMethod("sessionRevoked", arguments: nil)
                }
                result(value)
            }
            work(finish, publish: { _ in
                // Rust has already replaced the file. A failure to reopen is
                // an uncertain completed operation, never an unchanged-file error.
                do {
                    let bookmark = try SecurityScopedBookmarks.bookmarkForReadSelection(url)
                    self.openLocation(url: url, bookmark: bookmark, result: { value in
                        if let error = value as? FlutterError, error.code != "cancelled" {
                            finish(FlutterError(code: "core_15", message: "文件可能已恢复，但无法重新打开。请重新打开密码库并核对内容。", details: nil))
                        } else { finish(value) }
                    })
                } catch {
                    finish(FlutterError(code: "core_15", message: "文件可能已恢复，但无法重新打开。请重新打开密码库并核对内容。", details: nil))
                }
                return DeferredResult.pending
            }) {
                // Construct/clear on the worker. Clearing a captured mutable
                // Data in the outer handler would erase it before this runs.
                var secret = Data(password.utf8)
                defer { secret.resetBytes(in: 0..<secret.count) }
                var restored = false
                do {
                    try NativeBackupDirectory.withSelectedDirectory { backupAccess, backup in
                        try local.restoreBackup(backupAccess: backupAccess, backup: backup,
                            vaultID: vault, limit: limit, name: name, password: secret)
                        restored = true
                    }
                } catch {
                    // Retain the completed-write witness if an outer platform
                    // capability fails after the three-scope restore succeeds.
                    if restored { throw NativeCoreFailure(status: UInt32(KL_COMMIT_UNCERTAIN)) }
                    throw error
                }
                return true
            }
        case "recentVaults":
            work(result) {
                let workspace = try NativeRecoveryWorkspace.openForCurrentApplication()
                return try workspace.recentLocations().map { ["id": $0.sourceID.base64EncodedString(), "name": $0.filename] }
            }
        case "clearRecentVaults":
            work(result) { try NativeRecoveryWorkspace.openForCurrentApplication().clearRecentLocations(); return true }
        case "openRecent":
            guard args["selection"] as? String == selectionID, let value = args["id"] as? String,
                  value.utf8.count <= 64, let identity = Data(base64Encoded: value), identity.count == 32 else {
                result(FlutterError(code: "stale", message: "最近记录已失效，请重新选择密码库", details: nil)); return
            }
            work(result, publish: { payload in
                guard let read = payload as? NativeRecoveryWorkspace.RecentReadSelection else { throw FileAccessFailure.invalidGrant }
                self.openLocation(url: read.url, bookmark: read.bookmark, expectedSource: identity, result: result)
                return DeferredResult.pending
            }) {
                let workspace = try NativeRecoveryWorkspace.openForCurrentApplication()
                guard try workspace.recentLocations().contains(where: { $0.sourceID == identity }) else { throw FileAccessFailure.notFound }
                return try workspace.recentReadSelection(sourceID: identity)
            }

        case "recoveryDrafts":
            guard args["selection"] as? String == selectionID, let offset = args["offset"] as? Int else {
                result(FlutterError(code: "stale", message: "请重新打开恢复列表", details: nil)); return
            }
            work(result, publish: { payload in
                guard let page = payload as? RecoveryPage else { throw FileAccessFailure.unavailable }
                self.recoveryListing = Dictionary(uniqueKeysWithValues: page.items.map { ($0.id, $0.name) })
                var response: [String: Any] = ["items": page.items.map { ["id": $0.id.base64EncodedString(), "name": $0.name, "unavailable": $0.unavailable] as [String: Any] }]
                if let next = page.next { response["next"] = next }
                return response
            }) {
                let workspace = try NativeRecoveryWorkspace.openForCurrentApplication()
                let page = try workspace.recoveryCandidatePage(offset: offset)
                var items: [RecoveryListItem] = []
                for candidate in page.items {
                    do {
                        _ = try NativeLocalWriteBinding.observeRecoveryForRetirement(sourceID: candidate.sourceID, access: workspace.recoveryAccess, capability: workspace.recovery)
                        items.append(RecoveryListItem(id: candidate.sourceID, name: candidate.filename, unavailable: false))
                    } catch let error as NativeCoreFailure where error.status == KL_NOT_FOUND { continue }
                    catch { items.append(RecoveryListItem(id: candidate.sourceID, name: candidate.filename, unavailable: true)) }
                }
                return RecoveryPage(items: items, next: page.next)
            }
        case "openRecovery":
            guard args["selection"] as? String == selectionID, let encoded = args["id"] as? String, encoded.utf8.count <= 64,
                  let id = Data(base64Encoded: encoded), let name = recoveryListing[id] else {
                result(FlutterError(code: "stale", message: "恢复列表已改变，请重新选择", details: nil)); return
            }
            reset()
            let selection = UUID().uuidString; selectionID = selection
            channel?.invokeMethod("sourceChanging", arguments: selection)
            work(result, publish: { payload in
                guard let workspace = payload as? NativeRecoveryWorkspace else { throw FileAccessFailure.unavailable }
                self.workspace = workspace; self.sourceID = id; self.detachedRecoveryName = name
                return ["name": name, "selection": selection, "recovery": 4]
            }) {
                let workspace = try NativeRecoveryWorkspace.openForCurrentApplication()
                _ = try NativeLocalWriteBinding.observeRecoveryForRetirement(sourceID: id, access: workspace.recoveryAccess, capability: workspace.recovery)
                return workspace
            }
        case "prepareRecoveryCopy": prepareRecoveryCopy(args, result)
        case "saveRecoveryCopy": saveRecoveryCopy(args, result)
        case "manualBackup": saveAs(args, result, backup: true)
        case "saveAs": saveAs(args, result)
        case "checkSaveAs": checkSaveAs(args, result)
        case "openSavedCopy": openSavedCopy(args, result)
        case "cancelSaveAs":
            guard args["selection"] as? String == selectionID else { result(false); return }
            savingAs?.cancel(); savingAs = nil; savingAsIsBackup = false
            saveAsLocation?.access.shutdown(); saveAsLocation = nil; savedCopyBookmark = nil; result(true)
        case "createVault": createVault(args, result)
        case "recoverCreation": recoverCreation(result)
        case "cancelCreate":
            creatingRequest?.cancel(); creatingRequest = nil
            creationKeyfile?.access.shutdown(); creationKeyfile = nil
            creationLocation?.access.shutdown(); creationLocation = nil
            result(nil)
        case "selectCreationKeyfile":
            do {
                let started = generation, panel = NSOpenPanel()
                panel.title = "选择密钥文件"; panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
                guard panel.runModal() == .OK, let url = panel.url else { result(nil); return }
                guard started == generation else { throw FileAccessFailure.revoked }
                let reads = NativeFileAccess(), bookmark = try SecurityScopedBookmarks.bookmarkForReadSelection(url)
                let capability = try reads.openBookmark(bookmark)
                creationKeyfile?.access.shutdown(); creationKeyfile = (reads, capability, url.lastPathComponent, url)
                result(url.lastPathComponent)
            } catch { result(failure(error)) }
        case "clearCreationKeyfile": creationKeyfile?.access.shutdown(); creationKeyfile = nil; result(nil)
        case "selectKeyfile":
            do {
                let started = generation
                let panel = NSOpenPanel(); panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
                guard panel.runModal() == .OK, let url = panel.url else { result(nil); return }
                guard started == generation else { throw FileAccessFailure.revoked }
                let access = NativeFileAccess()
                let grant = try access.openBookmark(SecurityScopedBookmarks.bookmarkForReadSelection(url))
                keyfile?.access.shutdown(); keyfile = (access, grant)
                result(url.lastPathComponent)
            } catch { result(failure(error)) }
        case "clearKeyfile": keyfile?.access.shutdown(); keyfile = nil; result(nil)
        case "openURL":
            guard let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
                  let id = args["id"] as? String, !id.isEmpty, id.utf8.count <= 256 else {
                result(failure(NativeWebsiteFailure.stale)); return
            }
            let token = KlSessionToken(handle: handle, epoch: epoch)
            work(result, publish: { payload in
                guard let payload = payload as? WebsitePayload else { throw NativeWebsiteFailure.invalidAddress }
                try NativeWebsiteLink.open(payload.url, isCurrent: {
                    guard self.activeSession?.handle == handle, self.activeSession?.epoch == epoch,
                          self.attachmentSessionIsCurrent(handle, epoch) else { return false }
                    let status = try self.json { kl_session_write_status(self.host, token, $0, $1, $2) }
                    guard let object = try JSONSerialization.jsonObject(with: Data(status.utf8)) as? [String: Any] else { return false }
                    return object["epoch"] as? UInt64 == epoch && object["revision"] as? UInt64 == payload.revision
                })
                return true
            }) {
                let text: String
                do { text = try self.fieldJSON(token, ["id": id, "field": "URL"]) }
                catch NativeFieldInputFailure.displayTooLarge { throw NativeWebsiteFailure.tooLong }
                catch let error as NativeCoreFailure where error.status == KL_RESOURCE_LIMIT { throw NativeWebsiteFailure.tooLong }
                guard let object = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                      object["epoch"] as? UInt64 == epoch, let revision = object["revision"] as? UInt64,
                      let value = object["value"] as? String else { throw NativeWebsiteFailure.stale }
                return WebsitePayload(url: try NativeWebsiteLink.parse(value), revision: revision)
            }
        case "totpValidate":
            guard let uri = args["uri"] as? String, !uri.isEmpty, uri.utf8.count <= 4096 else {
                result(FlutterError(code: "invalid", message: "请输入有效的一次性密码 URI", details: nil)); return
            }
            work(result) {
                let input = Array(uri.utf8)
                return try input.withUnsafeBufferPointer { buffer in
                    try self.json(capacity: 1024) {
                        kl_totp_validate(buffer.baseAddress, buffer.count, $0, $1, $2)
                    }
                }
            }
        case "totp":
            guard let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
                  let id = args["id"] as? String, !id.isEmpty else {
                result(FlutterError(code: "closed", message: "请先解锁密码库", details: nil)); return
            }
            let token = KlSessionToken(handle: handle, epoch: epoch)
            work(result) { try self.totpJSON(token, id: id, unixSeconds: args["unixSeconds"] as? UInt64 ?? 0) }
        case "field", "copyField", "search", "groups", "groupPage", "history", "historyDetail", "historyField", "attachments":
            guard let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64 else {
                result(FlutterError(code: "closed", message: "请先解锁密码库", details: nil)); return
            }
            let token = KlSessionToken(handle: handle, epoch: epoch)
            if call.method == "copyField" {
                // Clipboard writes run on the main queue only after transport
                // generation validation; a late worker can never repopulate it.
                let proxy: FlutterResult = { value in
                    guard let text = value as? String,
                          let data = text.data(using: .utf8),
                          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          let secret = object["value"] as? String else { result(value); return }
                    guard self.attachmentSessionIsCurrent(token.handle, token.epoch) else {
                        result(FlutterError(code: "stale", message: "操作已失效，请重新解锁密码库", details: nil)); return
                    }
                    do { try self.clipboard.write(secret, seconds: self.preferences.clipboardSeconds) }
                    catch { result(self.failure(error)); return }
                    result(nil)
                }
                work(proxy) { try self.fieldJSON(token, args) }
            } else {
                work(result) {
                    if call.method == "groups" { return try self.json { kl_groups_page(self.host, token, args["offset"] as? UInt64 ?? 0, 100, $0, $1, $2) } }
                    if call.method == "groupPage" {
                        let group = Array((args["group"] as? String ?? "").utf8)
                        return try group.withUnsafeBufferPointer { g in try self.json { kl_group_entries_page(self.host, token, g.baseAddress, g.count, args["offset"] as? UInt64 ?? 0, 100, $0, $1, $2) } }
                    }
                    if call.method == "field" { return try self.fieldJSON(token, args) }
                    if call.method == "search" {
                        let query = Array((args["query"] as? String ?? "").utf8)
                        return try query.withUnsafeBufferPointer { input in
                            try self.json { kl_entries_search(self.host, token, input.baseAddress, input.count, args["offset"] as? UInt64 ?? 0, 100, $0, $1, $2) }
                        }
                    }
                    if call.method == "attachments" {
                        let id = Array((args["id"] as? String ?? "").utf8)
                        return try id.withUnsafeBufferPointer { entry in try self.json { kl_entry_attachments(self.host, token, entry.baseAddress, entry.count, args["offset"] as? UInt64 ?? 0, 100, $0,$1,$2) } }
                    }
                    if call.method == "history" || call.method == "historyDetail" || call.method == "historyField" {
                        let id = Array((args["id"] as? String ?? "").utf8)
                        return try id.withUnsafeBufferPointer { entry in
                            if call.method == "history" { return try self.json { kl_entry_history(self.host, token, entry.baseAddress, entry.count, args["offset"] as? UInt64 ?? 0, 100, $0,$1,$2) } }
                            guard let index = args["index"] as? UInt64, let revision = args["revision"] as? UInt64 else { throw NativeCoreFailure(status: UInt32(KL_INVALID_ARGUMENT)) }
                            if call.method == "historyDetail" { return try self.json { kl_history_detail(self.host, token, entry.baseAddress, entry.count, index, revision, $0,$1,$2) } }
                            let field = Array((args["field"] as? String ?? "").utf8)
                            do {
                                return try field.withUnsafeBufferPointer { key in try self.json { kl_history_field(self.host, token, entry.baseAddress, entry.count, index, revision, key.baseAddress, key.count, $0,$1,$2) } }
                            } catch let failure as NativeCoreFailure where failure.status == UInt32(KL_RESOURCE_LIMIT) {
                                throw NativeFieldInputFailure.displayTooLarge
                            }
                        }
                    }
                    throw NativeCoreFailure(status: UInt32(KL_INVALID_ARGUMENT))
                }
            }
        case "generatePassword":
            guard let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
                  let mode = args["mode"] as? String else {
                result(FlutterError(code: "invalid", message: "请选择生成模式", details: nil)); return
            }
            if mode == "phrase" {
                guard let words = args["words"] as? UInt32 else {
                    result(FlutterError(code: "invalid", message: "请选择单词数量", details: nil)); return
                }
                work(result) {
                    try self.json(capacity: 1024) {
                        kl_password_phrase_generate(self.host, KlSessionToken(handle: handle, epoch: epoch), words, $0, $1, $2)
                    }
                }
            } else if mode == "random" {
                guard let length = args["length"] as? UInt32, let classes = args["classes"] as? UInt32,
                      let exclude = args["excludeSimilar"] as? Bool,
                      let excluded = args["excluded"] as? String else {
                    result(FlutterError(code: "invalid", message: "请选择密码长度和字符类型", details: nil)); return
                }
                let excludedBytes = Array(excluded.utf8)
                work(result) {
                    try excludedBytes.withUnsafeBufferPointer { input in
                        try self.json(capacity: 1024) {
                            kl_password_generate_ex(self.host, KlSessionToken(handle: handle, epoch: epoch), length, classes, exclude ? 1 : 0, input.baseAddress, input.count, $0, $1, $2)
                        }
                    }
                }
            } else {
                result(FlutterError(code: "invalid", message: "不支持的生成模式", details: nil))
            }
        case "changeCredentials":
            // Product wire scope is master-password-only in V1. The internal
            // Native credential API retains its independent four-mode contract.
            let allowedKeys: Set<String> = ["handle", "epoch", "revision", "password"]
            guard Set(args.keys).isSubset(of: allowedKeys) else {
                result(FlutterError(code: "unsupported_credentials", message: "当前版本仅支持使用主密码，不支持密钥文件或复合凭据", details: nil)); return
            }
            guard let newPassword = args["password"] as? String, !newPassword.isEmpty else {
                result(FlutterError(code: "master_password_required", message: "请输入有效的新主密码", details: nil)); return
            }
            guard let local, let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
                  local.acceptsSession(handle: handle, epoch: epoch), attachmentSessionIsCurrent(handle, epoch),
                  let revision = args["revision"] as? UInt64 else {
                result(FlutterError(code: "stale", message: "密码库已改变，请重新打开主密码设置", details: nil)); return
            }
            work(result) {
                var password = Data(newPassword.utf8)
                defer { password.resetBytes(in: 0..<password.count) }
                // kl_local_change_credentials enforces the existing
                // vault_kdbx::MAX_PASSWORD_BYTES limit, without a second policy.
                try self.createHighRiskBackup()
                try local.changeCredentials(password: password, keyfile: nil, revision: revision)
                return self.editingState(try local.state())
            }
        case "stageAttachment": stageAttachment(result)
        case "discardStagedAttachment":
            guard let token = args["token"] as? String, !token.isEmpty else {
                result(FlutterError(code: "invalid", message: "附件暂存标识无效", details: nil)); return
            }
            if let staged = stagedAttachments.removeValue(forKey: token) {
                var data = staged.data; data.resetBytes(in: 0..<data.count)
            }
            result(nil)
        case "discardStagedAttachments":
            for (_, staged) in stagedAttachments { var data = staged.data; data.resetBytes(in: 0..<data.count) }
            stagedAttachments.removeAll()
            result(nil)
        case "addAttachment": addAttachment(args, result)
        case "exportAttachment": exportAttachment(args, result)
        case "authorizeEditing": authorizeEditing(args, result)
        case "edit":
            guard let local, let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
                  local.acceptsSession(handle: handle, epoch: epoch),
                  let entry = args["id"] as? String, let fields = args["fields"] as? String else { result(FlutterError(code: "authorization", message: "请先授权编辑此密码库", details: nil)); return }
            guard fields.utf8.count <= 5 * 1024 * 1024 else { result(failure(NativeFieldInputFailure.valueTooLong)); return }
            let group = args["group"] as? String
            guard group.map({ !$0.isEmpty && $0.utf8.count <= 256 }) ?? true else {
                result(FlutterError(code: "invalid", message: "请选择有效的目标分组", details: nil)); return
            }
            let tags = args["tags"] as? String
            guard tags.map({ !$0.isEmpty && $0.utf8.count <= 4096 }) ?? true else {
                result(FlutterError(code: "invalid", message: "标签内容无效", details: nil)); return
            }
            let removals = args["removeAttachments"] as? [String] ?? []
            guard removals.count <= 1024,
                  removals.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 255 }) else {
                result(FlutterError(code: "invalid", message: "附件名称无效", details: nil)); return
            }
            if let tokens = args["attachmentTokens"] as? [String] {
                guard let revision = args["revision"] as? UInt64,
                      attachmentSessionIsCurrent(handle, epoch), tokens.count <= 8,
                      Set(tokens).count == tokens.count, tokens.allSatisfy({ stagedAttachments[$0] != nil }) else {
                    result(FlutterError(code: "authorization", message: "附件选择已失效，请重新打开编辑器", details: nil)); return
                }
                let attachments = tokens.compactMap { token in stagedAttachments[token].map { NativeNewAttachment(name: $0.name, data: $0.data) } }
                work(result, publish: { payload in
                    for token in tokens { self.stagedAttachments.removeValue(forKey: token) }
                    return payload
                }) {
                    let input = Data(fields.utf8)
                    try NativeFieldInputLimits.validate(input)
                    var edit: [String:Any] = ["id":entry, "revision":revision,
                        "fields":try JSONSerialization.jsonObject(with:input), "remove_attachments":removals]
                    if let group { edit["group"] = group }
                    if let tags { edit["tags"] = try JSONSerialization.jsonObject(with:Data(tags.utf8)) }
                    try local.editEntry(JSONSerialization.data(withJSONObject:edit), attachments:attachments)
                    return self.editingState(try local.state())
                }
                return
            }
            work(result) {
                let input = Data(fields.utf8)
                try NativeFieldInputLimits.validate(input)
                try local.edit(entry: entry, group: group,
                               tags: tags.map { Data($0.utf8) },
                               removals: removals, fields: input)
                return self.editingState(try local.state())
            }
        case "createEntry":
            guard let local, let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
                  local.acceptsSession(handle: handle, epoch: epoch), attachmentSessionIsCurrent(handle, epoch),
                  let json = args["mutation"] as? String,
                  let tokens = args["attachmentTokens"] as? [String], tokens.count <= 8,
                  Set(tokens).count == tokens.count, tokens.allSatisfy({ stagedAttachments[$0] != nil }) else {
                result(FlutterError(code: "authorization", message: "附件选择已失效，请重新打开编辑器", details: nil)); return
            }
            guard json.utf8.count <= 5 * 1024 * 1024 else { result(failure(NativeFieldInputFailure.valueTooLong)); return }
            let attachments = tokens.compactMap { token in stagedAttachments[token].map { NativeNewAttachment(name: $0.name, data: $0.data) } }
            work(result, publish: { payload in
                for token in tokens { self.stagedAttachments.removeValue(forKey: token) }
                return payload
            }) {
                let input = Data(json.utf8)
                try NativeFieldInputLimits.validateMutation(input)
                try local.createEntry(input, attachments: attachments)
                return self.editingState(try local.state())
            }
        case "saveScopeIdentity":
            guard let local, let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
                  activeSession?.handle == handle, activeSession?.epoch == epoch,
                  local.acceptsSession(handle: handle, epoch: epoch) else {
                result(FlutterError(code: "stale", message: "操作已失效，请重新解锁密码库", details: nil)); return
            }
            let backupEnabled = preferences.backupEnabled, backupLimit = preferences.backupLimit
            work(result) {
                let identity = try local.prepareSaveScopePort().scopeIdentity
                return ["host": identity.host, "writer": identity.writer,
                        "handle": identity.handle, "epoch": identity.epoch,
                        "registration": identity.registration,
                        "backupEnabled": backupEnabled, "backupLimit": backupLimit] as [String: Any]
            }
        case "refreshSavedLocation":
            guard let local, let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
                  let revision = args["revision"] as? UInt64,
                  activeSession?.handle == handle, activeSession?.epoch == epoch,
                  local.acceptsSession(handle: handle, epoch: epoch) else {
                result(FlutterError(code: "stale", message: "操作已失效，请重新解锁密码库", details: nil)); return
            }
            let workspace = self.workspace, identity = sourceID, url = vaultURL
            let writes = writeAccess, grant = writeCapability, host = self.host
            work(result, publish: { payload in
                guard self.local === local, let presentation = payload as? SavedLocationPresentation else {
                    throw FileAccessFailure.revoked
                }
                _ = try Self.savedLocationState(local, host: host, handle: handle, epoch: epoch, revision: revision)
                self.displayVaultName = presentation.vaultName
                if let bookmark = presentation.bookmark { self.readBookmark = bookmark }
                return true
            }) {
                _ = try Self.savedLocationState(local, host: host, handle: handle, epoch: epoch, revision: revision)
                let token = KlSessionToken(handle: handle, epoch: epoch)
                let encoded = try self.json(capacity: 32768) { kl_session_vault_name(host, token, $0, $1, $2) }
                let name = try JSONDecoder().decode(String?.self, from: Data(encoded.utf8))
                // Optional bookmark IO must not prevent an authoritative title refresh.
                let bookmark = try? Self.refreshSavedBookmark(local, host: host, handle: handle, epoch: epoch,
                    revision: revision, workspace: workspace, identity: identity, url: url, writes: writes, grant: grant)
                _ = try Self.savedLocationState(local, host: host, handle: handle, epoch: epoch, revision: revision)
                return SavedLocationPresentation(bookmark: bookmark, vaultName: name)
            }
        case "editingState":
            do { result(try local.map { self.editingState(try $0.state()) } ?? ["dirty":false,"authorized":false]) }
            catch { result(failure(error)) }
        case "cleanupSavedRecovery":
            guard args["selection"] as? String == selectionID, activeSession == nil, local == nil,
                  let workspace, let sourceID, let reads = access, let read = readCapability,
                  let url = vaultURL, let source = binding else {
                result(FlutterError(code: "stale", message: "请重新打开密码库后重试", details: nil)); return
            }
            // Rust's AlreadySaved witness and the existing file/fence checks
            // decide eligibility. This endpoint neither receives credentials nor
            // revokes the authentication field or selected keyfile capability.
            work(result) {
                guard let stored = try workspace.location(sourceID: sourceID)?.location.writeDirectoryBookmark else {
                    throw FileAccessFailure.invalidGrant
                }
                let bookmark = try DirectoryWriteBookmark.restore(stored)
                let selected = try bookmark.currentReadSelection(filename: url.lastPathComponent)
                guard selected.url.standardizedFileURL == url.standardizedFileURL else { throw FileAccessFailure.conflict }
                let writes = NativeWriteDirectoryAccess(); defer { writes.shutdown() }
                let vault = try writes.openBookmark(bookmark)
                let observed = try reads.read(read)
                let observation = try NativeLocalWriteBinding.savedRecoveryObservation(sourceID: sourceID, observed: observed.bytes,
                    access: workspace.recoveryAccess, capability: workspace.recovery)
                try NativeLocalWriteBinding.retireSavedRecovery(observation, expectedHash: observed.observation.sha256,
                    name: url.lastPathComponent, reads: reads, read: read, writes: writes, vault: vault,
                    recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
                try source.refresh()
                return true
            }
        case "prepareDiscard":
            guard args["selection"] as? String == selectionID else { result(FlutterError(code: "stale", message: "密码库已切换，请重新检查修改", details: nil)); return }
            guard let workspace, let sourceID else { result(FlutterError(code: "closed", message: "请重新打开密码库", details: nil)); return }
            work(result, publish: { payload in
                guard let observation = payload as? NativeRecoveryRetirementObservation else { throw FileAccessFailure.unavailable }
                let ticket = UUID().uuidString
                self.discardChoice = (ticket, observation)
                return ticket
            }) {
                try NativeLocalWriteBinding.observeRecoveryForRetirement(sourceID: sourceID,
                    access: workspace.recoveryAccess, capability: workspace.recovery)
            }
        case "discard":
            guard let choice = discardChoice, choice.ticket == args["ticket"] as? String, let workspace else {
                result(FlutterError(code: "stale", message: "确认已失效，请重新检查修改", details: nil)); return
            }
            generation += 1
            clipboardContext = UUID().uuidString
            revokeInputs()
            channel?.invokeMethod("clipboardContextChanged", arguments: nil)
            activeSession = nil; clearClipboard(); _ = kl_host_lock_all(host); local = nil; discardChoice = nil
            channel?.invokeMethod("sessionRevoked", arguments: nil)
            work(result) {
                try NativeLocalWriteBinding.retireRecovery(choice.observation, access: workspace.recoveryAccess, capability: workspace.recovery)
                return true
            }
        case "lock": sessionLock(); result(nil)
        case "unlock":
            guard args["selection"] as? String == selectionID else { result(FlutterError(code: "stale", message: "密码库已切换，请重试", details: nil)); return }
            guard let source = binding else {
                result(FlutterError(code: "closed", message: "请先打开密码库", details: nil)); return
            }
            let selectedKeyfile = keyfile, recovery = workspace, id = sourceID, url = vaultURL
            let write = writeCapability, writes = writeAccess, restoring = args["restore"] as? Bool == true
            work(result, publish: { payload in
                guard let value = payload as? UnlockPayload else { throw FileAccessFailure.unavailable }
                self.local = value.local
                self.activeSession = value.token
                self.displayVaultName = value.vaultName
                self.idlePolicy = NativeIdleLockPolicy(now: ProcessInfo.processInfo.systemUptime)
                self.editableToken = value.editable ? value.token : nil
                return ["host": self.host, "handle": value.token.handle, "epoch": value.token.epoch, "editable": value.editable, "selection": self.selectionID ?? "", "vaultName": self.representedVaultName ?? "密码库"]
            }) {
                var secret = (args["password"] as? String).map { Data($0.utf8) }
                var keyData: Data?
                if let keyfile = selectedKeyfile { keyData = try keyfile.access.read(keyfile.capability).bytes }
                defer {
                    if keyData != nil { keyData!.resetBytes(in: 0..<keyData!.count) }
                    if secret != nil { secret!.resetBytes(in: 0..<secret!.count) }
                }
                if recovery == nil || id == nil {
                    guard !restoring else { throw FileAccessFailure.unavailable }
                    return self.unlockPayload(try source.unlock(password: secret, keyfile: keyData), editable: false, local: nil)
                }
                if restoring {
                    guard let recovery, let id, let url, let write, let writes else { throw FileAccessFailure.permissionDenied }
                    let (local, token) = try NativeLocalWriteBinding.restore(host: self.host, source: source.source, name: url.lastPathComponent,
                        sourceID: id, password: secret, keyfile: keyData, vaultAccess: writes, vault: write,
                        recoveryAccess: recovery.recoveryAccess, recovery: recovery.recovery)
                    return self.unlockPayload(token, editable: true, local: local)
                }
                do {
                    let token = try NativeLocalWriteBinding.unlockSource(host: self.host, source: source.source, password: secret, keyfile: keyData)
                    if let write, let writes, let recovery, let id, let url {
                        let binding = try NativeLocalWriteBinding(host: self.host, token: token, name: url.lastPathComponent, sourceID: id,
                            vaultAccess: writes, vault: write, recoveryAccess: recovery.recoveryAccess, recovery: recovery.recovery)
                        return self.unlockPayload(token, editable: true, local: binding)
                    }
                    return self.unlockPayload(token, editable: true, local: nil)
                } catch let failure as NativeCoreFailure where failure.status == KL_UNSUPPORTED_FORMAT {
                    return self.unlockPayload(try source.unlock(password: secret, keyfile: keyData), editable: false, local: nil)
                }
            }
        case "page":
            guard let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
                  let offset = args["offset"] as? UInt64 else {
                result(FlutterError(code: "invalid", message: "参数无效", details: nil)); return
            }
            work(result) {
                try self.json { kl_entries_search(self.host, KlSessionToken(handle: handle, epoch: epoch), nil, 0, offset, 100, $0, $1, $2) }
            }
        case "tagPage":
            guard let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
                  let offset = args["offset"] as? UInt64, let tag = args["tag"] as? String,
                  !tag.isEmpty, tag.utf8.count <= 128 else {
                result(FlutterError(code: "invalid", message: "标签筛选无效", details: nil)); return
            }
            let tagBytes = Array(tag.utf8)
            work(result) {
                try self.json { out, capacity, length in
                    tagBytes.withUnsafeBufferPointer { value in
                        kl_entries_by_tag(self.host, KlSessionToken(handle: handle, epoch: epoch),
                                          value.baseAddress, value.count, offset, 100,
                                          out, capacity, length)
                    }
                }
            }
        case "writeStatus":
            guard let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64 else {
                result(FlutterError(code: "invalid", message: "参数无效", details: nil)); return
            }
            do { result(try json { kl_session_write_status(host, KlSessionToken(handle: handle, epoch: epoch), $0, $1, $2) }) }
            catch { result(failure(error)) }
        case "snapshot":
            do { result(try json { kl_host_snapshot(host, $0, $1, $2) }) } catch { result(failure(error)) }
        default: result(FlutterMethodNotImplemented)
        }
    }
}
