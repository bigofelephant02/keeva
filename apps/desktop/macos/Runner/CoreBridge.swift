import Cocoa
import Darwin
import FlutterMacOS
import KeepluneNative
import LocalAuthentication
import Vision
import ImageIO
import UniformTypeIdentifiers

// Platform transport only. Rust owns source, sessions, epochs and lifecycle state.
// Main thread owns the channel/capability mapping; crypto and file IO run off it.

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
    private var recoveryCatalog: (attempt: String, selection: String?, scope: NativeRecoveryCatalogScopeRegistration?)?
    private var recoveryReadScope: NativeRecoveryReadScopeRegistration?
    private var backupReadScope: NativeBackupReadScopeRegistration?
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
    private final class RecoveryCleanupCapability: @unchecked Sendable {
        let scope: NativeRestoreScopeRegistration
        let access: NativeWriteDirectoryAccess
        init(scope: NativeRestoreScopeRegistration, access: NativeWriteDirectoryAccess) {
            self.scope = scope; self.access = access
        }
        deinit { scope.close(); access.shutdown() }
    }
    private final class EditingAuthorizationSelection: @unchecked Sendable {
        let scope: NativeRestoreScopeRegistration?
        let writes: NativeWriteDirectoryAccess
        let grant: WriteDirectoryCapability
        let previousGrant: WriteDirectoryCapability?
        let previous: NativeLocalWriteBinding?
        let token: KlSessionToken?
        let selection: String
        let source: UInt64
        let ticket = UUID().uuidString
        var candidate: NativeLocalWriteBinding?
        var transferred = false
        init(scope: NativeRestoreScopeRegistration?, writes: NativeWriteDirectoryAccess, grant: WriteDirectoryCapability,
             previousGrant: WriteDirectoryCapability?, previous: NativeLocalWriteBinding?, token: KlSessionToken?,
             selection: String, source: UInt64) {
            self.scope = scope; self.writes = writes; self.grant = grant; self.previousGrant = previousGrant
            self.previous = previous; self.token = token; self.selection = selection; self.source = source
        }
        private let closeMutex = NSLock()
        private var closed = false
        func close() {
            closeMutex.lock()
            guard !closed else { closeMutex.unlock(); return }
            closed = true
            let revoke = !transferred
            closeMutex.unlock()
            scope?.close()
            if revoke { candidate?.revokeBoundAuthority(); writes.revoke(grant) }
        }
        deinit { close() }
    }
    private var editingAuthorizationSelection: EditingAuthorizationSelection?
    private var recoveryCleanupCapability: RecoveryCleanupCapability?
    private var restoreUnlockScope: NativeRestoreScopeRegistration?
    private var restoreUnlockTicket: (ticket: String, selection: String, source: UInt64)?
    private final class UnlockEditingSelection: @unchecked Sendable {
        let ticket: String
        let selection: String
        let source: UInt64
        let generation: UInt64
        let attempt: NativeUnlockAttemptRegistration
        let scope: NativeRestoreScopeRegistration?
        var candidate: NativeLocalWriteBinding?
        var token: KlSessionToken?
        init(ticket: String, selection: String, source: UInt64, generation: UInt64,
             attempt: NativeUnlockAttemptRegistration, scope: NativeRestoreScopeRegistration?) {
            self.ticket = ticket; self.selection = selection; self.source = source
            self.generation = generation; self.attempt = attempt; self.scope = scope
        }
        func close() { scope?.close(); attempt.close() }
        deinit { close() }
    }
    private var unlockEditingSelection: UnlockEditingSelection?
    private var unlockPublication: (ticket: String, selection: String, source: UInt64)?
    private var activeSession: KlSessionToken?
    private var idlePolicy = NativeIdleLockPolicy(now: ProcessInfo.processInfo.systemUptime)
    private var idleTimer: Timer?
    private var activityMonitor: Any?
    private var editableToken: KlSessionToken?
    private var local: NativeLocalWriteBinding?
    private var recoveryDiscard: (attempt: String, selection: String, generation: UInt64, session: KlSessionToken?, scope: NativeRecoveryDiscardScopeRegistration)?
    private var closePending = false
    // Ephemeral presentation forwarded from Flutter's typed Rust query; never preferences.
    private var quickUnlockPresentation: [String: Any] = ["configured": false, "canEnable": false, "canDisable": false, "working": false, "error": NSNull()]
    var quickUnlockSnapshot: [String: Any] { quickUnlockPresentation }
    private var interfaceBlocked = false
    private var commandAvailability = NativeCommandAvailability()
    private var draftSaveAvailable = false
    // Window presentation only. Rust owns the history, its cursor and commands.
    private var historyUndoTitle = "撤销"
    private var historyRedoTitle = "重做"
    private var historyMenuContext = "blocked"
    private var entryEditAvailable = false
    private var recycleSelectionAvailable = false
    private var entryActionStamp: UInt64?
    private struct NewLocation { let url: URL; let access: NativeWriteDirectoryAccess; let capability: WriteDirectoryCapability; let bookmark: DirectoryWriteBookmark }
    private final class CreationSelection: @unchecked Sendable {
        let attempt: String
        let selection: String?
        let generation: UInt64
        let location: NewLocation
        let scope: NativeCreationScopeRegistration
        var transferred = false
        private let mutex = NSLock()
        private var closed = false
        init(attempt: String, selection: String?, generation: UInt64, location: NewLocation,
             scope: NativeCreationScopeRegistration) {
            self.attempt = attempt; self.selection = selection; self.generation = generation
            self.location = location; self.scope = scope
        }
        func close() {
            mutex.lock()
            guard !closed else { mutex.unlock(); return }
            closed = true; mutex.unlock()
            scope.close()
            if !transferred { location.access.shutdown() }
        }
        deinit { close() }
    }
    private var creationSelection: CreationSelection?
    private var pendingRecoveryCopy: NativeRecoverySaveAsRequest?
    private var recoveryCopyAuthentication: (selection: String, attempt: String, source: UInt64, scope: NativeRecoveryCopyScopeRegistration)?
    private final class OutputSelection {
        let ticket = UUID().uuidString
        let selection: String
        let token: KlSessionToken
        var location: NewLocation
        var scope: NativeOutputScopeRegistration
        var owner: NativeSaveAsBinding?
        var completionScope: NativeRecoveryMutationScopeRegistration?
        var readBookmark: Data?
        var locationTransferred = false
        var presentationHidden = false
        init(selection: String, token: KlSessionToken, location: NewLocation, scope: NativeOutputScopeRegistration) {
            self.selection = selection; self.token = token; self.location = location; self.scope = scope
        }
        func close() {
            completionScope?.close(); completionScope = nil
            owner?.cancel(); owner = nil; scope.close(revokeDirectoryGrant: !locationTransferred)
            if !locationTransferred { location.access.shutdown() }
        }
        deinit { close() }
    }
    private var manualBackupSelection: OutputSelection?
    private var sessionCopySelection: OutputSelection?
    private var recoveryCopySelection: OutputSelection?
    private var recoveryCopySource: UInt64 = 0
    private struct RecoveryCatalogPlatform {
        let page: NativeRecoveryWorkspace.RecoveryCandidatePage
        let scope: NativeRecoveryCatalogScopeRegistration
    }
    private struct OpenPayload {
        let workspace: NativeRecoveryWorkspace?
        let id: Data?
        var readOnlyNotice: String? {
            workspace == nil ? "当前以只读方式打开，暂时无法检查此前未保存的修改。请检查本机存储空间与权限，然后重新打开以恢复编辑。" : nil
        }
    }
    private struct UnlockPayload { let token: KlSessionToken; let editable: Bool; let local: NativeLocalWriteBinding?; let vaultName: String? }
    // A restored token is claimed on the worker before MainActor publication.
    // If the work result is revoked or discarded, release that exact token;
    // another source/session can never be closed by a late payload destructor.
    private final class RestoredUnlockPublication: @unchecked Sendable {
        let host: UInt64
        let payload: UnlockPayload
        private var transferred = false
        init(host: UInt64, payload: UnlockPayload) { self.host = host; self.payload = payload }
        func transfer() { transferred = true }
        deinit {
            if !transferred { _ = kl_session_close_token(host, payload.token) }
        }
    }
    private struct SavedLocationPresentation { let bookmark: Data?; let vaultName: String?; let vaultNameVerified: Bool }
    private var generation: UInt64 = 0
    private var displayVaultName: String?
    private var screenLockObserver: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?
    private var terminationObserver: NSObjectProtocol?
    private var inactiveObserver: NSObjectProtocol?
    private var attachmentRead: NativeFileAccess?
    private var attachmentExportScope: NativeOutputScopeRegistration?
    private var pending = 0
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
        recoveryCleanupCapability = nil
        unlockEditingSelection?.close(); unlockEditingSelection = nil
        recoveryCatalog?.scope?.close(); recoveryCatalog = nil
        recoveryDiscard?.scope.close(); recoveryDiscard = nil
        recoveryReadScope?.close(); recoveryReadScope = nil
        recoveryCopyAuthentication?.scope.close(); recoveryCopyAuthentication = nil
        manualBackupSelection?.close(); manualBackupSelection = nil
        sessionCopySelection?.close(); sessionCopySelection = nil
        editingAuthorizationSelection?.close(); editingAuthorizationSelection = nil
        backupReadScope?.close()
        attachmentRead?.shutdown(); attachmentExportScope?.close()
        pendingRecoveryCopy?.cancel()
        recoveryCopySelection?.close()
        creationSelection?.close()
        access?.shutdown(); writeAccess?.shutdown(); workspace?.recoveryAccess.shutdown(); _ = kl_host_destroy(host)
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
    private static func checkSavedLocation(_ local: NativeLocalWriteBinding, host: UInt64,
                                          handle: UInt64, epoch: UInt64, revision: UInt64) throws {
        guard local.transportIdentity.host == host, local.acceptsSession(handle: handle, epoch: epoch) else {
            throw FileAccessFailure.revoked
        }
        try local.checkSavedLocation(revision: revision)
    }

    // Atomic replacement changes the file identity behind the read bookmark.
    // This only renews platform location metadata under the existing write grant.
    private static func refreshSavedBookmark(_ local: NativeLocalWriteBinding, host: UInt64,
        handle: UInt64, epoch: UInt64, revision: UInt64, workspace: NativeRecoveryWorkspace?,
        identity: Data?, url: URL?, writes: NativeWriteDirectoryAccess?, grant: WriteDirectoryCapability?) throws -> Data {
        try checkSavedLocation(local, host: host, handle: handle, epoch: epoch, revision: revision)
        guard let workspace, let identity, let url, let writes, let grant else { throw FileAccessFailure.unavailable }
        let bookmark = try writes.withDirectory(grant) { lease in
            try lease.withDescriptor { _ in () }
            guard let previous = try workspace.location(sourceID: identity),
                  previous.location.filename == url.lastPathComponent,
                  try workspace.sourceIdentity(forVaultAt: url) == identity else { throw FileAccessFailure.conflict }
            let currentURL = URL(fileURLWithPath: url.path)
            let bookmark = try SecurityScopedBookmarks.bookmarkForReadSelection(currentURL)
            let resolved = try SecurityScopedBookmarks().resolve(bookmark)
            guard !resolved.stale, resolved.url.standardizedFileURL == url.standardizedFileURL else {
                throw FileAccessFailure.staleBookmark
            }
            try checkSavedLocation(local, host: host, handle: handle, epoch: epoch, revision: revision)
            try workspace.rememberSelection(.init(sourceID: identity, filename: url.lastPathComponent,
                readBookmark: bookmark, writeDirectoryBookmark: previous.location.writeDirectoryBookmark,
                lastOpened: previous.location.lastOpened), replacing: previous.version,
                publication: { action in try local.publishSavedLocation(revision: revision, action: action) })
            try lease.withDescriptor { _ in () }
            return bookmark
        }
        try checkSavedLocation(local, host: host, handle: handle, epoch: epoch, revision: revision)
        return bookmark
    }

    private func systemLock() { sessionLock(); channel?.invokeMethod("locked", arguments: nil) }

    private func failure(_ error: Error) -> FlutterError {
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
        if let e = error as? NativeCoreFailure {
            let messages: [UInt32: String] = [1: "参数无效", 2: "数据库已关闭，请重新打开", 3: "数据库已锁定",
                4: "操作已失效，请重试", 5: "无法用该主密码解锁。请确认主密码和密码库文件；当前版本不支持密钥文件或复合凭据。", 6: "数据库损坏或格式无效",
                7: "暂不支持此数据库格式", 9: "数据库超过当前资源限制", 10: "文件状态已改变，请重新打开",
                11: "未找到数据库", 12: "密钥文件无效",
                13: "无法写入文件，请检查存储空间与权限", 14: "发现未完成的文件操作，请重新打开并恢复",
                15: "文件可能已更新，请重新授权并检查保存结果",
                16: "无法创建安全备份，操作未继续。请检查备份位置与磁盘空间后重试"]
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
        recoveryCleanupCapability = nil
        unlockEditingSelection?.close(); unlockEditingSelection = nil
        recoveryCatalog?.scope?.close(); recoveryCatalog = nil
        recoveryDiscard?.scope.close(); recoveryDiscard = nil
        recoveryReadScope?.close(); recoveryReadScope = nil
        recoveryCopyAuthentication?.scope.close(); recoveryCopyAuthentication = nil
        manualBackupSelection?.close(); manualBackupSelection = nil
        sessionCopySelection?.close(); sessionCopySelection = nil
        editingAuthorizationSelection?.close(); editingAuthorizationSelection = nil
        backupReadScope?.close(); backupReadScope = nil
        generation += 1
        unlockPublication = nil
        restoreUnlockScope?.close(); restoreUnlockScope = nil; restoreUnlockTicket = nil
        clipboardContext = UUID().uuidString
        revokeInputs()
        channel?.invokeMethod("clipboardContextChanged", arguments: nil)
        interfaceBlocked = false
        quickUnlockPresentation = ["configured": false, "canEnable": false, "canDisable": false, "working": false, "error": NSNull()]

        draftSaveAvailable = false
        clearHistoryPresentation()
        detachedRecoveryName = nil; recoveryListing = [:]
        editableToken = nil; activeSession = nil
        displayVaultName = nil
        pendingRecoveryCopy?.cancel(); pendingRecoveryCopy = nil
        recoveryCopySelection?.close(); recoveryCopySelection = nil
        attachmentRead?.shutdown(); attachmentRead = nil
        attachmentExportScope?.close(); attachmentExportScope = nil
        creationSelection?.close(); creationSelection = nil
        clearClipboard()
        access?.shutdown(); access = nil; binding = nil
        writeAccess?.shutdown(); writeAccess = nil; writeCapability = nil
        workspace?.recoveryAccess.shutdown(); workspace = nil; sourceID = nil
        vaultURL = nil; readCapability = nil; readBookmark = nil; local = nil; selectionID = nil
        _ = kl_host_lock_all(host)
    }

    // Locking hides the session but keeps the selected source, read bookmark,
    // and write authorization available for a same-file
    // unlock. Closing the library uses reset() instead.
    private func revokeSessionPresentation(invalidatePending: Bool = true) {
        recoveryCleanupCapability = nil
        unlockEditingSelection?.close(); unlockEditingSelection = nil
        recoveryCatalog?.scope?.close(); recoveryCatalog = nil
        recoveryDiscard?.scope.close(); recoveryDiscard = nil
        recoveryReadScope?.close(); recoveryReadScope = nil
        recoveryCopyAuthentication?.scope.close(); recoveryCopyAuthentication = nil
        manualBackupSelection?.close(); manualBackupSelection = nil
        sessionCopySelection?.close(); sessionCopySelection = nil
        editingAuthorizationSelection?.close(); editingAuthorizationSelection = nil
        backupReadScope?.close(); backupReadScope = nil
        if invalidatePending {
            generation += 1
            unlockPublication = nil
            restoreUnlockScope?.close(); restoreUnlockScope = nil; restoreUnlockTicket = nil
        }
        clipboardContext = UUID().uuidString
        revokeInputs()
        channel?.invokeMethod("clipboardContextChanged", arguments: nil)
        interfaceBlocked = false
        quickUnlockPresentation = ["configured": false, "canEnable": false, "canDisable": false, "working": false, "error": NSNull()]

        draftSaveAvailable = false
        clearHistoryPresentation()
        detachedRecoveryName = nil; recoveryListing = [:]
        editableToken = nil; activeSession = nil
        displayVaultName = nil
        pendingRecoveryCopy?.cancel(); pendingRecoveryCopy = nil
        recoveryCopySelection?.close(); recoveryCopySelection = nil
        attachmentRead?.shutdown(); attachmentRead = nil
        attachmentExportScope?.close(); attachmentExportScope = nil
        creationSelection?.close(); creationSelection = nil
        clearClipboard()
        local = nil
    }
    private func sessionLock() {
        revokeSessionPresentation()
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

    private func publishUnlocked(_ value: UnlockPayload) throws {
        guard attachmentSessionIsCurrent(value.token.handle, value.token.epoch) else { throw FileAccessFailure.revoked }
        local = value.local
        activeSession = value.token
        displayVaultName = value.vaultName
        idlePolicy = NativeIdleLockPolicy(now: ProcessInfo.processInfo.systemUptime)
        editableToken = value.editable ? value.token : nil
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
                var opened: [String: Any] = ["name": url.lastPathComponent, "selection": selection]
                if let notice = value.readOnlyNotice { opened["readOnlyNotice"] = notice }
                return opened
            }) {
                _ = try source.refresh()
                // File errors stay file errors. Only app-private metadata may
                // degrade an explicit selection to the ordinary reader.
                do {
                    let workspace = try NativeRecoveryWorkspace.openForCurrentApplication()
                    let id = try workspace.sourceIdentity(forVaultAt: url)
                    if let expectedSource, expectedSource != id { throw FileAccessFailure.conflict }
                    let previous = try workspace.location(sourceID: id)
                    try workspace.rememberSelection(.init(sourceID: id, filename: url.lastPathComponent, readBookmark: bookmark,
                        writeDirectoryBookmark: selectedWrites?.bookmark.storedData() ?? previous?.location.writeDirectoryBookmark, lastOpened: Date()), replacing: previous?.version)
                    try NativeQuickPlatformBinding.attach(host: source.host, source: source.source, identity: id, workspace: workspace)
                    return OpenPayload(workspace: workspace, id: id)
                } catch {
                    // A recent-item identity check must never be bypassed.
                    if expectedSource != nil { throw error }
                    return OpenPayload(workspace: nil, id: nil)
                }
            }
        } catch { result(failure(error)) }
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
    var documentEdited: Bool { commandAvailability.documentEdited }
    func requestEditingCommand(_ name: String) {
        channel?.invokeMethod("editingCommand", arguments: ["action": name, "context": clipboardContext])
    }
    private func clearHistoryPresentation() {
        commandAvailability.clear()
        historyUndoTitle = "撤销"; historyRedoTitle = "重做"
        historyMenuContext = "blocked"
        entryEditAvailable = false; recycleSelectionAvailable = false
        entryActionStamp = nil
    }
    func historyMenuEnabled(redo: Bool) -> Bool {
        historyMenuContext != "blocked" && commandIsEnabled(redo ? "redoRequested" : "undoRequested")
    }
    func historyMenuTitle(redo: Bool) -> String { redo ? historyRedoTitle : historyUndoTitle }
    func requestHistoryCommand(redo: Bool) {
        guard historyMenuEnabled(redo: redo) else { return }
        var stamp: [String: Any] = ["selection": NSNull(), "handle": NSNull(), "epoch": NSNull()]
        if let selectionID { stamp["selection"] = selectionID }
        if let activeSession { stamp["handle"] = activeSession.handle; stamp["epoch"] = activeSession.epoch }
        channel?.invokeMethod(redo ? "redoRequested" : "undoRequested", arguments: stamp)
    }
    func entryMenuEnabled(recycle: Bool) -> Bool {
        guard !interfaceBlocked, entryActionStamp != nil,
              let token = activeSession,
              attachmentSessionIsCurrent(token.handle, token.epoch) else { return false }
        return recycle ? recycleSelectionAvailable : entryEditAvailable
    }
    func requestEntryCommand(recycle: Bool) {
        guard entryMenuEnabled(recycle: recycle), let stamp = entryActionStamp,
              let activeSession, let selectionID else { return }
        channel?.invokeMethod(recycle ? "recycleSelectionRequested" : "entryEditRequested", arguments: [
            "selection": selectionID, "handle": activeSession.handle,
            "epoch": activeSession.epoch, "entryActionStamp": stamp
        ])
    }
    func commandIsEnabled(_ name: String) -> Bool { commandAvailability.isEnabled(name) }
    func requestQuickUnlockEvent(_ name: String, arguments: Any? = nil) -> Bool {
        guard binding != nil,
              ["quickUnlockRequested", "quickUnlockRefreshRequested", "quickUnlockCancelRequested"].contains(name) else { return false }
        channel?.invokeMethod(name, arguments: arguments)
        return channel != nil
    }
    func requestAction(_ name: String) {
        guard commandIsEnabled(name) else { return }
        channel?.invokeMethod(name, arguments: nil)
    }
    func requestClose(_ completion: @escaping (Bool) -> Void) {
        guard !closePending else { completion(false); return }
        // A provisional or absent writer does not mean the Flutter form has no
        // draft. Only an idle unauthenticated platform view may close directly.
        if activeSession == nil && !interfaceBlocked && editingAuthorizationSelection == nil {
            reset(); completion(true); return
        }
        closePending = true
        channel?.invokeMethod("requestClose", arguments: nil) { value in
            self.closePending = false
            let allowed = value as? Bool == true
            if allowed { self.reset() }
            completion(allowed)
        }
    }
    private func selectVaultWriteScope(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard args["selection"] as? String == selectionID, let selectionID,
              editingAuthorizationSelection == nil,
              let url = vaultURL, let workspace, let sourceID, let readBookmark, let writes = writeAccess,
              let source = binding else {
            result(FlutterError(code: "stale", message: "密码库已切换，请重新打开后重试", details: nil)); return
        }
        let token: KlSessionToken?
        if args["handle"] != nil || args["epoch"] != nil || args["host"] != nil {
            guard args["host"] as? UInt64 == host,
                  let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
                  activeSession?.handle == handle, activeSession?.epoch == epoch,
                  attachmentSessionIsCurrent(handle, epoch) else {
                result(FlutterError(code: "stale", message: "操作已失效，请重新解锁密码库", details: nil)); return
            }
            token = KlSessionToken(handle: handle, epoch: epoch)
        } else {
            guard activeSession == nil, local == nil else {
                result(FlutterError(code: "stale", message: "请重新检查密码库状态", details: nil)); return
            }
            token = nil
        }
        let previous = local, previousGrant = writeCapability, started = generation
        if let previous {
            let identity = previous.transportIdentity
            guard let token, identity.host == host, identity.handle == token.handle, identity.epoch == token.epoch else {
                result(FlutterError(code: "stale", message: "操作已失效，请重新解锁密码库", details: nil)); return
            }
        }
        // Reuse only a persisted explicit directory grant, never derive parent
        // authority from the selected file's read bookmark. Each attempt gets a
        // fresh capability so cancellation cannot revoke the current writer.
        func restoredGrant() -> (DirectoryWriteBookmark, WriteDirectoryCapability)? {
            var opened: WriteDirectoryCapability?
            do {
                guard let saved = try workspace.location(sourceID: sourceID),
                      let stored = saved.location.writeDirectoryBookmark else { return nil }
                let bookmark = try DirectoryWriteBookmark.restore(stored)
                let selected = try bookmark.currentReadSelection(filename: url.lastPathComponent)
                guard selected.url.standardizedFileURL == url.standardizedFileURL,
                      started == generation else { return nil }
                let capability = try writes.openBookmark(bookmark)
                opened = capability
                guard started == generation, writes.isCurrent(capability) else { throw FileAccessFailure.revoked }
                return (bookmark, capability)
            } catch {
                if let opened { writes.revoke(opened) }
                return nil
            }
        }
        do {
            let bookmark: DirectoryWriteBookmark
            let capability: WriteDirectoryCapability
            if let restored = restoredGrant() {
                (bookmark, capability) = restored
            } else {
                guard started == generation else { throw FileAccessFailure.revoked }
                let panel = NSOpenPanel()
                panel.title = "允许保存密码库"
                panel.message = "选择密码库所在文件夹，以便安全保存文件并保留备份。"
                panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
                panel.directoryURL = url.deletingLastPathComponent()
                guard panel.runModal() == .OK, let selected = panel.url else { result(nil); return }
                guard started == generation, selected.standardizedFileURL == url.deletingLastPathComponent().standardizedFileURL else {
                    throw FileAccessFailure.invalidGrant
                }
                bookmark = try DirectoryWriteBookmark.forSelectedDirectory(selected)
                capability = try writes.openBookmark(bookmark)
            }
            guard started == generation else { writes.revoke(capability); throw FileAccessFailure.revoked }
            guard pending < 4 else {
                writes.revoke(capability)
                result(FlutterError(code: "busy", message: "请等待当前操作完成", details: nil)); return
            }
            work(result, publish: { payload in
                guard let choice = payload as? EditingAuthorizationSelection,
                      self.editingAuthorizationSelection == nil, self.local === previous,
                      self.selectionID == selectionID, self.binding?.source == source.source else { throw FileAccessFailure.revoked }
                if token == nil {
                    guard self.activeSession == nil, self.local == nil else { throw FileAccessFailure.revoked }
                    let old = self.writeCapability
                    self.writeCapability = capability
                    choice.transferred = true
                    if let old, old != capability { writes.revoke(old) }
                    return ["grantOnly": true, "selection": selectionID]
                }
                guard let scope = choice.scope, let token else { throw FileAccessFailure.invalidGrant }
                self.editingAuthorizationSelection = choice
                var transport: [String: Any] = ["host": self.host, "source": source.source, "registration": scope.registration,
                    "handle": token.handle, "epoch": token.epoch, "selection": selectionID, "ticket": choice.ticket]
                if let previous {
                    transport["previousWriter"] = previous.writerHandle
                    transport["previousAuthority"] = previous.boundAuthority
                }
                return transport
            }) {
                do {
                    let saved = try workspace.location(sourceID: sourceID)
                    try workspace.rememberSelection(.init(sourceID: sourceID, filename: url.lastPathComponent,
                        readBookmark: readBookmark, writeDirectoryBookmark: bookmark.storedData(), lastOpened: Date()), replacing: saved?.version)
                    let scope = try token.map { _ in
                        try NativeRestoreScopeRegistration(host: self.host, source: source.source, sourceID: sourceID,
                            name: url.lastPathComponent, vaultAccess: writes, vault: capability,
                            recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
                    }
                    return EditingAuthorizationSelection(scope: scope, writes: writes, grant: capability,
                        previousGrant: previousGrant, previous: previous, token: token,
                        selection: selectionID, source: source.source)
                } catch { writes.revoke(capability); throw error }
            }
        } catch { result(failure(error)) }
    }

    private func adoptEditingAuthorization(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard let choice = editingAuthorizationSelection, let scope = choice.scope, let token = choice.token,
              args["ticket"] as? String == choice.ticket, args["registration"] as? UInt64 == scope.registration,
              args["selection"] as? String == choice.selection, selectionID == choice.selection,
              args["host"] as? UInt64 == host, args["source"] as? UInt64 == choice.source, binding?.source == choice.source,
              args["handle"] as? UInt64 == token.handle, args["epoch"] as? UInt64 == token.epoch,
              let writer = args["writer"] as? UInt64, let authority = args["authority"] as? UInt64,
              let reused = args["reusedWriter"] as? Bool, reused == (choice.previous != nil),
              choice.previous == nil || choice.previous?.writerHandle == writer,
              local === choice.previous, attachmentSessionIsCurrent(token.handle, token.epoch) else { result(false); return }
        do {
            choice.candidate = try scope.adoptEditing(token: token, writer: writer, authority: authority, previous: choice.previous)
            result(true)
        } catch { result(failure(error)) }
    }

    private func closeEditingAuthorizationScope(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard let choice = editingAuthorizationSelection, let scope = choice.scope,
              args["registration"] as? UInt64 == scope.registration else { result(false); return }
        if args["complete"] as? Bool == true {
            guard let token = choice.token, let candidate = choice.candidate, local === choice.previous,
                  selectionID == choice.selection, binding?.source == choice.source,
                  attachmentSessionIsCurrent(token.handle, token.epoch) else {
                choice.close(); editingAuthorizationSelection = nil; result(false); return
            }
            do { try scope.claimEditing(token: token, writer: candidate.writerHandle, authority: candidate.boundAuthority) }
            catch { choice.close(); editingAuthorizationSelection = nil; result(failure(error)); return }
            candidate.claimEditingOwnership()
            local = candidate
            writeCapability = choice.grant
            choice.transferred = true
            if let old = choice.previousGrant, old != choice.grant { choice.writes.revoke(old) }
        }
        editingAuthorizationSelection?.close(); editingAuthorizationSelection = nil
        result(true)
    }

    private func activateCreated(_ location: NewLocation, bookmark: Data, _ result: @escaping FlutterResult) {
        // All file work succeeded under the complete writer accessor. Switch
        // sources only now; old queued projections are canceled by generation.
        reset()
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
                return ["name": location.url.lastPathComponent, "selection": selection]
            }) {
                _ = try source.refresh()
                let workspace = try NativeRecoveryWorkspace.openForCurrentApplication()
                let identity = try workspace.sourceIdentity(forVaultAt: location.url)
                let previous = try workspace.location(sourceID: identity)
                try workspace.rememberSelection(.init(sourceID: identity, filename: location.url.lastPathComponent,
                    readBookmark: bookmark, writeDirectoryBookmark: location.bookmark.storedData(), lastOpened: Date()), replacing: previous?.version)
                try NativeQuickPlatformBinding.attach(host: source.host, source: source.source, identity: identity, workspace: workspace)
                return OpenPayload(workspace: workspace, id: identity)
            }
        } catch { result(FlutterError(code: "created_not_opened", message: "密码库已创建，请使用“打开密码库”重新打开它", details: nil)) }
    }
    private func creationTransport(_ choice: CreationSelection) -> [String: Any] {
        ["host": host, "registration": choice.scope.registration,
         "basename": choice.location.url.lastPathComponent,
         "selection": choice.selection.map { $0 as Any } ?? NSNull(), "ticket": choice.attempt]
    }
    private func prepareCreationScope(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard Set(args.keys) == Set(["selection", "filename", "attempt"]),
              args["selection"] is NSNull || args["selection"] is String,
              args["selection"] as? String == selectionID,
              let filename = args["filename"] as? String, !filename.isEmpty, filename.utf8.count <= 512,
              let attempt = args["attempt"] as? String, !attempt.isEmpty, attempt.utf8.count <= 128 else {
            result(FlutterError(code: "stale", message: "当前窗口已改变，请重试", details: nil)); return
        }
        let started = generation, selection = selectionID
        do {
            guard creationSelection == nil else { throw FileAccessFailure.revoked }
            guard let selected = try NativeDestinationPanel.choose(suggestedFilename: filename,
                title: "新建密码库", message: "选择保存位置并填写文件名。现有文件不会被覆盖。",
                isCurrent: { self.generation == started && self.selectionID == selection }) else { result(nil); return }
            let location = NewLocation(url: selected.url, access: selected.access, capability: selected.capability, bookmark: selected.bookmark)
            do {
                guard generation == started, selectionID == selection, creationSelection == nil else { throw FileAccessFailure.revoked }
                let scope = try NativeCreationScopeRegistration(host: host, name: location.url.lastPathComponent,
                    access: location.access, capability: location.capability)
                let choice = CreationSelection(attempt: attempt, selection: selection, generation: started, location: location, scope: scope)
                creationSelection = choice
                result(creationTransport(choice))
            } catch { location.access.shutdown(); throw error }
        } catch { result(failure(error)) }
    }
    private func renewCreationScope(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard Set(args.keys) == Set(["host", "request", "attempt"]), args["host"] as? UInt64 == host,
              let choice = creationSelection, args["attempt"] as? String == choice.attempt,
              let request = args["request"] as? UInt64, request != 0,
              choice.selection == selectionID, choice.generation == generation else {
            result(FlutterError(code: "stale", message: "创建操作已失效，请重试", details: nil)); return
        }
        if choice.location.access.isCurrent(choice.location.capability) { result(creationTransport(choice)); return }
        do {
            func open(_ bookmark: DirectoryWriteBookmark) throws -> NewLocation {
                let writes = NativeWriteDirectoryAccess()
                do {
                    let capability = try writes.openBookmark(bookmark)
                    let selected = try bookmark.currentReadSelection(filename: choice.location.url.lastPathComponent)
                    guard selected.url.standardizedFileURL == choice.location.url.standardizedFileURL else { throw FileAccessFailure.invalidGrant }
                    return NewLocation(url: choice.location.url, access: writes, capability: capability, bookmark: bookmark)
                } catch { writes.shutdown(); throw error }
            }
            let location: NewLocation
            if let restored = try? open(DirectoryWriteBookmark.restore(choice.location.bookmark.storedData())) {
                location = restored
            } else {
                guard creationSelection === choice, choice.generation == generation, choice.selection == selectionID else { throw FileAccessFailure.revoked }
                let panel = NSOpenPanel(); panel.title = "允许保存密码库"
                panel.message = "重新选择密码库所在文件夹，以便继续保存。"
                panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.allowsMultipleSelection = false
                panel.directoryURL = choice.location.url.deletingLastPathComponent()
                guard panel.runModal() == .OK, let directory = panel.url else { result(nil); return }
                guard directory.standardizedFileURL == choice.location.url.deletingLastPathComponent().standardizedFileURL else { throw FileAccessFailure.invalidGrant }
                location = try open(DirectoryWriteBookmark.forSelectedDirectory(directory))
            }
            do {
                guard creationSelection === choice, choice.generation == generation, choice.selection == selectionID else { throw FileAccessFailure.revoked }
                // Register the same candidate first. Closing its last scope
                // would cancel it, so replacement must precede old-scope release.
                let scope = try NativeCreationScopeRegistration(host: host, request: request, name: location.url.lastPathComponent,
                    access: location.access, capability: location.capability)
                let replacement = CreationSelection(attempt: choice.attempt, selection: choice.selection,
                    generation: choice.generation, location: location, scope: scope)
                creationSelection = replacement; choice.close(); result(creationTransport(replacement))
            } catch { location.access.shutdown(); throw error }
        } catch { result(failure(error)) }
    }
    private func activateCreatedVault(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard Set(args.keys) == Set(["host", "request", "registration", "attempt"]),
              args["host"] as? UInt64 == host, let choice = creationSelection,
              args["attempt"] as? String == choice.attempt,
              args["registration"] as? UInt64 == choice.scope.registration,
              let request = args["request"] as? UInt64, request != 0,
              choice.selection == selectionID, choice.generation == generation else {
            result(FlutterError(code: "stale", message: "创建操作已失效，请重试", details: nil)); return
        }
        work(result, publish: { payload in
            guard let bookmark = payload as? Data, self.creationSelection === choice,
                  choice.selection == self.selectionID, choice.generation == self.generation,
                  choice.scope.created(request: request) else { throw FileAccessFailure.revoked }
            choice.transferred = true; self.creationSelection = nil; choice.scope.close()
            self.activateCreated(choice.location, bookmark: bookmark, result)
            return DeferredResult.pending
        }) {
            guard choice.scope.created(request: request) else { throw FileAccessFailure.revoked }
            return try choice.location.access.withDirectory(choice.location.capability) { lease in
                try lease.withDescriptor { _ in
                    guard choice.scope.created(request: request) else { throw FileAccessFailure.revoked }
                    return try SecurityScopedBookmarks.bookmarkForReadSelection(choice.location.url)
                }
            }
        }
    }
    private func chooseSaveAsLocation(backup: Bool = false) throws -> NewLocation? {
        guard let filename = vaultURL?.lastPathComponent ?? detachedRecoveryName else { throw FileAccessFailure.invalidGrant }
        let started = generation
        let suggested = (filename as NSString).deletingPathExtension + (backup ? " 备份.kdbx" : " 副本.kdbx")
        guard let selected = try NativeDestinationPanel.choose(suggestedFilename: suggested,
            title: backup ? "手动备份密码库" : "密码库另存为",
            message: "选择保存位置并填写文件名。原文件保持不变，现有文件不会被覆盖。",
            isCurrent: { self.generation == started }) else { return nil }
        return NewLocation(url: selected.url, access: selected.access, capability: selected.capability, bookmark: selected.bookmark)
    }
    private func prepareRecoveryCopyScope(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard Set(args.keys) == Set(["selection", "confirmation", "attempt"]),
              args["selection"] as? String == selectionID, let selectionID,
              let confirmation = args["confirmation"] as? UInt64, confirmation != 0,
              let attempt = args["attempt"] as? String, !attempt.isEmpty, attempt.utf8.count <= 128,
              let workspace, (binding != nil || detachedRecoveryName != nil),
              local == nil, recoveryCopySelection == nil, pendingRecoveryCopy == nil else {
            result(FlutterError(code: "stale", message: "恢复选择已失效，请重新打开密码库", details: nil)); return
        }
        recoveryCopyAuthentication?.scope.close(); recoveryCopyAuthentication = nil
        do {
            let source = binding?.source ?? 0
            let scope = try NativeRecoveryCopyScopeRegistration(host: host, source: source, confirmation: confirmation,
                access: workspace.recoveryAccess, capability: workspace.recovery)
            recoveryCopyAuthentication = (selectionID, attempt, source, scope)
            result(["host": host, "source": source, "registration": scope.registration,
                    "selection": selectionID, "ticket": attempt])
        } catch { result(failure(error)) }
    }
    private func adoptRecoveryCopyRequest(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard Set(args.keys) == Set(["host", "source", "registration", "request", "ticket"]),
              let auth = recoveryCopyAuthentication, auth.selection == selectionID,
              args["ticket"] as? String == auth.attempt, args["host"] as? UInt64 == host,
              args["source"] as? UInt64 == auth.source,
              args["registration"] as? UInt64 == auth.scope.registration,
              let request = args["request"] as? UInt64, request != 0, pendingRecoveryCopy == nil else {
            result(FlutterError(code: "stale", message: "恢复选择已失效，请重新验证", details: nil)); return
        }
        do { pendingRecoveryCopy = try NativeRecoverySaveAsRequest.adoptOpaque(host: host, context: request); result(true) }
        catch { result(failure(error)) }
    }
    private func endRecoveryCopyAuthentication(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard let auth = recoveryCopyAuthentication, args["ticket"] as? String == auth.attempt else { result(false); return }
        if let request = args["abandonRequest"] as? UInt64, pendingRecoveryCopy?.opaqueContext == request {
            pendingRecoveryCopy?.cancel(); pendingRecoveryCopy = nil
        }
        recoveryCopyAuthentication = nil; auth.scope.close(); result(true)
    }
    private func recoveryOutputTransport(_ choice: OutputSelection) -> [String: Any] {
        var value = outputScopeTransport(choice)
        value["source"] = recoveryCopySource
        value["request"] = choice.owner?.opaqueContext
        return value
    }
    private func prepareRecoveryCopyOutputScope(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard Set(args.keys) == Set(["host", "selection", "request"]),
              args["selection"] as? String == selectionID, let selectionID,
              args["host"] as? UInt64 == host, let request = pendingRecoveryCopy,
              args["request"] as? UInt64 == request.opaqueContext,
              recoveryCopySelection == nil, sessionCopySelection == nil, manualBackupSelection == nil else {
            result(failure(FileAccessFailure.revoked)); return
        }
        let started = generation
        do {
            guard let location = try chooseSaveAsLocation() else { result(nil); return }
            do {
                guard started == generation, self.pendingRecoveryCopy === request, self.selectionID == selectionID else { throw FileAccessFailure.revoked }
                let source = binding?.source ?? 0
                let scope = try NativeOutputScopeRegistration(host: host, recoverySource: source,
                    request: request.opaqueContext, name: location.url.lastPathComponent,
                    access: location.access, capability: location.capability)
                let choice = OutputSelection(selection: selectionID, token: KlSessionToken(handle: 0, epoch: 0), location: location, scope: scope)
                choice.owner = try request.adoptingPlatformGrant(access: location.access, capability: location.capability)
                recoveryCopySelection = choice; recoveryCopySource = source; pendingRecoveryCopy = nil
                result(recoveryOutputTransport(choice))
            } catch { location.access.shutdown(); throw error }
        } catch { result(failure(error)) }
    }
    // Restore only the already selected directory capability. This never
    // classifies a copy result, reads candidate bytes or changes its basename.
    private func restoreOutputLocation(_ choice: OutputSelection,
                                       isCurrent: () -> Bool) throws -> NewLocation? {
        let expected = choice.location.url.deletingLastPathComponent().standardizedFileURL
        func open(_ bookmark: DirectoryWriteBookmark) throws -> NewLocation {
            let writes = NativeWriteDirectoryAccess()
            do {
                let grant = try writes.openBookmark(bookmark)
                try writes.withDirectory(grant) { lease in try lease.withDescriptor { descriptor in
                    var opened = stat(), selected = stat()
                    guard fstat(descriptor, &opened) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
                    guard lstat(expected.path, &selected) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
                    guard selected.st_mode & S_IFMT == S_IFDIR,
                          opened.st_dev == selected.st_dev, opened.st_ino == selected.st_ino else {
                        throw FileAccessFailure.conflict
                    }
                } }
                guard isCurrent() else { throw FileAccessFailure.revoked }
                return NewLocation(url: choice.location.url, access: writes, capability: grant, bookmark: bookmark)
            } catch { writes.shutdown(); throw error }
        }
        do { return try open(DirectoryWriteBookmark.restore(choice.location.bookmark.storedData())) }
        catch let error as FileAccessFailure {
            // Filesystem conflicts, missing directories and resource failures
            // are not evidence that selecting the same folder will fix access.
            guard [FileAccessFailure.revoked, .staleBookmark, .permissionDenied, .invalidGrant].contains(error) else { throw error }
        }
        guard isCurrent() else { throw FileAccessFailure.revoked }
        let panel = NSOpenPanel()
        panel.title = "允许访问保存位置"
        panel.message = "重新选择刚才保存的文件夹，以继续完成操作。"
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.allowsMultipleSelection = false
        panel.directoryURL = expected
        guard panel.runModal() == .OK, let directory = panel.url else { return nil }
        guard isCurrent(), directory.standardizedFileURL == expected else { throw FileAccessFailure.invalidGrant }
        return try open(DirectoryWriteBookmark.forSelectedDirectory(directory))
    }
    private func prepareRecoveryCopyCheckScope(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard Set(args.keys) == Set(["ticket", "request"]),
              let choice = recoveryCopySelection, choice.selection == selectionID,
              args["ticket"] as? String == choice.ticket,
              args["request"] as? UInt64 == choice.owner?.opaqueContext, let owner = choice.owner else {
            result(failure(FileAccessFailure.revoked)); return
        }
        // The existing scope already binds this exact request and filename.
        // Rust will perform the actual reconciliation through its fresh lease.
        if choice.location.access.isCurrent(choice.location.capability) {
            result(recoveryOutputTransport(choice)); return
        }
        let started = generation
        do {
            guard let location = try restoreOutputLocation(choice, isCurrent: {
                self.generation == started && self.recoveryCopySelection === choice &&
                self.selectionID == choice.selection && choice.owner === owner
            }) else { result(nil); return }
            do {
                let scope = try NativeOutputScopeRegistration(host: host, recoverySource: recoveryCopySource,
                    request: owner.opaqueContext, name: choice.location.url.lastPathComponent,
                    access: location.access, capability: location.capability)
                let replacement = try owner.replacingPlatformGrant(access: location.access, capability: location.capability)
                let oldScope = choice.scope, oldLocation = choice.location
                choice.scope = scope; choice.owner = replacement; choice.location = location
                oldScope.close(); oldLocation.access.shutdown()
                result(recoveryOutputTransport(choice))
            } catch { location.access.shutdown(); throw error }
        } catch { result(failure(error)) }
    }
    private func endRecoveryCopySelection(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard Set(args.keys) == Set(["request"]) || Set(args.keys) == Set(["ticket", "request"]) else { result(false); return }
        if let choice = recoveryCopySelection,
           args["request"] as? UInt64 == choice.owner?.opaqueContext,
           args["ticket"] == nil || args["ticket"] as? String == choice.ticket {
            recoveryCopySelection = nil; choice.close(); result(true)
        } else if let request = pendingRecoveryCopy, args["request"] as? UInt64 == request.opaqueContext {
            pendingRecoveryCopy = nil; request.cancel(); result(true)
        } else { result(false) }
    }

    private func attachmentSessionIsCurrent(_ handle: UInt64, _ epoch: UInt64) -> Bool {
        var status = KlSessionStatus()
        return kl_session_status(host, handle, &status) == KL_OK && status.unlocked == 1 && status.epoch == epoch
    }
    private func stageAttachment(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard let local, let handle = args["handle"] as? UInt64,
              let epoch = args["epoch"] as? UInt64,
              local.acceptsSession(handle: handle, epoch: epoch),
              attachmentSessionIsCurrent(handle, epoch) else {
            result(FlutterError(code: "authorization", message: "请先授权编辑此密码库", details: nil)); return
        }
        let started = generation
        let panel = NSOpenPanel()
        panel.title = "添加附件"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "选择要随本次编辑保存的文件。大附件会增加密码库体积和保存时间。"
        guard panel.runModal() == .OK, let url = panel.url else { result(nil); return }
        guard pending < 4 else { result(FlutterError(code: "busy", message: "请等待当前操作完成", details: nil)); return }
        do {
            guard started == generation, attachmentSessionIsCurrent(handle, epoch), attachmentRead == nil else { throw FileAccessFailure.revoked }
            let reads = NativeFileAccess()
            let grant = try reads.openBookmark(SecurityScopedBookmarks.bookmarkForReadSelection(url))
            attachmentRead = reads
            let completion: FlutterResult = { payload in
                if self.attachmentRead === reads { self.attachmentRead = nil }
                result(payload)
            }
            work(completion) {
                defer { reads.shutdown() }
                var data = try reads.read(grant).bytes
                defer { data.resetBytes(in: 0..<data.count) }
                let token = try local.stageAttachment(name: url.lastPathComponent, data: data)
                return ["token": token, "name": url.lastPathComponent, "bytes": data.count]
            }
        } catch { result(failure(error)) }
    }
    private func outputScopeTransport(_ choice: OutputSelection) -> [String: Any] {
        ["host": host, "handle": choice.token.handle, "epoch": choice.token.epoch,
         "registration": choice.scope.registration, "selection": choice.selection, "ticket": choice.ticket]
    }
    private func outputSelection(copy: Bool) -> OutputSelection? {
        copy ? sessionCopySelection : manualBackupSelection
    }
    private func setOutputSelection(_ choice: OutputSelection?, copy: Bool) {
        if copy { sessionCopySelection = choice } else { manualBackupSelection = choice }
    }
    private func prepareOutputScope(_ args: [String: Any], _ result: @escaping FlutterResult, copy: Bool) {
        guard args["selection"] as? String == selectionID, let selectionID,
              let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
              args["host"] as? UInt64 == host, attachmentSessionIsCurrent(handle, epoch),
              recoveryCopySelection == nil, pendingRecoveryCopy == nil, outputSelection(copy: !copy) == nil, outputSelection(copy: copy)?.owner == nil else {
            result(FlutterError(code: "stale", message: "操作已失效，请重新打开密码库", details: nil)); return
        }
        outputSelection(copy: copy)?.close(); setOutputSelection(nil, copy: copy)
        do {
            guard let location = try chooseSaveAsLocation(backup: !copy) else { result(nil); return }
            do {
                let token = KlSessionToken(handle: handle, epoch: epoch)
                let scope = try NativeOutputScopeRegistration(host: host, token: token, name: location.url.lastPathComponent,
                    access: location.access, capability: location.capability)
                let choice = OutputSelection(selection: selectionID, token: token, location: location, scope: scope)
                setOutputSelection(choice, copy: copy)
                result(outputScopeTransport(choice))
            } catch { location.access.shutdown(); throw error }
        } catch { result(failure(error)) }
    }
    private func adoptOutputRequest(_ args: [String: Any], _ result: @escaping FlutterResult, copy: Bool) {
        guard let choice = outputSelection(copy: copy), args["ticket"] as? String == choice.ticket,
              choice.selection == selectionID, args["registration"] as? UInt64 == choice.scope.registration,
              args["host"] as? UInt64 == host, args["handle"] as? UInt64 == choice.token.handle,
              args["epoch"] as? UInt64 == choice.token.epoch, choice.owner == nil,
              attachmentSessionIsCurrent(choice.token.handle, choice.token.epoch),
              let request = args["request"] as? UInt64, request != 0 else {
            result(FlutterError(code: "stale", message: "文件授权已失效，请重新选择文件位置", details: nil)); return
        }
        do {
            choice.owner = try NativeSaveAsBinding.adoptOpaque(host: host, context: request,
                access: choice.location.access, capability: choice.location.capability)
            result(true)
        } catch { result(failure(error)) }
    }
    private func prepareOutputCheckScope(_ args: [String: Any], _ result: @escaping FlutterResult, copy: Bool) {
        guard let choice = outputSelection(copy: copy), args["ticket"] as? String == choice.ticket,
              args["request"] as? UInt64 == choice.owner?.opaqueContext, let owner = choice.owner,
              choice.selection == selectionID, attachmentSessionIsCurrent(choice.token.handle, choice.token.epoch) else {
            result(FlutterError(code: "stale", message: "操作已失效，请检查已选择的文件", details: nil)); return
        }
        if choice.location.access.isCurrent(choice.location.capability) {
            result(outputScopeTransport(choice)); return
        }
        let started = generation
        do {
            guard let location = try restoreOutputLocation(choice, isCurrent: {
                self.generation == started && self.outputSelection(copy: copy) === choice &&
                self.selectionID == choice.selection && choice.owner === owner &&
                self.attachmentSessionIsCurrent(choice.token.handle, choice.token.epoch)
            }) else { result(nil); return }
            do {
                let scope = try NativeOutputScopeRegistration(host: host, token: choice.token,
                    name: choice.location.url.lastPathComponent, access: location.access, capability: location.capability)
                let replacement = try owner.replacingPlatformGrant(access: location.access, capability: location.capability)
                let oldScope = choice.scope, oldLocation = choice.location
                choice.location = location; choice.scope = scope; choice.owner = replacement
                oldScope.close(); oldLocation.access.shutdown()
                result(outputScopeTransport(choice))
            } catch { location.access.shutdown(); throw error }
        } catch { result(failure(error)) }
    }

    private struct CopyCompletionPlatform {
        let bookmark: Data
        let scope: NativeRecoveryMutationScopeRegistration
    }
    private func prepareSessionCopyCompletion(_ args: [String: Any], _ result: @escaping FlutterResult, recovery: Bool = false) {
        guard !recovery || Set(args.keys) == Set(["ticket", "request"]),
              let choice = recovery ? recoveryCopySelection : sessionCopySelection, choice.selection == selectionID,
              args["ticket"] as? String == choice.ticket,
              args["request"] as? UInt64 == choice.owner?.opaqueContext,
              let owner = choice.owner, let workspace else {
            result(FlutterError(code: "stale", message: "另存操作已失效，请重新打开所选副本", details: nil)); return
        }
        work(result, publish: { payload in
            guard let prepared = payload as? CopyCompletionPlatform, (recovery ? self.recoveryCopySelection : self.sessionCopySelection) === choice else { throw FileAccessFailure.revoked }
            choice.completionScope?.close(); choice.completionScope = prepared.scope
            choice.readBookmark = prepared.bookmark
            var transport = recovery ? self.recoveryOutputTransport(choice) : self.outputScopeTransport(choice)
            transport["registration"] = prepared.scope.registration
            return transport
        }) {
            let bookmark: Data
            if let saved = choice.readBookmark { bookmark = saved }
            else {
                bookmark = try choice.location.access.withDirectory(choice.location.capability) { lease in
                    try lease.withDescriptor { _ in try SecurityScopedBookmarks.bookmarkForReadSelection(choice.location.url) }
                }
            }
            let scope = try NativeRecoveryMutationScopeRegistration(host: self.host, request: owner.opaqueContext,
                access: workspace.recoveryAccess, capability: workspace.recovery)
            return CopyCompletionPlatform(bookmark: bookmark, scope: scope)
        }
    }
    private func hideSessionCopyPresentation(_ args: [String: Any], _ result: @escaping FlutterResult, recovery: Bool = false) {
        guard !recovery || Set(args.keys) == Set(["ticket", "request"]),
              let choice = recovery ? recoveryCopySelection : sessionCopySelection, choice.selection == selectionID,
              args["ticket"] as? String == choice.ticket, args["request"] as? UInt64 == choice.owner?.opaqueContext,
              choice.readBookmark != nil else { result(false); return }
        choice.presentationHidden = true
        editableToken = nil; activeSession = nil
        revokeInputs(); clearClipboard(); clearHistoryPresentation()
        clipboardContext = UUID().uuidString
        channel?.invokeMethod("clipboardContextChanged", arguments: nil)
        result(true)
    }
    private func openSessionCopy(_ args: [String: Any], _ result: @escaping FlutterResult, recovery: Bool = false) {
        guard !recovery || Set(args.keys) == Set(["ticket", "request"]),
              let choice = recovery ? recoveryCopySelection : sessionCopySelection, choice.selection == selectionID,
              args["ticket"] as? String == choice.ticket, args["request"] as? UInt64 == choice.owner?.opaqueContext,
              let bookmark = choice.readBookmark else {
            result(FlutterError(code: "stale", message: "请使用“打开密码库”重新选择副本", details: nil)); return
        }
        let location = choice.location
        choice.locationTransferred = true
        if recovery { recoveryCopySelection = nil } else { sessionCopySelection = nil }
        choice.close()
        openLocation(url: location.url, bookmark: bookmark, selectedWrites: location) { value in
            if var opened = value as? [String: Any] { opened["savedAs"] = true; result(opened) }
            else if value is FlutterError { result(FlutterError(code: "saved_not_opened", message: "副本已写入，但未能打开。请使用“打开密码库”重新选择副本。", details: nil)) }
            else { result(value) }
        }
    }

    private func prepareAttachmentExportScope(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard args["host"] as? UInt64 == host, args["selection"] as? String == selectionID,
              let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
              let suggestedName = args["suggestedName"] as? String,
              attachmentSessionIsCurrent(handle, epoch), attachmentExportScope == nil else {
            result(FlutterError(code: "stale", message: "操作已失效，请重新打开附件列表", details: nil)); return
        }
        let started = generation
        do {
            guard let selected = try NativeDestinationPanel.choose(
                suggestedFilename: String(suggestedName.prefix(255)).replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "\\", with: "_"),
                title: "导出附件", message: "选择保存位置并填写文件名。导出的附件不再受密码库加密保护。现有文件不会被覆盖。",
                isCurrent: { self.generation == started && self.attachmentSessionIsCurrent(handle, epoch) }) else { result(nil); return }
            let url = selected.url, writes = selected.access, grant = selected.capability
            do {
                let scope = try NativeOutputScopeRegistration(host: host, token: KlSessionToken(handle: handle, epoch: epoch),
                    name: url.lastPathComponent, access: writes, capability: grant)
                attachmentExportScope = scope
                result(["host": host, "handle": handle, "epoch": epoch, "registration": scope.registration])
            } catch { writes.shutdown(); throw error }
        } catch { result(failure(error)) }
    }

    private static func qrPayload(_ data: Data) throws -> String? {
        guard !data.isEmpty, data.count <= 32 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
              width.doubleValue > 0, height.doubleValue > 0,
              width.doubleValue * height.doubleValue <= 40_000_000 else {
            throw FileAccessFailure.unavailable
        }
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try VNImageRequestHandler(data: data, options: [:]).perform([request])
        let payloads = Set((request.results ?? []).compactMap { $0.payloadStringValue })
        guard payloads.count == 1, let value = payloads.first, value.utf8.count <= 4096 else { return nil }
        return value
    }

    private func publishQRCode(_ text: String?, generation started: UInt64, _ result: @escaping FlutterResult) {
        DispatchQueue.main.async {
            guard started == self.generation else { result(nil); return }
            guard let text else {
                result(FlutterError(code: "qr_image", message: "无法读取唯一二维码，请使用清晰且只包含一个二维码的图片", details: nil))
                return
            }
            result(text)
        }
    }

    private func selectQRCodeImage(_ result: @escaping FlutterResult) {
        let started = generation
        let panel = NSOpenPanel()
        panel.title = "选择验证码二维码图片"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { result(nil); return }
        guard started == generation else { result(nil); return }
        readQRCodeFile(url, result)
    }

    private func readQRCodeFile(_ url: URL, _ result: @escaping FlutterResult) {
        let started = generation
        let scoped = url.startAccessingSecurityScopedResource()
        queue.async {
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            var text: String?
            do {
                let values = try url.resourceValues(forKeys: [.fileSizeKey])
                guard let bytes = values.fileSize, bytes > 0, bytes <= 32 * 1024 * 1024 else {
                    throw FileAccessFailure.unavailable
                }
                text = try Self.qrPayload(Data(contentsOf: url))
            } catch { /* Never return paths or recognized contents in errors. */ }
            self.publishQRCode(text, generation: started, result)
        }
    }

    private func pasteQRCodeImage(_ result: @escaping FlutterResult) {
        // This method is reached only by an explicit user action, never polling.
        let started = generation
        guard let data = NSPasteboard.general.data(forType: .png)
                ?? NSPasteboard.general.data(forType: .tiff),
              !data.isEmpty, data.count <= 32 * 1024 * 1024 else {
            result(FlutterError(code: "qr_clipboard", message: "剪贴板中没有可读取的二维码图片", details: nil)); return
        }
        queue.async {
            let text = try? Self.qrPayload(data)
            self.publishQRCode(text, generation: started, result)
        }
    }

    func readDroppedQRCode(_ pasteboard: NSPasteboard, _ result: @escaping FlutterResult) {
        guard pasteboard.pasteboardItems?.count == 1 else {
            result(FlutterError(code: "qr_drop", message: "请拖入一张二维码图片", details: nil)); return
        }
        if let raw = pasteboard.string(forType: .fileURL), let url = URL(string: raw), url.isFileURL {
            readQRCodeFile(url, result)
            return
        }
        guard let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff),
              !data.isEmpty, data.count <= 32 * 1024 * 1024 else {
            result(FlutterError(code: "qr_drop", message: "无法读取图片", details: nil)); return
        }
        let started = generation
        queue.async {
            self.publishQRCode(try? Self.qrPayload(data), generation: started, result)
        }
    }

    private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        guard host != 0, kl_abi_version() == 27 else { result(FlutterError(code: "unavailable", message: "无法启动，请重新打开应用", details: nil)); return }
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "selectTotpQrImage": selectQRCodeImage(result)
        case "pasteTotpQrImage": pasteQRCodeImage(result)
        case "windowPaneWidths":
            result(UserDefaults.standard.dictionary(forKey: "KeepluneWindowPaneWidths")
                ?? ["sidebar": 236.0, "entries": 312.0])
        case "setWindowPaneWidths":
            guard Set(args.keys) == Set(["sidebar", "entries"]),
                  let sidebar = args["sidebar"] as? Double, let entries = args["entries"] as? Double,
                  sidebar.isFinite, entries.isFinite,
                  (180.0...360.0).contains(sidebar), (260.0...480.0).contains(entries) else {
                result(FlutterError(code: "window_preferences", message: "无法保存窗口布局", details: nil)); return
            }
            UserDefaults.standard.set(["sidebar": sidebar, "entries": entries], forKey: "KeepluneWindowPaneWidths")
            result(true)
        case "systemAccent":
            let color = NSColor.controlAccentColor.usingColorSpace(.deviceRGB) ?? NSColor.systemBlue.usingColorSpace(.deviceRGB)!
            let red = Int((color.redComponent * 255).rounded())
            let green = Int((color.greenComponent * 255).rounded())
            let blue = Int((color.blueComponent * 255).rounded())
            result((255 << 24) | (red << 16) | (green << 8) | blue)
        case "quickUnlockContext":
            guard args["selection"] as? String == selectionID, let selectionID, let source = binding else { result(nil); return }
            let available = NativeBiometricCapability.available()
            result(["host": host, "source": source.source, "selection": selectionID, "available": available])
        case "interfaceState":
            guard args["selection"] as? String == selectionID, let blocked = args["blocked"] as? Bool else { result(false); return }
            interfaceBlocked = blocked
            if args["handle"] as? UInt64 == activeSession?.handle,
               args["epoch"] as? UInt64 == activeSession?.epoch,
               let value = args["quickUnlock"] as? [String: Any],
               Set(value.keys) == Set(["configured", "canEnable", "canDisable", "working", "error"]),
               value["configured"] is Bool, value["canEnable"] is Bool,
               value["canDisable"] is Bool, value["working"] is Bool,
               value["error"] is NSNull || (value["error"] as? String).map({ $0.utf8.count <= 512 }) == true {
                quickUnlockPresentation = value
            }

            draftSaveAvailable = args["draftSaveAvailable"] as? Bool ?? false
            clearHistoryPresentation()
            commandAvailability.update(args["commandAvailability"], documentEdited: activeSession != nil && args["documentEdited"] as? Bool == true, contextMatches:
                args["handle"] as? UInt64 == activeSession?.handle &&
                args["epoch"] as? UInt64 == activeSession?.epoch,
                allowsPendingRevocation: blocked && args["handle"] as? UInt64 == nil && args["epoch"] as? UInt64 == nil)
            if args["handle"] as? UInt64 == activeSession?.handle,
               args["epoch"] as? UInt64 == activeSession?.epoch,
               let context = args["undoContext"] as? String,
               ["input", "draft", "vault"].contains(context),
               context == "input" || activeSession != nil {
                historyMenuContext = context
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
            if !blocked, activeSession != nil,
               args["handle"] as? UInt64 == activeSession?.handle,
               args["epoch"] as? UInt64 == activeSession?.epoch,
               let stamp = args["entryActionStamp"] as? UInt64 {
                entryActionStamp = stamp
                entryEditAvailable = args["entryEditAvailable"] as? Bool ?? false
                recycleSelectionAvailable = args["recycleSelectionAvailable"] as? Bool ?? false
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
            do {
                let window = try NativeClipboardWriteWindow.parse(args)
                try clipboard.write(text, seconds: preferences.clipboardSeconds, window: window)
                result(true)
            }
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
            (NSApp.delegate as? AppDelegate)?.presentPreferences(nil)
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
        case "prepareRecoveryReadScope":
            guard args["selection"] as? String == selectionID, let selectionID,
                  activeSession == nil, local == nil, let source = binding else {
                result(FlutterError(code: "stale", message: "操作已失效，请重新打开密码库", details: nil)); return
            }
            recoveryReadScope?.close(); recoveryReadScope = nil
            guard let workspace, let sourceID else {
                // Read-only fallback still refreshes the selected original.
                // A file-access failure must not unlock an older cache.
                work(result) { _ = try source.refresh(); return NSNull() }
                return
            }
            work(result, publish: { payload in
                guard let scope = payload as? NativeRecoveryReadScopeRegistration else { throw FileAccessFailure.unavailable }
                self.recoveryReadScope = scope
                return ["host": self.host, "source": source.source, "registration": scope.registration, "selection": selectionID]
            }) {
                _ = try source.refresh()
                return try NativeRecoveryReadScopeRegistration(host: self.host, source: source.source, sourceID: sourceID,
                    access: workspace.recoveryAccess, capability: workspace.recovery)
            }
        case "closeRecoveryReadScope":
            guard let registration = args["registration"] as? UInt64,
                  recoveryReadScope?.registration == registration else { result(false); return }
            recoveryReadScope?.close(); recoveryReadScope = nil
            result(true)
        case "reload":
            // Flutter confirms abandoning form intent against typed Rust state.
            // Reload is a same-selection file capability operation; resetting
            // the reader never retires any durable recovery record.
            guard args["selection"] as? String == selectionID, let url = vaultURL, let bookmark = readBookmark else {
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
            } else if let workspace, let sourceID {
                // A failed writer bind revokes the temporary live grant, but
                // the explicitly selected directory bookmark remains valid.
                // Reacquire only that same authority to read the replacement.
                work(result, publish: { payload in
                    guard let fresh = payload as? Data else { throw FileAccessFailure.unavailable }
                    self.openLocation(url: url, bookmark: fresh, result: result)
                    return DeferredResult.pending
                }) {
                    guard let stored = try workspace.location(sourceID: sourceID)?.location.writeDirectoryBookmark else {
                        return bookmark
                    }
                    let selected = try DirectoryWriteBookmark.restore(stored).currentReadSelection(filename: url.lastPathComponent)
                    guard selected.url.standardizedFileURL == url.standardizedFileURL else {
                        throw FileAccessFailure.invalidGrant
                    }
                    return selected.bookmark
                }
            } else {
                openLocation(url: url, bookmark: bookmark, result: result)
            }
        case "entryMetadata", "compareAndSetEntryMetadata":
            guard args["host"] as? UInt64 == host,
                  args["selection"] as? String == selectionID,
                  let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
                  let sourceID, activeSession?.handle == handle, activeSession?.epoch == epoch,
                  attachmentSessionIsCurrent(handle, epoch) else {
                result(FlutterError(code: "metadata_stale", message: "操作已失效，请重新选择密码库", details: nil)); return
            }
            let selection = selectionID
            let isCurrent = {
                self.selectionID == selection && self.sourceID == sourceID &&
                self.activeSession?.handle == handle && self.activeSession?.epoch == epoch &&
                self.attachmentSessionIsCurrent(handle, epoch)
            }
            do {
                let store = NativeEntryMetadataStore()
                if call.method == "entryMetadata" { result(try store.read(source: sourceID, isCurrent: isCurrent)) }
                else {
                    let version = try NativeEntryMetadataStore.versionArgument(args["version"])
                    guard let favorites = args["favorites"] as? [String], let recent = args["recent"] as? [String] else {
                        throw NativeEntryMetadataFailure.invalid
                    }
                    result(try store.compareAndSet(source: sourceID, expected: version,
                        favorites: favorites, recent: recent, isCurrent: isCurrent))
                }
            } catch NativeEntryMetadataFailure.conflict {
                result(FlutterError(code: "metadata_conflict", message: "本地偏好已改变，请重试", details: nil))
            } catch { result(FlutterError(code: "metadata_unavailable", message: "无法更新本地条目偏好，请重试", details: nil)) }
        case "backupReadScopeIdentity":
            guard args["selection"] as? String == selectionID,
                  args["handle"] as? UInt64 == activeSession?.handle,
                  args["epoch"] as? UInt64 == activeSession?.epoch else {
                result(FlutterError(code: "stale", message: "密码库已改变，请重新浏览备份", details: nil)); return
            }
            backupReadScope?.close(); backupReadScope = nil
            guard let binding, let sourceID else { result(nil); return }
            do {
                let registration = try NativeBackupReadScopeRegistration(host: host, source: binding.source,
                    session: activeSession, sourceID: sourceID)
                backupReadScope = registration
                result(registration.transport)
            } catch { result(failure(error)) }
        case "closeBackupReadScope":
            guard let value = args["registration"] as? UInt64,
                  backupReadScope?.registration == value else { result(false); return }
            backupReadScope?.close(); backupReadScope = nil; result(true)
        case "closeSelection":
            guard args["selection"] as? String == selectionID else { result(false); return }
            reset()
            channel?.invokeMethod("sessionRevoked", arguments: nil)
            result(true)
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

        case "prepareRecoveryCatalogScope":
            guard Set(args.keys) == Set(["selection", "offset", "attempt"]),
                  args["selection"] is NSNull || args["selection"] is String,
                  args["selection"] as? String == selectionID,
                  let offset = args["offset"] as? Int, offset >= 0, offset <= 8192,
                  let attempt = args["attempt"] as? String, !attempt.isEmpty, attempt.utf8.count <= 128 else {
                result(FlutterError(code: "stale", message: "请重新打开恢复列表", details: nil)); return
            }
            recoveryCatalog?.scope?.close()
            let selection = selectionID
            recoveryCatalog = (attempt, selection, nil)
            work(result, publish: { payload in
                guard let prepared = payload as? RecoveryCatalogPlatform,
                      self.recoveryCatalog?.attempt == attempt,
                      self.recoveryCatalog?.selection == selection, self.selectionID == selection else { throw FileAccessFailure.revoked }
                self.recoveryCatalog = (attempt, selection, prepared.scope)
                return ["host": self.host, "registration": prepared.scope.registration,
                        "offset": offset, "selection": selection.map { $0 as Any } ?? NSNull(), "ticket": attempt]
            }) {
                let workspace = try NativeRecoveryWorkspace.openForCurrentApplication()
                let page = try workspace.recoveryCandidatePage(offset: offset)
                let scope = try NativeRecoveryCatalogScopeRegistration(host: self.host, workspace: workspace, page: page, offset: offset)
                return RecoveryCatalogPlatform(page: page, scope: scope)
            }
        case "endRecoveryCatalogScope":
            guard Set(args.keys) == Set(["attempt"]), let attempt = args["attempt"] as? String,
                  let catalog = recoveryCatalog, catalog.attempt == attempt else { result(false); return }
            let started = generation
            let selections = catalog.scope?.verifiedSelections()
            guard started == generation, recoveryCatalog?.attempt == attempt,
                  recoveryCatalog?.scope === catalog.scope, catalog.selection == selectionID else {
                catalog.scope?.close(); result(false); return
            }
            if let selections { recoveryListing = selections }
            recoveryCatalog = nil; catalog.scope?.close(); result(selections != nil)
        case "selectRecoveryLocation":
            guard Set(args.keys) == Set(["selection", "id"]),
                  args["selection"] as? String == selectionID, let encoded = args["id"] as? String, encoded.utf8.count <= 64,
                  let id = Data(base64Encoded: encoded), let name = recoveryListing[id] else {
                result(FlutterError(code: "stale", message: "恢复列表已改变，请重新选择", details: nil)); return
            }
            reset()
            let selection = UUID().uuidString; selectionID = selection
            channel?.invokeMethod("sourceChanging", arguments: selection)
            work(result, publish: { payload in
                guard let workspace = payload as? NativeRecoveryWorkspace else { throw FileAccessFailure.unavailable }
                self.workspace = workspace; self.sourceID = id; self.detachedRecoveryName = name
                return ["name": name, "selection": selection]
            }) {
                let workspace = try NativeRecoveryWorkspace.openForCurrentApplication()
                return workspace
            }
        case "prepareRecoveryCopyScope": prepareRecoveryCopyScope(args, result)
        case "adoptRecoveryCopyRequest": adoptRecoveryCopyRequest(args, result)
        case "endRecoveryCopyAuthentication": endRecoveryCopyAuthentication(args, result)
        case "prepareRecoveryCopyOutputScope": prepareRecoveryCopyOutputScope(args, result)
        case "prepareRecoveryCopyCheckScope": prepareRecoveryCopyCheckScope(args, result)
        case "prepareRecoveryCopyCompletion": prepareSessionCopyCompletion(args, result, recovery: true)
        case "hideRecoveryCopyPresentation": hideSessionCopyPresentation(args, result, recovery: true)
        case "openRecoveryCopy": openSessionCopy(args, result, recovery: true)
        case "endRecoveryCopySelection": endRecoveryCopySelection(args, result)
        case "prepareCreationScope": prepareCreationScope(args, result)
        case "renewCreationScope": renewCreationScope(args, result)
        case "activateCreatedVault": activateCreatedVault(args, result)
        case "endCreationScope":
            guard Set(args.keys) == Set(["attempt"]), let attempt = args["attempt"] as? String,
                  let choice = creationSelection, choice.attempt == attempt else { result(false); return }
            creationSelection = nil; choice.close(); result(true)
        case "openPreparedWebsite":
            guard Set(args.keys) == Set(["handle", "epoch", "launchToken"]),
                  let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
                  let launchToken = args["launchToken"] as? UInt64, launchToken != 0 else {
                result(failure(NativeWebsiteFailure.stale)); return
            }
            let token = KlSessionToken(handle: handle, epoch: epoch)
            let started = generation
            do {
                try NativeWebsiteLaunchBinding.consume(host: host, token: token, launchToken: launchToken,
                    isCurrent: { revision in
                        guard started == self.generation, self.activeSession?.handle == handle,
                              self.activeSession?.epoch == epoch,
                              self.attachmentSessionIsCurrent(handle, epoch) else { return false }
                        var current: UInt64 = 0
                        return kl_session_revision(self.host, token, &current) == KL_OK && current == revision
                    }, launch: { NSWorkspace.shared.open($0) })
                result(true)
            } catch { result(failure(error)) }
        case "stageAttachment": stageAttachment(args, result)
        case "discardStagedAttachment":
            guard let token = args["token"] as? String, !token.isEmpty else {
                result(FlutterError(code: "invalid", message: "附件暂存标识无效", details: nil)); return
            }
            do { try local?.discardStagedAttachment(token); result(nil) }
            catch { result(failure(error)) }
        case "prepareSessionCopyScope": prepareOutputScope(args, result, copy: true)
        case "adoptSessionCopyRequest": adoptOutputRequest(args, result, copy: true)
        case "prepareSessionCopyCheckScope": prepareOutputCheckScope(args, result, copy: true)
        case "prepareSessionCopyCompletion": prepareSessionCopyCompletion(args, result)
        case "hideSessionCopyPresentation": hideSessionCopyPresentation(args, result)
        case "openSessionCopy": openSessionCopy(args, result)
        case "endSessionCopySelection":
            guard let choice = sessionCopySelection, args["ticket"] as? String == choice.ticket else { result(false); return }
            sessionCopySelection = nil; choice.close()
            if choice.presentationHidden && choice.selection == selectionID { sessionLock() }
            result(true)
        case "prepareManualBackupScope": prepareOutputScope(args, result, copy: false)
        case "adoptManualBackupRequest": adoptOutputRequest(args, result, copy: false)
        case "prepareManualBackupCheckScope": prepareOutputCheckScope(args, result, copy: false)
        case "endManualBackupSelection":
            guard let choice = manualBackupSelection, args["ticket"] as? String == choice.ticket else { result(false); return }
            choice.close(); manualBackupSelection = nil
            result(true)
        case "prepareAttachmentExportScope": prepareAttachmentExportScope(args, result)
        case "closeAttachmentExportScope":
            guard args["registration"] as? UInt64 == attachmentExportScope?.registration else { result(false); return }
            attachmentExportScope?.close(); attachmentExportScope = nil
            result(true)
        case "selectVaultWriteScope": selectVaultWriteScope(args, result)
        case "adoptEditingAuthorization": adoptEditingAuthorization(args, result)
        case "closeEditingAuthorizationScope": closeEditingAuthorizationScope(args, result)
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
            guard Set(args.keys) == Set(["host", "writer", "handle", "epoch", "revision", "vaultName", "vaultNameVerified"]),
                  let local, args["host"] as? UInt64 == host,
                  args["writer"] as? UInt64 == local.writerHandle,
                  let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
                  let revision = args["revision"] as? UInt64,
                  let nameVerified = args["vaultNameVerified"] as? Bool,
                  args["vaultName"] is NSNull || args["vaultName"] is String,
                  ((args["vaultName"] as? String)?.utf8.count ?? 0) <= 32768,
                  activeSession?.handle == handle, activeSession?.epoch == epoch,
                  local.acceptsSession(handle: handle, epoch: epoch) else {
                result(FlutterError(code: "stale", message: "操作已失效，请重新解锁密码库", details: nil)); return
            }
            let workspace = self.workspace, identity = sourceID, url = vaultURL
            let writes = writeAccess, grant = writeCapability, host = self.host
            // Flutter supplies only the already revalidated typed title projection.
            // Native does not query or interpret password-vault business state.
            let name = args["vaultName"] as? String
            work(result, publish: { payload in
                guard self.local === local, let presentation = payload as? SavedLocationPresentation else {
                    throw FileAccessFailure.revoked
                }
                try Self.checkSavedLocation(local, host: host, handle: handle, epoch: epoch, revision: revision)
                if presentation.vaultNameVerified { self.displayVaultName = presentation.vaultName }
                if let bookmark = presentation.bookmark { self.readBookmark = bookmark }
                return true
            }) {
                try Self.checkSavedLocation(local, host: host, handle: handle, epoch: epoch, revision: revision)
                // Optional bookmark IO must not turn an accepted save into failure.
                let bookmark = try? Self.refreshSavedBookmark(local, host: host, handle: handle, epoch: epoch,
                    revision: revision, workspace: workspace, identity: identity, url: url, writes: writes, grant: grant)
                try Self.checkSavedLocation(local, host: host, handle: handle, epoch: epoch, revision: revision)
                return SavedLocationPresentation(bookmark: bookmark, vaultName: name, vaultNameVerified: nameVerified)
            }
        case "prepareCleanupRecoveryScope":
            guard args["selection"] as? String == selectionID, let selectionID,
                  activeSession == nil, local == nil,
                  let workspace, let sourceID, let url = vaultURL, let source = binding else {
                result(FlutterError(code: "stale", message: "请重新打开密码库后重试", details: nil)); return
            }
            recoveryCleanupCapability = nil
            work(result, publish: { payload in
                guard let capability = payload as? RecoveryCleanupCapability else { throw FileAccessFailure.unavailable }
                self.recoveryCleanupCapability = capability
                return ["host": self.host, "source": source.source, "selection": selectionID,
                        "registration": capability.scope.registration]
            }) {
                // Restore only the existing same-directory grant. Rust owns the
                // record classification, exact file witnesses and retirement.
                guard let stored = try workspace.location(sourceID: sourceID)?.location.writeDirectoryBookmark else {
                    throw FileAccessFailure.invalidGrant
                }
                let bookmark = try DirectoryWriteBookmark.restore(stored)
                let selected = try bookmark.currentReadSelection(filename: url.lastPathComponent)
                guard selected.url.standardizedFileURL == url.standardizedFileURL else { throw FileAccessFailure.conflict }
                let writes = NativeWriteDirectoryAccess()
                do {
                    let vault = try writes.openBookmark(bookmark)
                    let scope = try NativeRestoreScopeRegistration(host: self.host, source: source.source, sourceID: sourceID,
                        name: url.lastPathComponent, vaultAccess: writes, vault: vault,
                        recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
                    return RecoveryCleanupCapability(scope: scope, access: writes)
                } catch { writes.shutdown(); throw error }
            }
        case "closeCleanupRecoveryScope":
            guard args["registration"] as? UInt64 == recoveryCleanupCapability?.scope.registration else {
                result(false); return
            }
            recoveryCleanupCapability = nil
            result(true)
        case "prepareRecoveryDiscardScope":
            guard Set(args.keys) == Set(["selection", "attempt"]),
                  args["selection"] as? String == selectionID, let selectionID,
                  let attempt = args["attempt"] as? String, !attempt.isEmpty, attempt.utf8.count <= 128,
                  let workspace, let sourceID else {
                result(FlutterError(code: "stale", message: "密码库已切换，请重新检查修改", details: nil)); return
            }
            do {
                recoveryDiscard?.scope.close(); recoveryDiscard = nil
                let source = binding?.source ?? 0
                let scope = try NativeRecoveryDiscardScopeRegistration(host: host, source: source, sourceID: sourceID,
                    access: workspace.recoveryAccess, capability: workspace.recovery)
                recoveryDiscard = (attempt, selectionID, generation, activeSession, scope)
                result(["host": host, "source": source, "registration": scope.registration,
                        "selection": selectionID, "ticket": attempt])
            } catch { result(failure(error)) }
        case "endRecoveryDiscardScope":
            guard Set(args.keys) == Set(["attempt"]), let attempt = args["attempt"] as? String,
                  let current = recoveryDiscard, current.attempt == attempt else { result(false); return }
            recoveryDiscard = nil; current.scope.close(); result(true)
        case "revokeDiscardPresentation":
            guard Set(args.keys) == Set(["host", "source", "selection", "attempt", "registration", "ticket"]),
                  args["host"] as? UInt64 == host,
                  let current = recoveryDiscard, current.selection == selectionID,
                  args["selection"] as? String == current.selection,
                  args["source"] as? UInt64 == current.scope.source,
                  args["attempt"] as? String == current.attempt,
                  args["registration"] as? UInt64 == current.scope.registration,
                  let ticket = args["ticket"] as? UInt64, ticket != 0,
                  current.generation == generation,
                  current.session?.handle == activeSession?.handle,
                  current.session?.epoch == activeSession?.epoch,
                  current.scope.executionRevoked(ticket: ticket) else { result(false); return }
            // Rust already revoked the exact operation. Hide only its platform
            // presentation; never lock again or touch a subsequently unlocked session.
            generation += 1
            unlockPublication = nil
            restoreUnlockScope?.close(); restoreUnlockScope = nil; restoreUnlockTicket = nil
            unlockEditingSelection?.close(); unlockEditingSelection = nil
            clipboardContext = UUID().uuidString
            revokeInputs()
            channel?.invokeMethod("clipboardContextChanged", arguments: nil)
            activeSession = nil; editableToken = nil; clearHistoryPresentation(); clearClipboard(); local = nil
            channel?.invokeMethod("sessionRevoked", arguments: nil)
            result(true)
        case "lock": sessionLock(); result(nil)
        case "revokeUnlocked":
            guard args["selection"] as? String == selectionID, args["host"] as? UInt64 == host,
                  let activeSession, args["handle"] as? UInt64 == activeSession.handle,
                  args["epoch"] as? UInt64 == activeSession.epoch else { result(false); return }
            // Rust has revoked this exact result. Clear only its platform view;
            // do not lock other sessions that may have been created meanwhile.
            revokeSessionPresentation(invalidatePending: false)
            result(true)
        case "prepareRestoreUnlock":
            guard args["selection"] as? String == selectionID, let selectionID,
                  let source = binding, let recovery = workspace, let id = sourceID,
                  let url = vaultURL, let writes = writeAccess, let write = writeCapability else {
                result(FlutterError(code: "stale", message: "请重新打开密码库并确认恢复权限", details: nil)); return
            }
            do {
                restoreUnlockScope?.close(); restoreUnlockScope = nil; restoreUnlockTicket = nil
                unlockEditingSelection?.close(); unlockEditingSelection = nil
                unlockPublication = nil
                let scope = try NativeRestoreScopeRegistration(host: host, source: source.source, sourceID: id,
                    name: url.lastPathComponent, vaultAccess: writes, vault: write,
                    recoveryAccess: recovery.recoveryAccess, recovery: recovery.recovery)
                let ticket = UUID().uuidString
                restoreUnlockScope = scope
                restoreUnlockTicket = (ticket, selectionID, source.source)
                unlockPublication = (ticket, selectionID, source.source)
                result(["host": host, "source": source.source, "selection": selectionID,
                    "requestEditable": true, "ticket": ticket, "registration": scope.registration])
            } catch { result(failure(error)) }
        case "endRestoreUnlockScope":
            guard Set(args.keys) == Set(["selection", "ticket", "registration"]),
                  let scope = restoreUnlockScope, let choice = restoreUnlockTicket,
                  args["selection"] as? String == choice.selection,
                  args["ticket"] as? String == choice.ticket,
                  args["registration"] as? UInt64 == scope.registration,
                  scope.source == choice.source,
                  unlockPublication == nil || (unlockPublication?.ticket == choice.ticket &&
                    unlockPublication?.selection == choice.selection && unlockPublication?.source == choice.source) else {
                result(false); return
            }
            restoreUnlockScope = nil; restoreUnlockTicket = nil
            scope.close()
            if unlockPublication?.ticket == choice.ticket { unlockPublication = nil }
            result(true)
        case "prepareUnlock":
            guard Set(args.keys) == Set(["selection", "attempt"]),
                  args["selection"] as? String == selectionID, let selectionID, let source = binding,
                  let attempt = args["attempt"] as? String, !attempt.isEmpty, attempt.utf8.count <= 128,
                  activeSession == nil, local == nil else {
                result(FlutterError(code: "stale", message: "密码库已切换，请重新打开", details: nil)); return
            }
            restoreUnlockScope?.close(); restoreUnlockScope = nil; restoreUnlockTicket = nil
            unlockEditingSelection?.close(); unlockEditingSelection = nil
            unlockPublication = nil
            do {
                // Own the Rust receipt before optional directory setup. No-grant
                // and read-only unlocks need the same lost-response cleanup.
                let ownership = try NativeUnlockAttemptRegistration(host: host, source: source.source)
                let scope: NativeRestoreScopeRegistration?
                if let recovery = workspace, let id = sourceID, let url = vaultURL,
                   let writes = writeAccess, let write = writeCapability, writes.isCurrent(write) {
                    scope = try NativeRestoreScopeRegistration(host: host, source: source.source, sourceID: id,
                        name: url.lastPathComponent, vaultAccess: writes, vault: write,
                        recoveryAccess: recovery.recoveryAccess, recovery: recovery.recovery)
                } else { scope = nil }
                let choice = UnlockEditingSelection(ticket: attempt, selection: selectionID,
                    source: source.source, generation: generation, attempt: ownership, scope: scope)
                unlockEditingSelection = choice
                unlockPublication = (attempt, selectionID, source.source)
                var transport: [String: Any] = ["host": host, "source": source.source, "selection": selectionID,
                    "requestEditable": workspace != nil && sourceID != nil, "ticket": attempt,
                    "unlockAttempt": ownership.registration]
                if let scope { transport["existingGrantRegistration"] = scope.registration }
                result(transport)
            } catch { result(failure(error)) }
        case "adoptUnlockEditing":
            guard Set(args.keys) == Set(["ticket", "selection", "host", "source", "registration", "handle", "epoch", "writer", "authority", "reusedWriter"]),
                  let choice = unlockEditingSelection, let scope = choice.scope,
                  args["ticket"] as? String == choice.ticket, args["selection"] as? String == choice.selection,
                  args["host"] as? UInt64 == host, args["source"] as? UInt64 == choice.source,
                  args["registration"] as? UInt64 == scope.registration, args["reusedWriter"] as? Bool == false,
                  let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
                  let writer = args["writer"] as? UInt64, writer != 0,
                  let authority = args["authority"] as? UInt64, authority != 0,
                  choice.generation == generation, choice.selection == selectionID,
                  binding?.source == choice.source, activeSession == nil, local == nil,
                  choice.candidate == nil else { result(false); return }
            let token = KlSessionToken(handle: handle, epoch: epoch)
            work(result, publish: { payload in
                guard self.unlockEditingSelection === choice, let candidate = payload as? NativeLocalWriteBinding,
                      choice.generation == self.generation, choice.selection == self.selectionID,
                      self.activeSession == nil, self.local == nil else { throw FileAccessFailure.revoked }
                try scope.checkEditing(token: token, writer: writer, authority: authority)
                choice.candidate = candidate; choice.token = token
                return true
            }) {
                try scope.adoptEditing(token: token, writer: writer, authority: authority, previous: nil)
            }
        case "endUnlockEditingScope":
            guard Set(args.keys) == Set(["selection", "ticket", "registration"]),
                  let choice = unlockEditingSelection,
                  args["selection"] as? String == choice.selection,
                  args["ticket"] as? String == choice.ticket,
                  args["registration"] is NSNull || args["registration"] as? UInt64 == (choice.scope?.registration ?? 0) else {
                result(false); return
            }
            unlockEditingSelection = nil; choice.close()
            if unlockPublication?.ticket == choice.ticket { unlockPublication = nil }
            result(true)
        case "activateUnlocked":
            guard let publication = unlockPublication,
                  args["ticket"] as? String == publication.ticket,
                  args["selection"] as? String == publication.selection, selectionID == publication.selection,
                  args["host"] as? UInt64 == host, args["source"] as? UInt64 == publication.source,
                  binding?.source == publication.source,
                  let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
                  let editable = args["editable"] as? Bool else {
                result(FlutterError(code: "stale", message: "解锁操作已失效，请重试", details: nil)); return
            }
            let token = KlSessionToken(handle: handle, epoch: epoch)
            let vaultName = args["vaultName"] as? String
            if let choice = unlockEditingSelection {
                guard choice.ticket == publication.ticket, choice.selection == selectionID,
                      args["unlockAttempt"] as? UInt64 == choice.attempt.registration,
                      choice.generation == generation, activeSession == nil, local == nil else { result(false); return }
                var claimed = false
                do {
                    let candidate: NativeLocalWriteBinding?
                    if editable, let scope = choice.scope {
                        guard args["registration"] as? UInt64 == scope.registration,
                              let writer = args["writer"] as? UInt64,
                              let authority = args["authority"] as? UInt64,
                              let owned = choice.candidate,
                              owned.writerHandle == writer, owned.boundAuthority == authority,
                              choice.token?.handle == handle, choice.token?.epoch == epoch else {
                            throw FileAccessFailure.revoked
                        }
                        try choice.attempt.claim(token: token)
                        claimed = true
                        try scope.claimEditing(token: token, writer: writer, authority: authority)
                        owned.claimEditingOwnership()
                        candidate = owned
                    } else {
                        guard choice.candidate == nil, args["registration"] == nil,
                              args["writer"] == nil, args["authority"] == nil else { throw FileAccessFailure.revoked }
                        try choice.attempt.claim(token: token)
                        claimed = true
                        candidate = nil
                    }
                    try publishUnlocked(UnlockPayload(token: token, editable: editable, local: candidate, vaultName: vaultName))
                    unlockPublication = nil; unlockEditingSelection = nil; choice.close()
                    result(true)
                } catch {
                    // Only a successful claim proves that this caller token is
                    // ours to close. Epoch-safe close cannot touch a later token.
                    if claimed { _ = kl_session_close_token(host, token) }
                    unlockPublication = nil; unlockEditingSelection = nil; choice.close()
                    result(failure(error))
                }
                return
            }
            // Recovery authentication returns a provisional Rust-owned receipt.
            // Native takes ownership only after its observers and exact claim.
            unlockPublication = nil
            guard let restoreScope = restoreUnlockScope,
                  args["registration"] as? UInt64 == restoreScope.registration,
                  restoreScope.host == host, restoreScope.source == publication.source, editable,
                  let writer = args["writer"] as? UInt64, writer != 0,
                  let authority = args["authority"] as? UInt64, authority != 0 else {
                result(FlutterError(code: "stale", message: "恢复操作已失效，请重试", details: nil)); return
            }
            work(result, publish: { payload in
                guard let owned = payload as? RestoredUnlockPublication,
                      self.restoreUnlockScope === restoreScope,
                      self.selectionID == publication.selection,
                      self.binding?.source == publication.source,
                      self.activeSession == nil, self.local == nil else { throw FileAccessFailure.revoked }
                try self.publishUnlocked(owned.payload)
                // Scope close no longer owns this claimed receipt. Transfer the
                // token only after synchronous Native presentation succeeds.
                owned.transfer()
                restoreScope.close()
                if self.restoreUnlockScope === restoreScope {
                    self.restoreUnlockScope = nil; self.restoreUnlockTicket = nil
                }
                return true
            }) {
                guard self.attachmentSessionIsCurrent(token.handle, token.epoch) else { throw FileAccessFailure.revoked }
                let local = try restoreScope.adopt(token: token, writer: writer, authority: authority)
                let owned = RestoredUnlockPublication(host: self.host,
                    payload: UnlockPayload(token: token, editable: editable, local: local, vaultName: vaultName))
                guard self.attachmentSessionIsCurrent(token.handle, token.epoch) else { throw FileAccessFailure.revoked }
                return owned
            }
        default: result(FlutterMethodNotImplemented)
        }
    }
}

// An invisible drop surface. Flutter draws all labels and interaction feedback.
final class NativeQRCodeDropFactory: NSObject, FlutterPlatformViewFactory {
    private let messenger: FlutterBinaryMessenger
    private let read: (NSPasteboard, @escaping FlutterResult) -> Void
    init(messenger: FlutterBinaryMessenger, read: @escaping (NSPasteboard, @escaping FlutterResult) -> Void) {
        self.messenger = messenger; self.read = read
    }
    func createArgsCodec() -> (FlutterMessageCodec & NSObjectProtocol)? {
        FlutterStandardMessageCodec.sharedInstance()
    }
    func create(withViewIdentifier viewId: Int64, arguments args: Any?) -> NSView {
        NativeQRCodeDropView(channel: FlutterMethodChannel(name: "dev.keeplune/qr-drop/\(viewId)", binaryMessenger: messenger), read: read)
    }
}

private final class NativeQRCodeDropView: NSView {
    private let channel: FlutterMethodChannel
    private let read: (NSPasteboard, @escaping FlutterResult) -> Void
    private var working = false
    init(channel: FlutterMethodChannel, read: @escaping (NSPasteboard, @escaping FlutterResult) -> Void) {
        self.channel = channel; self.read = read
        super.init(frame: .zero)
        registerForDraggedTypes([.fileURL, .png, .tiff])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        working ? [] : .copy
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard !working else { return false }
        working = true
        channel.invokeMethod("reading", arguments: nil)
        read(sender.draggingPasteboard) { [weak self] value in
            guard let self else { return }
            self.working = false
            if let text = value as? String {
                self.channel.invokeMethod("recognized", arguments: text)
            } else {
                self.channel.invokeMethod("failed", arguments: nil)
            }
        }
        return true
    }
}
