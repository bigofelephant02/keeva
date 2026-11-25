import Cocoa
import Darwin
import FlutterMacOS
import KeepluneNative
import LocalAuthentication

private final class SystemLockStream: NSObject, FlutterStreamHandler {
    let receipts = NativeSystemLockEvents.Receipts()

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        receipts.listen { confirmed in
            if confirmed { events(nil) }
            else { events(FlutterError(code: "vault_revocation_unconfirmed", message: nil, details: nil)) }
        }
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        receipts.cancel()
        return nil
    }
}

struct NativeQuickUnlockPresentation {
    let configured: Bool
    let canEnable: Bool
    let canDisable: Bool
    let working: Bool
    let error: String?

    static let empty = Self(configured: false, canEnable: false, canDisable: false, working: false, error: nil)

    static func decode(_ raw: Any?) -> Self? {
        guard let value = raw as? [String: Any],
              Set(value.keys) == Set(["configured", "canEnable", "canDisable", "working", "error"]),
              let configured = value["configured"] as? Bool,
              let canEnable = value["canEnable"] as? Bool,
              let canDisable = value["canDisable"] as? Bool,
              let working = value["working"] as? Bool,
              value["error"] is NSNull || (value["error"] as? String).map({ $0.utf8.count <= 512 }) == true else {
            return nil
        }
        return Self(configured: configured, canEnable: canEnable, canDisable: canDisable,
                    working: working, error: value["error"] as? String)
    }

    var transport: [String: Any] {
        ["configured": configured, "canEnable": canEnable, "canDisable": canDisable,
         "working": working, "error": error as Any? ?? NSNull()]
    }
}

// Platform transport only. Rust owns source, sessions, epochs and lifecycle state.
// Main thread owns the channel/capability mapping; crypto and file IO run off it.
class CoreBridge {
    private let browserSessions: any NativeBrowserSessionRouting
    private var host: UInt64 = 0 {
        didSet { browserSessions.publish(host: host, token: activeSession) }
    }
    private let queue = DispatchQueue(label: "dev.keeplune.core", qos: .userInitiated)
    private let qrImages: QRCodeImageBridge
    private var channel: FlutterMethodChannel?
    private let systemLockChannel: FlutterEventChannel
    private let systemLockStream = SystemLockStream()
    private let applicationWindow: any NativeApplicationWindowAccess
    private let filePicker: any NativeFilePicking
    private let directoryGrants: any NativeDirectoryWriteGrantAccess
    private let fileBookmarks: any NativeFileBookmarkAccess
    private let biometricCapabilities: any NativeBiometricCapabilityCalls
    private let protectedKeychain: any NativeProtectedKeychainProviding
    private let revokeInputs: () -> Void
    var inputPrivacyContext: String { clipboardContext }
    private var access: NativeFileAccess?
    private var binding: NativeReadSourceBinding?
    private var workspace: NativeRecoveryWorkspace?
    private var recoveryReadScope: NativeRecoveryReadScopeRegistration?
    private var sourceID: Data?
    private var selectionID: String?
    private var vaultURL: URL?
    private var readCapability: FileCapability?
    private var readBookmark: Data?
    private var writeAccess: NativeWriteDirectoryAccess?
    private var writeCapability: WriteDirectoryCapability?
    private var selectedFileWritable = false
    private let workspaceStorage: any NativeWorkspaceStorageAccess
    private var preferences: NativeAppPreferences?
    var currentPreferences: NativeAppPreferences? { preferences }
    func requestPreferencesSave(_ value: NativeAppPreferences, presentation: String, operation: String,
                                result: @escaping FlutterResult) {
        guard let channel else { result(FlutterMethodNotImplemented); return }
        channel.invokeMethod("saveApplicationPreferences", arguments: [
            "preferences": value.transport, "presentation": presentation, "operation": operation
        ], result: result)
    }
    private final class RecoveryCleanupCapability: @unchecked Sendable {
        let scope: NativeRestoreScopeRegistration
        init(scope: NativeRestoreScopeRegistration) { self.scope = scope }
        deinit { scope.close() }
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
        @discardableResult
        func close() -> UInt32 {
            closeMutex.lock(); defer { closeMutex.unlock() }
            guard !closed else { return UInt32(KL_INVALID_HANDLE) }
            let scopeStatus = kl_scoped_release_status(scope?.close() ?? UInt32(KL_OK))
            var authorityStatus = UInt32(KL_OK)
            if !transferred {
                authorityStatus = kl_scoped_authority_release_status(candidate?.revokeBoundAuthority() ?? UInt32(KL_OK))
                writes.revoke(grant)
            }
            let status = kl_scoped_withdrawal_outcome(scopeStatus, authorityStatus, UInt32(KL_OK))
            closed = status == KL_OK
            return status
        }
        deinit { close() }
    }
    private var editingAuthorizationSelection: EditingAuthorizationSelection?
    private var recoveryCleanupCapability: RecoveryCleanupCapability?
    private final class UnlockFileScope: @unchecked Sendable {
        let ticket: String
        let selection: String
        let source: UInt64
        let generation: KlWorkToken
        let scope: NativeRestoreScopeRegistration?
        let requiresWrite: Bool
        var canPublish = true
        var candidate: NativeLocalWriteBinding?
        var token: KlSessionToken?
        init(ticket: String, selection: String, source: UInt64, generation: KlWorkToken,
             scope: NativeRestoreScopeRegistration?, requiresWrite: Bool) {
            self.ticket = ticket; self.selection = selection; self.source = source
            self.generation = generation; self.scope = scope; self.requiresWrite = requiresWrite
        }
        @discardableResult
        func close() -> UInt32 {
            return scope?.close() ?? UInt32(KL_OK)
        }
        deinit { close() }
    }
    private var unlockFileScope: UnlockFileScope?
    private var activeSession: KlSessionToken? {
        didSet {
            if activeSession == nil { _ = kl_window_session_clear(host) }
            browserSessions.publish(host: host, token: activeSession)
        }
    }
    /// Rust decides whether a request names the exact session in this token.
    private func sameSession(_ handle: UInt64?, _ epoch: UInt64?, _ token: KlSessionToken) -> Bool {
        guard let handle, let epoch else { return false }
        return kl_session_token_same(KlSessionToken(handle: handle, epoch: epoch), token) == KL_OK
    }
    /// Rust decides whether a request names the session this window presents.
    private func presents(_ handle: UInt64?, _ epoch: UInt64?) -> Bool {
        guard let handle, let epoch else { return false }
        return kl_window_session_is(host, KlSessionToken(handle: handle, epoch: epoch)) == KL_OK
    }
    private var lastActivityReport: TimeInterval?
    private var unsubscribeApplicationEvents: (() -> Void)?
    private var local: NativeLocalWriteBinding?
    private var closePending = false
    private var workspacePresented = false
    private var closeWithdrawal: (() -> Bool)?
    // Ephemeral presentation forwarded from Flutter's typed Rust query; never preferences.
    private var quickUnlockPresentation = NativeQuickUnlockPresentation.empty
    var quickUnlockSnapshot: NativeQuickUnlockPresentation { quickUnlockPresentation }
    private var interfaceBlocked = false
    private var commandAvailability = NativeCommandAvailability()
    // Window presentation only. Rust owns the history, its cursor and commands.
    // Titles are UI text sent by Flutter; nil until it sends them.
    private var historyUndoTitle: String?
    private var historyRedoTitle: String?
    private var entryActionStamp: UInt64?
    private struct NewLocation { let url: URL; let access: NativeWriteDirectoryAccess; let capability: WriteDirectoryCapability; let bookmark: DirectoryWriteBookmark }
    private final class CreationSelection: @unchecked Sendable {
        let attempt: String
        let selection: String?
        let generation: KlWorkToken
        let location: NewLocation
        let scope: NativeCreationScopeRegistration
        var transferred = false
        private let mutex = NSLock()
        private var closed = false
        init(attempt: String, selection: String?, generation: KlWorkToken, location: NewLocation,
             scope: NativeCreationScopeRegistration) {
            self.attempt = attempt; self.selection = selection; self.generation = generation
            self.location = location; self.scope = scope
        }
        @discardableResult
        func close(replacedByRust: Bool = false) -> UInt32 {
            mutex.lock()
            guard !closed else { mutex.unlock(); return UInt32(KL_INVALID_HANDLE) }
            let status = scope.close(replacedByRust: replacedByRust)
            closed = status == KL_OK || status == KL_INVALID_HANDLE
            mutex.unlock()
            if !transferred { location.access.shutdown() }
            return status
        }
        deinit { close() }
    }
    private var creationSelection: CreationSelection?
    // Main owns the candidate until its read and optional write grants are
    // transferred. Workers borrow only the immutable locator and grants.
    private final class OpenCandidate {
        let selection = UUID().uuidString
        let url: URL
        let bookmark: Data
        let workspaceStorage: any NativeWorkspaceStorageAccess
        let intent: LocationIntent
        let readAccess: NativeFileAccess
        let readCapability: FileCapability
        let creation: (choice: CreationSelection, request: UInt64)?
        var selectedWrites: NewLocation? { creation?.choice.location }
        var prepared: PreparedOpen?
        private var ownsGrants = true

        init(url: URL, bookmark: Data, creation: (choice: CreationSelection, request: UInt64)?,
             intent: LocationIntent, fileBookmarks: any NativeFileBookmarkAccess,
             workspaceStorage: any NativeWorkspaceStorageAccess) throws {
            let access = NativeFileAccess(backend: fileBookmarks)
            do {
                readCapability = try access.openBookmark(bookmark)
            } catch {
                access.shutdown()
                creation?.choice.location.access.shutdown()
                throw error
            }
            self.url = url
            self.bookmark = bookmark
            self.workspaceStorage = workspaceStorage
            self.readAccess = access
            self.creation = creation
            self.intent = intent
        }

        var transport: [String: String] { ["name": url.lastPathComponent, "selection": selection] }

        func transferGrants() { ownsGrants = false }

        func revoke() {
            guard ownsGrants else { return }
            ownsGrants = false
            prepared = nil
            readAccess.shutdown()
            selectedWrites?.access.shutdown()
        }

        deinit { revoke() }
    }
    private var openCandidate: OpenCandidate?

    private struct PreparedOpen {
        let snapshot: EncryptedFileRead
        let workspace: NativeRecoveryWorkspace
        let id: Data
    }

    // A restored grant stays owned by the in-flight selection until it is
    // published. Cancellation discards it without touching the live grant.
    private final class RestoredSelectionWriter {
        private var location: NewLocation?

        init(_ location: NewLocation) { self.location = location }

        func take() -> NewLocation? {
            defer { location = nil }
            return location
        }

        deinit { location?.access.shutdown() }
    }

    private func restoreSelectionWriter(_ stored: Data, for url: URL) throws -> NewLocation {
        let bookmark = try directoryGrants.restoreBookmark(stored)
        let selected = try directoryGrants.regularChildURL(bookmark, filename: url.lastPathComponent)
        guard selected.standardizedFileURL == url.standardizedFileURL else {
            throw FileAccessFailure.invalidGrant
        }
        let writes = directoryGrants.makeAccess()
        do {
            let capability = try writes.openBookmark(bookmark)
            return NewLocation(url: url, access: writes, capability: capability, bookmark: bookmark)
        } catch {
            writes.shutdown()
            throw error
        }
    }
    private final class LocationIntent: @unchecked Sendable {
        private final class Effect {
            let action: () throws -> Void
            var error: Error?
            init(_ action: @escaping () throws -> Void) { self.action = action }
        }
        let ticket: UInt64
        let status: UInt32

        init() {
            var ticket: UInt64 = 0
            status = kl_scoped_selection_begin(&ticket)
            self.ticket = ticket
        }

        init(ticket: UInt64) { self.ticket = ticket; self.status = UInt32(KL_OK) }

        private final class Probe {
            let candidate: OpenCandidate
            var snapshot: EncryptedFileRead?
            var workspace: NativeRecoveryWorkspace?
            var identity: Data?
            var failure: Error?
            init(_ candidate: OpenCandidate) { self.candidate = candidate }

            func readHeader(_ header: UnsafeMutablePointer<UInt8>, _ count: UnsafeMutablePointer<Int>) throws {
                let value = try candidate.readAccess.read(candidate.readCapability)
                count.pointee = min(value.bytes.count, 12)
                value.bytes.copyBytes(to: header, count: count.pointee)
                snapshot = value
            }

            func identify(_ create: Bool, _ output: UnsafeMutablePointer<UInt8>) throws {
                let store = try candidate.workspaceStorage.openRecoveryWorkspace()
                let id = try store.resolveIdentity(candidate.url, create: create, publication: candidate.intent.publish)
                guard id.count == 32 else { throw FileAccessFailure.invalidGrant }
                id.copyBytes(to: output, count: 32)
                workspace = store
                identity = id
            }
        }

        func inspect(_ candidate: OpenCandidate, expected: Data?) throws -> PreparedOpen {
            guard expected == nil || expected?.count == 32 else { throw FileAccessFailure.invalidGrant }
            let probe = Probe(candidate)
            func inspect(_ expected: UnsafePointer<UInt8>?) -> UInt32 {
                kl_scoped_selection_inspect(ticket, expected, { raw, header, count in
                    guard let raw, let header, let count else { return false }
                    let probe = Unmanaged<Probe>.fromOpaque(raw).takeUnretainedValue()
                    do { try probe.readHeader(header, count); return true }
                    catch { probe.failure = error; return false }
                }, { raw, create, output in
                    guard let raw, let output else { return false }
                    let probe = Unmanaged<Probe>.fromOpaque(raw).takeUnretainedValue()
                    do { try probe.identify(create, output); return true }
                    catch { probe.failure = error; return false }
                }, Unmanaged.passUnretained(probe).toOpaque())
            }
            let status = expected?.withUnsafeBytes { inspect($0.bindMemory(to: UInt8.self).baseAddress) } ?? inspect(nil)
            if let failure = probe.failure { throw failure }
            if status == KL_CONFLICT { throw FileAccessFailure.conflict }
            if status == KL_STALE_EPOCH { throw FileAccessFailure.revoked }
            guard status == KL_OK else { throw NativeCoreFailure(status: status) }
            guard let snapshot = probe.snapshot, let workspace = probe.workspace, let id = probe.identity else {
                throw FileAccessFailure.unavailable
            }
            return PreparedOpen(snapshot: snapshot, workspace: workspace, id: id)
        }

        func commit(source: UInt64, replacing owner: CoreBridge) throws {
            let status = kl_scoped_selection_publish(ticket, source, owner.host, CoreBridge.lockEffect,
                Unmanaged.passUnretained(owner).toOpaque())
            guard status == KL_OK else { throw NativeCoreFailure(status: status) }
        }

        func discard() -> UInt32 { kl_scoped_selection_discard(ticket) }
        @discardableResult func revoke() -> UInt32 { kl_scoped_selection_revoke(ticket) }

        func publish(_ action: () throws -> Void) throws {
            try publish(candidateHost: 0, action)
        }

        func publish(candidateHost: UInt64, _ action: () throws -> Void) throws {
            try withoutActuallyEscaping(action) { action in
                let effect = Effect(action)
                let status = withExtendedLifetime(effect) {
                    kl_scoped_selection_effect(ticket, candidateHost, { context in
                        guard let context else { return UInt32(KL_INVALID_ARGUMENT) }
                        let effect = Unmanaged<Effect>.fromOpaque(context).takeUnretainedValue()
                        do {
                            try effect.action()
                            return UInt32(KL_OK)
                        } catch {
                            effect.error = error
                            return UInt32(KL_STORAGE_UNAVAILABLE)
                        }
                    }, Unmanaged.passUnretained(effect).toOpaque())
                }
                if let error = effect.error { throw error }
                if status == KL_STALE_EPOCH { throw FileAccessFailure.revoked }
                guard status == KL_OK else { throw NativeCoreFailure(status: status) }
            }
        }
        deinit { revoke() }
    }
    private struct UnlockPayload { let token: KlSessionToken; let local: NativeLocalWriteBinding? }
    /// Opaque work token issued by Rust for this window host. Only Rust decides
    /// whether a captured token is still current (lock, departure, new host).
    private var generation: KlWorkToken {
        var token = KlWorkToken()
        _ = kl_window_work_token(host, &token)
        return token
    }
    private func isCurrentWork(_ token: KlWorkToken) -> Bool { kl_window_work_current(host, token) == KL_OK }
    // A new file request can supersede a candidate before the session changes.
    private var locationIntent = LocationIntent()
    private var displayVaultName: String?
    private var disposalStarted = false
    private var attachmentRead: NativeFileAccess?
    private var attachmentExportScope: NativeOutputScopeRegistration?
    private var pending = 0
    private let clipboard: any NativeSensitiveClipboard
    private let websiteOpener: any NativeWebsiteOpening
    private enum ClipboardWithdrawalKind: Hashable { case session, source }
    private enum ClipboardWithdrawalReceipt: Equatable {
        case session(host: UInt64, handle: UInt64, epoch: UInt64)
        case source(host: UInt64)

        var kind: ClipboardWithdrawalKind {
            switch self {
            case .session: return .session
            case .source: return .source
            }
        }
    }
    private var clipboardWithdrawals: [ClipboardWithdrawalKind: (receipt: ClipboardWithdrawalReceipt, ticket: UUID)] = [:]
    private var clipboardContext = UUID().uuidString
    private var clipboardNoticeSeconds: Int? {
        switch clipboard.ownership {
        case .unowned: return nil
        case .expiredAndCleared: return 0
        case .owned(let deadline):
            let remaining = deadline.timeIntervalSinceNow
            return remaining > 0 ? Int(exactly: ceil(remaining)) : nil
        }
    }

    @discardableResult
    private func clearClipboard() -> Bool { clipboard.clear() }
    private func revokePrivacyContext() {
        clipboardContext = UUID().uuidString
        revokeInputs()
        channel?.invokeMethod("clipboardContextChanged", arguments: nil)
    }

    init(messenger: FlutterBinaryMessenger, applicationWindow: any NativeApplicationWindowAccess,
         filePicker: any NativeFilePicking, directoryGrants: any NativeDirectoryWriteGrantAccess,
         fileBookmarks: any NativeFileBookmarkAccess,
         applicationEvents: any NativeApplicationEvents,
         clipboard: any NativeSensitiveClipboard, websiteOpener: any NativeWebsiteOpening,
         qrImages: QRCodeImageBridge, workspaceStorage: any NativeWorkspaceStorageAccess,
         browserSessions: any NativeBrowserSessionRouting,
         biometricCapabilities: any NativeBiometricCapabilityCalls,
         protectedKeychain: any NativeProtectedKeychainProviding,
         revokeInputs: @escaping () -> Void = {}) {
        self.browserSessions = browserSessions
        self.applicationWindow = applicationWindow
        self.filePicker = filePicker
        self.directoryGrants = directoryGrants
        self.fileBookmarks = fileBookmarks
        self.clipboard = clipboard
        self.websiteOpener = websiteOpener
        self.qrImages = qrImages
        self.workspaceStorage = workspaceStorage
        self.biometricCapabilities = biometricCapabilities
        self.protectedKeychain = protectedKeychain
        self.revokeInputs = revokeInputs
        systemLockChannel = FlutterEventChannel(name: "dev.keeplune/session-lock", binaryMessenger: messenger)
        channel = FlutterMethodChannel(name: "dev.keeplune/core", binaryMessenger: messenger)
        systemLockChannel.setStreamHandler(systemLockStream)
        unsubscribeApplicationEvents = applicationEvents.subscribe { [weak self] event in
            guard let self, !self.disposalStarted else { return }
            switch event {
            case .systemLock: self.systemLock()
            case .termination: self.disposeWindow()
            case .inputActivity(let uptime): self.reportWindowActivity(at: uptime)
            case .sessionStatusTick: self.checkSessionStatus()
            }
        }
        channel?.setMethodCallHandler { [weak self] call, result in
            guard let self else { result(FlutterError(code: "closed", message: "应用已关闭", details: nil)); return }
            self.handle(call, result)
        }
    }
    deinit { disposeWindow() }

    private func disposeWindow() {
        guard !disposalStarted else { return }
        disposalStarted = true
        channel?.setMethodCallHandler(nil)
        systemLockChannel.setStreamHandler(nil)
        systemLockStream.receipts.cancel()
        let unsubscribe = unsubscribeApplicationEvents
        unsubscribeApplicationEvents = nil
        unsubscribe?()
        let effects = ClipboardWithdrawalEffects(self, .source(host: host))
        _ = withExtendedLifetime(effects) {
            kl_scoped_window_destroy(host, ClipboardWithdrawalEffects.perform, Unmanaged.passUnretained(effects).toOpaque())
        }
        host = 0
    }
    private func applyAppearance() {
        applicationWindow.applyAppearance(preferences?.appearance.flatMap(NativeApplicationAppearance.init(rawValue:)))
    }
    private func reportWindowActivity(at now: TimeInterval) {
        guard let token = activeSession, let selectionID else { return }
        if let lastActivityReport, now - lastActivityReport < 0.25 { return }
        lastActivityReport = now
        channel?.invokeMethod("windowActivity", arguments: [
            "selection": selectionID, "handle": token.handle, "epoch": token.epoch,
        ])
    }

    private func checkSessionStatus() {
        guard let token = activeSession else { return }
        var attempted = false
        let status = kl_scoped_reconcile_window_session(host, token, Self.lockEffect,
            Unmanaged.passUnretained(self).toOpaque(), &attempted)
        if attempted { systemLockStream.receipts.record(confirmed: status == KL_OK) }
    }
    private static func checkSavedLocation(_ local: NativeLocalWriteBinding, host: UInt64,
                                          handle: UInt64, epoch: UInt64, revision: UInt64) throws {
        guard local.transportIdentity.host == host, local.acceptsSession(handle: handle, epoch: epoch) else {
            throw FileAccessFailure.revoked
        }
        try local.checkSavedLocation(revision: revision)
    }

    private final class SavedReference {
        let writer: NativeLocalWriteBinding
        let revision: UInt64
        let workspace: NativeRecoveryWorkspace
        let identity: Data
        let url: URL
        let fileBookmarks: any NativeFileBookmarkAccess
        var previous: NativeRecoveryWorkspace.LocationSnapshot?
        var bookmark: Data?
        var failure: Error?

        init(_ writer: NativeLocalWriteBinding, revision: UInt64, workspace: NativeRecoveryWorkspace, identity: Data, url: URL, fileBookmarks: any NativeFileBookmarkAccess) {
            self.writer = writer; self.revision = revision; self.workspace = workspace; self.identity = identity; self.url = url
            self.fileBookmarks = fileBookmarks
        }

        func perform(_ step: UInt32, _ facts: UnsafeMutablePointer<KlGrantFacts>) throws {
            switch step {
            case UInt32(KL_REF_READ_LOCATION):
                previous = try workspace.location(sourceID: identity)
                facts.pointee.filename_matches = previous?.location.filename == url.lastPathComponent
            case UInt32(KL_REF_LOOKUP):
                let observed = try workspace.resolveIdentity(url, create: false, publication: nil)
                _ = withUnsafeMutableBytes(of: &facts.pointee.identity) { observed.copyBytes(to: $0) }
            case UInt32(KL_REF_REFRESH):
                bookmark = try writer.savedFileBookmark(for: url)
            case UInt32(KL_REF_RESOLVE):
                guard let bookmark else { throw FileAccessFailure.invalidGrant }
                let read = try fileBookmarks.resolve(bookmark)
                facts.pointee.stale = read.stale
                facts.pointee.filename_matches = read.url.standardizedFileURL == url.standardizedFileURL
            case UInt32(KL_REF_REMEMBER):
                guard let previous, let bookmark else { throw FileAccessFailure.invalidGrant }
                try workspace.refreshReadReference(sourceID: identity, bookmark: bookmark, replacing: previous.version,
                    publication: { action in try self.writer.publishSavedLocation(revision: self.revision, action: action) })
            default: throw FileAccessFailure.invalidGrant
            }
        }

        func refresh() throws -> Data {
            guard identity.count == 32 else { throw FileAccessFailure.invalidGrant }
            let status = withExtendedLifetime(self) {
                identity.withUnsafeBytes { id in
                    kl_refresh_saved_reference(id.bindMemory(to: UInt8.self).baseAddress, { raw, step, facts in
                        guard let raw, let facts else { return UInt32(KL_REF_INVALID) }
                        let state = Unmanaged<SavedReference>.fromOpaque(raw).takeUnretainedValue()
                        do { try state.perform(step, facts); return UInt32(KL_REF_OK) }
                        catch { state.failure = error; return UInt32(KL_REF_OTHER) }
                    }, Unmanaged.passUnretained(self).toOpaque())
                }
            }
            if let failure { throw failure }
            switch status {
            case UInt32(KL_REF_OK):
                guard let bookmark else { throw FileAccessFailure.invalidGrant }
                return bookmark
            case UInt32(KL_REF_CONFLICT): throw FileAccessFailure.conflict
            case UInt32(KL_REF_STALE): throw FileAccessFailure.staleBookmark
            default: throw FileAccessFailure.unavailable
            }
        }
    }

    private func systemLock() {
        let status = sessionLock()
        systemLockStream.receipts.record(confirmed: status == KL_OK)
    }

    private enum FlutterUnlockScopeError: Error { case recoveryPermission }


    private func originalFileAccess(sourceID: Data, requireWritable: Bool) -> NativeVaultWriteAccess? {
        let directory: (NativeWriteDirectoryAccess, WriteDirectoryCapability)?
        if let writes = writeAccess, let grant = writeCapability, writes.isCurrent(grant) {
            directory = (writes, grant)
        } else {
            directory = nil
        }
        let file: (NativeFileAccess, FileCapability)?
        if let access, let readCapability, (try? access.checkCurrent(readCapability)) != nil {
            file = (access, readCapability)
        } else {
            file = nil
        }
        let chosen = kl_scoped_choose_original_file(directory != nil, file != nil, selectedFileWritable, requireWritable)
        switch chosen {
        case UInt32(KL_ORIGINAL_FILE_DIRECTORY):
            return directory.map { .directory($0.0, $0.1) }
        case UInt32(KL_ORIGINAL_FILE_SELECTED):
            return file.map { .selectedFile($0.0, $0.1, sourceID: sourceID) }
        default:
            return nil
        }
    }

    private func withUnlockFileScope(
        _ args: [String: Any], _ result: FlutterResult,
        prepare: (String, UInt64, String, Bool, (() throws -> NativeRestoreScopeRegistration)?) throws -> [String: Any]
    ) {
        guard admitSessionGrants(result) else { return }
        guard Set(args.keys) == Set(["selection", "attempt", "requireWrite"]),
              args["selection"] as? String == selectionID, let selectionID, let source = binding,
              let ticket = args["attempt"] as? String, !ticket.isEmpty, ticket.utf8.count <= 128,
              let requireWrite = args["requireWrite"] as? Bool,
              activeSession == nil, local == nil else {
            result(FlutterError(code: "stale", message: "密码库已切换，请重新打开", details: nil))
            return
        }
        guard let recovery = workspace, let id = sourceID, let url = vaultURL else {
            result(FlutterError(code: "recovery_unavailable", message: "无法检查此前保留的修改，请重新打开密码库", details: nil))
            return
        }
        let register: (() throws -> NativeRestoreScopeRegistration)?
        if let original = originalFileAccess(sourceID: id, requireWritable: true) {
            register = {
                try NativeRestoreScopeRegistration(host: source.host, source: source.source, sourceID: id,
                    name: url.lastPathComponent, original: original,
                    recoveryAccess: recovery.recoveryAccess, recovery: recovery.recovery)
            }
        } else {
            register = nil
        }
        do {
            var fields = try prepare(selectionID, source.source, ticket, requireWrite, register)
            fields["host"] = host
            fields["source"] = source.source
            fields["selection"] = selectionID
            fields["ticket"] = ticket
            result(fields)
        } catch FlutterUnlockScopeError.recoveryPermission {
            result(FlutterError(code: "stale", message: "请重新打开密码库并确认恢复权限", details: nil))
        } catch {
            result(failure(error))
        }
    }

    private func respondScopeWithdrawal(_ status: UInt32, _ result: FlutterResult) {
        if status == KL_OK || status == KL_INVALID_HANDLE {
            result(status == KL_OK)
        } else {
            result(failure(NativeCoreFailure(status: status)))
        }
    }

    private func failure(_ error: Error) -> FlutterError {
        if let error = error as? NativeWebsiteFailure {
            let message: String
            switch error {
            case .invalidAddress: message = "请先填写完整有效的 http:// 或 https:// 网址"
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
            case .permissionDenied: message = "无法访问文件，请重新选择"
            case .staleBookmark: message = "文件访问已失效，请重新选择密码库"
            case .resourceLimit: message = "文件超过当前资源限制"
            case .conflict: message = "文件读取期间发生变化，请重新打开"
            case .revoked: message = "打开密码库的操作已取消，请重试"
            case .invalidGrant: message = "文件访问已失效，请重新选择密码库"
            case .notFound: message = "找不到密码库文件，请重新选择"
            case .unavailable: message = "无法读取所选密码库，请重新选择"
            }
            if e == .revoked {
                return FlutterError(code: "cancelled", message: message, details: nil)
            }
            return FlutterError(code: "file_access", message: message,
                details: ["canReselect": e != .resourceLimit && e != .conflict,
                          "fileReason": String(describing: e)])
        }
        return FlutterError(code: "unavailable", message: "无法完成操作", details: nil)
    }

    private func replaceLocationIntent() throws -> LocationIntent {
        let release = openCandidate.map { CandidateRelease(self, $0) }
        var ticket: UInt64 = 0
        let status = withExtendedLifetime(release) {
            kl_scoped_replace_selection(locationIntent.ticket, openCandidate?.intent.ticket ?? 0,
                Self.releaseCandidate, release.map { Unmanaged.passUnretained($0).toOpaque() }, &ticket)
        }
        guard status == KL_OK else { throw NativeCoreFailure(status: status) }
        let intent = LocationIntent(ticket: ticket)
        locationIntent = intent
        return intent
    }

    private func invalidateLocationIntent() -> UInt32 {
        do { _ = try replaceLocationIntent(); return UInt32(KL_OK) }
        catch let error as NativeCoreFailure { return error.status }
        catch { return UInt32(KL_INTERNAL) }
    }

    @discardableResult
    private func reset(_ mode: UInt32) -> UInt32 {
        sourceDeparture(selectionID, mode)
    }

    private func sourceDeparture(_ selection: String?, _ mode: UInt32) -> UInt32 {
        var notify = false
        let effects = ClipboardWithdrawalEffects(self, .source(host: host))
        let status = withExtendedLifetime(effects) {
            Array((selection ?? "").utf8).withUnsafeBufferPointer {
                kl_scoped_source_departure(host, $0.baseAddress, $0.count, mode,
                    ClipboardWithdrawalEffects.perform, Unmanaged.passUnretained(effects).toOpaque(), &notify)
            }
        }
        if notify, let selection {
            channel?.invokeMethod("sourceInvalidated", arguments: ["selection": selection, "preserveTransfer": false])
        }
        return status
    }

    private func clearPlatformSelection() {
        clearSessionPresentation()
        dropSource()
    }

    private func dropSource() {
        closeSourceCapabilities()
        vaultURL = nil; readCapability = nil; readBookmark = nil; local = nil; selectionID = nil
    }

    private func closeSourceCapabilities() {
        access?.shutdown(); access = nil; binding = nil
        writeAccess?.shutdown(); writeAccess = nil; writeCapability = nil; selectedFileWritable = false
        workspace?.recoveryAccess.shutdown(); workspace = nil; sourceID = nil
    }

    private func retrySourceRetirement(_ selection: String?) -> UInt32 {
        sourceDeparture(selection, UInt32(KL_DEPART_RETRY))
    }

    private func finishPendingSelectionRevocation() throws {
        let status = retrySourceRetirement(nil)
        guard status == KL_OK else { throw NativeCoreFailure(status: status) }
    }

    /// A failed unregister keeps its exact native owner available to retry.
    private func withdraw<T>(_ resource: inout T?, _ close: (T) -> UInt32) -> UInt32 {
        guard let value = resource else { return UInt32(KL_OK) }
        let status = kl_scoped_release_status(close(value))
        if status == KL_OK { resource = nil }
        return status
    }

    private func requireWithdrawal(_ status: UInt32) throws {
        guard status == KL_OK else { throw NativeCoreFailure(status: status) }
    }

    @discardableResult
    private func closeUnlockFileScope(requiresWrite: Bool? = nil) -> UInt32 {
        if let requiresWrite, unlockFileScope?.requiresWrite != requiresWrite { return UInt32(KL_OK) }
        return withdraw(&unlockFileScope) { $0.close() }
    }

    @discardableResult
    private func closeCreationScope() -> UInt32 {
        guard let choice = creationSelection else { return UInt32(KL_OK) }
        let status = endCreation(choice)
        return status == KL_INVALID_HANDLE ? UInt32(KL_OK) : status
    }

    private func clearSessionPresentation() {
        revokePrivacyContext()
        interfaceBlocked = false
        quickUnlockPresentation = .empty

        clearHistoryPresentation()
        activeSession = nil
        displayVaultName = nil
    }

    // Locking hides the session but keeps the selected source, read bookmark,
    // and write authorization available for a same-file unlock. Exact receipt
    // withdrawal must leave a separate create-location intent alone.
    private func sessionLock() -> UInt32 {
        kl_scoped_window_lock(host, true, Self.lockEffect, Unmanaged.passUnretained(self).toOpaque())
    }

    private func admitSessionGrants(_ result: FlutterResult) -> Bool {
        let status = kl_scoped_session_admission(host)
        guard status == KL_OK else {
            result(failure(NativeCoreFailure(status: status)))
            return false
        }
        return true
    }

    private static let lockEffect: KlWindowLockEffect = { raw, step in
        guard let raw else { return UInt32(KL_INVALID_ARGUMENT) }
        let owner = Unmanaged<CoreBridge>.fromOpaque(raw).takeUnretainedValue()
        switch step {
        case UInt32(KL_LOCK_SELECTION): return owner.invalidateLocationIntent()
        case UInt32(KL_LOCK_RECOVERY_CLEANUP): return owner.withdraw(&owner.recoveryCleanupCapability) { $0.scope.close() }
        case UInt32(KL_LOCK_ORDINARY_UNLOCK): return owner.closeUnlockFileScope(requiresWrite: false)
        case UInt32(KL_LOCK_RECOVERY_READ): return owner.withdraw(&owner.recoveryReadScope) { $0.close() }
        case UInt32(KL_LOCK_EDITING_AUTHORIZATION): return owner.withdraw(&owner.editingAuthorizationSelection) { $0.close() }
        case UInt32(KL_LOCK_ATTACHMENT_READ): owner.attachmentRead?.shutdown(); owner.attachmentRead = nil
        case UInt32(KL_LOCK_ATTACHMENT_OUTPUT): return owner.withdraw(&owner.attachmentExportScope) { $0.close() }
        case UInt32(KL_LOCK_INVALIDATE_WORK): break // Rust advanced the work generation itself.
        case UInt32(KL_LOCK_RESTORE_SCOPE): return owner.closeUnlockFileScope(requiresWrite: true)
        case UInt32(KL_LOCK_CREATION_SCOPE): return owner.closeCreationScope()
        case UInt32(KL_LOCK_HIDE_SESSION): owner.clearSessionPresentation(); owner.local = nil
        case UInt32(KL_LOCK_CLIPBOARD): return owner.clearClipboard() ? UInt32(KL_OK) : UInt32(KL_COMMIT_UNCERTAIN)
        case UInt32(KL_LOCK_DROP_SOURCE): owner.dropSource()
        default: return UInt32(KL_INVALID_ARGUMENT)
        }
        return UInt32(KL_OK)
    }

    private final class ClipboardWithdrawalEffects {
        // Rust borrows the effects synchronously, including during window disposal.
        let owner: Unmanaged<CoreBridge>
        let receipt: ClipboardWithdrawalReceipt
        let clipboardTicket: UUID

        init(_ owner: CoreBridge, _ receipt: ClipboardWithdrawalReceipt) {
            self.owner = Unmanaged.passUnretained(owner)
            self.receipt = receipt
            if let previous = owner.clipboardWithdrawals[receipt.kind], previous.receipt == receipt {
                clipboardTicket = previous.ticket
            } else {
                clipboardTicket = owner.clipboard.ownershipTicket
            }
        }

        static let perform: KlWindowLockEffect = { raw, step in
            guard let raw else { return UInt32(KL_INVALID_ARGUMENT) }
            let effects = Unmanaged<ClipboardWithdrawalEffects>.fromOpaque(raw).takeUnretainedValue()
            let owner = effects.owner.takeUnretainedValue()
            if step == UInt32(KL_LOCK_CLIPBOARD) {
                if owner.clipboard.clear(ownedBy: effects.clipboardTicket) {
                    owner.clipboardWithdrawals[effects.receipt.kind] = nil
                    return UInt32(KL_OK)
                }
                owner.clipboardWithdrawals[effects.receipt.kind] = (effects.receipt, effects.clipboardTicket)
                return UInt32(KL_COMMIT_UNCERTAIN)
            }
            return CoreBridge.lockEffect(Unmanaged.passUnretained(owner).toOpaque(), step)
        }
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
                guard self.isCurrentWork(started) else {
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
        try requireWithdrawal(kl_scoped_session_admission(host))
        guard attachmentSessionIsCurrent(value.token.handle, value.token.epoch) else { throw FileAccessFailure.revoked }
        try requireWithdrawal(kl_window_session_adopt(host, value.token))
        local = value.local
        activeSession = value.token
        lastActivityReport = nil
    }

    /// Picker text is UI copy sent by Flutter; absent text shows the system default.
    private static func prompt(_ args: [String: Any]) -> (title: String, message: String) {
        let prompt = args["prompt"] as? [String: Any]
        return (prompt?["title"] as? String ?? "", prompt?["message"] as? String ?? "")
    }

    private func select(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard Set(args.keys) == Set(["selection", "prompt"]),
              args["selection"] is NSNull || args["selection"] is String,
              args["selection"] as? String == selectionID else {
            result(FlutterError(code: "stale", message: "操作已失效，请重试", details: nil)); return
        }
        let prompt = Self.prompt(args)
        do {
            try finishPendingSelectionRevocation()
            let intent = try replaceLocationIntent()
            let started = generation
            guard let url = try filePicker.choose(.file, title: prompt.title, message: prompt.message,
                                                  initialDirectory: nil) else { result(nil); return }
            guard isCurrentWork(started), locationIntent === intent else { throw FileAccessFailure.revoked }
            let bookmark = try NativeRecoveryWorkspace.issueFileReference(fileBookmarks, for: url, writableEligible: true)
            prepareLocation(url: url, bookmark: bookmark, intent: intent, result: result)
        } catch { result(failure(error)) }
    }

    private final class CandidateRelease {
        let owner: CoreBridge
        let candidate: OpenCandidate
        init(_ owner: CoreBridge, _ candidate: OpenCandidate) { self.owner = owner; self.candidate = candidate }

        func perform(_ step: UInt32) -> UInt32 {
            switch step {
            case UInt32(KL_SELECTION_CLOSE_CREATION):
                guard let choice = candidate.creation?.choice, owner.creationSelection === choice else { return UInt32(KL_OK) }
                return owner.endCreation(choice)
            case UInt32(KL_SELECTION_DROP_GRANTS):
                candidate.revoke()
                return UInt32(KL_OK)
            case UInt32(KL_SELECTION_RETIRED):
                if owner.openCandidate === candidate { owner.openCandidate = nil }
                return UInt32(KL_OK)
            default: return UInt32(KL_INVALID_ARGUMENT)
            }
        }
    }

    private static let releaseCandidate: @convention(c) (UnsafeMutableRawPointer?, UInt32) -> UInt32 = { raw, step in
        guard let raw else { return UInt32(KL_INVALID_ARGUMENT) }
        return Unmanaged<CandidateRelease>.fromOpaque(raw).takeUnretainedValue().perform(step)
    }

    @discardableResult
    private func discardOpenCandidate(_ candidate: OpenCandidate) -> UInt32 {
        let release = CandidateRelease(self, candidate)
        return withExtendedLifetime(release) {
            kl_scoped_selection_finish(candidate.intent.ticket, UInt32(KL_OK), Self.releaseCandidate, Unmanaged.passUnretained(release).toOpaque())
        }
    }

    @discardableResult
    private func endCreation(_ choice: CreationSelection) -> UInt32 {
        let status = choice.close()
        if (status == KL_OK || status == KL_INVALID_HANDLE), creationSelection === choice { creationSelection = nil }
        return status
    }

    private func prepareLocation(url: URL, bookmark: Data, expectedSource: Data? = nil,
                                 intent: LocationIntent,
                                 result: @escaping FlutterResult) {
        do {
            let candidate = try OpenCandidate(url: url, bookmark: bookmark, creation: nil, intent: intent, fileBookmarks: fileBookmarks, workspaceStorage: workspaceStorage)
            guard locationIntent === intent, openCandidate == nil else { throw FileAccessFailure.revoked }
            openCandidate = candidate
            let finish: FlutterResult = { value in
                let release = CandidateRelease(self, candidate)
                let status = withExtendedLifetime(release) {
                    kl_scoped_prepared_selection(intent.ticket, !(value is FlutterError),
                        Self.releaseCandidate, Unmanaged.passUnretained(release).toOpaque())
                }
                result(status == KL_OK ? value : self.failure(NativeCoreFailure(status: status)))
            }
            work(finish, publish: { payload in
                guard self.locationIntent === intent, self.openCandidate === candidate else {
                    throw FileAccessFailure.revoked
                }
                guard let prepared = payload as? PreparedOpen else { throw FileAccessFailure.unavailable }
                candidate.prepared = prepared
                return candidate.transport
            }) {
                try intent.inspect(candidate, expected: expectedSource)
            }
        } catch {
            result(failure(error))
        }
    }

    private func bindQuickUnlockSource(host: UInt64, source: UInt64, identity: Data,
                                       workspace: NativeRecoveryWorkspace) throws {
        guard identity.count == 32 else { throw FileAccessFailure.invalidGrant }
        try protectedKeychain.withCallbacks { callbacks in
            try workspace.withQuickUnlockDirectories { journal, configuration in
                let status = identity.withUnsafeBytes { bytes in
                    kl_quick_source_bind_platform(host, source, bytes.bindMemory(to: UInt8.self).baseAddress,
                                                  journal, configuration, &callbacks)
                }
                guard status == KL_OK else { throw NativeCoreFailure(status: status) }
            }
        }
    }

    private final class SelectionAccess {
        let owner: CoreBridge
        let candidate: OpenCandidate
        let prepared: PreparedOpen
        let previousHost: UInt64
        let previousSelection: String?
        var source: NativeReadSourceBinding?
        var previous: NativeRecoveryWorkspace.LocationSnapshot?
        var restored: RestoredSelectionWriter?
        var restoredLocation: NewLocation?
        var failure: (status: UInt32, error: Error)?

        init(owner: CoreBridge, candidate: OpenCandidate, prepared: PreparedOpen) {
            self.owner = owner
            self.candidate = candidate
            self.prepared = prepared
            previousHost = owner.host
            previousSelection = owner.selectionID
        }

        private func probe() -> Bool {
            candidate.readAccess.canOpenForWriting(candidate.readCapability, matching: prepared.snapshot.observation)
        }

        func perform(_ step: UInt32, host: UInt64, facts: UnsafeMutablePointer<KlSelectionAccessFacts>) throws {
            let workspace = prepared.workspace
            switch step {
            case UInt32(KL_SELECTION_CLOSE_CREATION), UInt32(KL_SELECTION_DROP_GRANTS), UInt32(KL_SELECTION_RETIRED):
                let status = DispatchQueue.main.sync { CandidateRelease(owner, candidate).perform(step) }
                guard status == KL_OK else { throw NativeCoreFailure(status: status) }
            case UInt32(KL_SELECTION_RELEASE_CREATION):
                try DispatchQueue.main.sync {
                    // Rust checked the selection is still current before this step.
                    if let choice = candidate.creation?.choice, owner.creationSelection !== choice {
                        throw FileAccessFailure.revoked
                    }
                    let status = owner.closeCreationScope()
                    guard status == KL_OK else { throw NativeCoreFailure(status: status) }
                }
            case UInt32(KL_SELECTION_SOURCE):
                let binding = try NativeReadSourceBinding(host: host, access: candidate.readAccess, capability: candidate.readCapability)
                _ = try binding.publishInitialSnapshot(prepared.snapshot)
                source = binding
                facts.pointee.source = binding.source
            case UInt32(KL_SELECTION_READ_LOCATION):
                previous = try workspace.location(sourceID: prepared.id)
                facts.pointee.available = previous?.location.writeDirectoryBookmark != nil
            case UInt32(KL_SELECTION_STORE_LOCATION):
                try workspace.recordOpenedFile(sourceID: prepared.id, filename: candidate.url.lastPathComponent,
                    readBookmark: candidate.bookmark, selectedDirectoryBookmark: candidate.selectedWrites?.bookmark.storedData(),
                    replacing: previous?.version,
                    publication: { try self.candidate.intent.publish(candidateHost: host, $0) })
            case UInt32(KL_SELECTION_ATTACH_AUTH):
                guard let source else { throw FileAccessFailure.invalidGrant }
                try owner.bindQuickUnlockSource(host: host, source: source.source, identity: prepared.id, workspace: workspace)
            case UInt32(KL_SELECTION_RESTORE_WRITER):
                guard let data = previous?.location.writeDirectoryBookmark else { throw FileAccessFailure.invalidGrant }
                restoredLocation = try? owner.restoreSelectionWriter(data, for: candidate.url)
                restored = restoredLocation.map(RestoredSelectionWriter.init)
                facts.pointee.available = restoredLocation != nil
            case UInt32(KL_SELECTION_PROBE_SCOPED):
                guard let writer = candidate.selectedWrites ?? restoredLocation else { throw FileAccessFailure.invalidGrant }
                let observed = try? writer.access.withDirectory(writer.capability) { _ in self.probe() }
                facts.pointee.available = observed != nil
                facts.pointee.writable = observed ?? false
            case UInt32(KL_SELECTION_PROBE_DIRECT):
                facts.pointee.writable = probe()
            case UInt32(KL_SELECTION_PUBLISH):
                let writable = facts.pointee.writable
                try DispatchQueue.main.sync {
                    guard let source else { throw FileAccessFailure.revoked }
                    try candidate.intent.commit(source: source.source, replacing: owner)
                    owner.clearPlatformSelection()
                    owner.host = host
                    owner.selectionID = candidate.selection
                    candidate.transferGrants()
                    owner.access = candidate.readAccess
                    owner.binding = source
                    owner.readCapability = candidate.readCapability
                    owner.vaultURL = candidate.url
                    owner.readBookmark = candidate.bookmark
                    let writes = candidate.selectedWrites ?? restored?.take()
                    if writable, let writes {
                        owner.writeAccess = writes.access
                        owner.writeCapability = writes.capability
                    } else {
                        writes?.access.shutdown()
                        owner.writeAccess = owner.directoryGrants.makeAccess()
                        owner.writeCapability = nil
                    }
                    owner.selectedFileWritable = writable
                    owner.workspace = workspace
                    owner.sourceID = prepared.id
                    if let previousSelection {
                        owner.channel?.invokeMethod("sourceInvalidated", arguments: [
                            "selection": previousSelection, "preserveTransfer": true,
                        ])
                    }
                }
            default:
                throw FileAccessFailure.invalidGrant
            }
        }

        func activate(capacity: Bool) -> UInt32 {
            let creation = candidate.creation
            return kl_scoped_selection_activate(candidate.intent.ticket, previousHost, capacity,
                creation?.choice.scope.host ?? 0, creation?.request ?? 0, creation?.choice.scope.registration ?? 0,
                { raw, step, host, facts in
                    guard let raw, let facts else { return UInt32(KL_INVALID_ARGUMENT) }
                    let access = Unmanaged<SelectionAccess>.fromOpaque(raw).takeUnretainedValue()
                    do {
                        try access.perform(step, host: host, facts: facts)
                        return UInt32(KL_OK)
                    } catch {
                        let status = (error as? NativeCoreFailure)?.status ?? UInt32(KL_STORAGE_UNAVAILABLE)
                        access.failure = (status, error)
                        return status
                    }
                }, Unmanaged.passUnretained(self).toOpaque())
        }
    }

    private func commitSelection(_ selection: String, _ result: @escaping FlutterResult) {
        guard let candidate = openCandidate, candidate.selection == selection,
              let prepared = candidate.prepared else { result(false); return }
        let capacity = pending < 4
        candidate.prepared = nil
        let access = SelectionAccess(owner: self, candidate: candidate, prepared: prepared)
        pending += 1
        queue.async {
            let status = access.activate(capacity: capacity)
            DispatchQueue.main.async {
                self.pending -= 1
                if status == KL_OK {
                    result(self.selectionID == selection)
                } else if !capacity && status == KL_RESOURCE_LIMIT {
                    result(FlutterError(code: "busy", message: "请等待当前操作完成", details: nil))
                } else if status == KL_STALE_EPOCH {
                    result(self.failure(FileAccessFailure.revoked))
                } else {
                    let error = access.failure.flatMap { $0.status == status ? $0.error : nil }
                    result(self.failure(error ?? NativeCoreFailure(status: status)))
                }
            }
        }
    }

    var hasActiveSession: Bool { activeSession != nil }

    var representedVaultName: String? { activeSession == nil ? nil : displayVaultName }
    var canUseCommands: Bool { !interfaceBlocked }
    var canSearch: Bool {
        guard let token = activeSession else { return false }
        return attachmentSessionIsCurrent(token.handle, token.epoch)
    }
    var documentEdited: Bool { commandAvailability.documentEdited }
    func requestEditingCommand(_ name: String) {
        channel?.invokeMethod("editingCommand", arguments: ["action": name, "context": clipboardContext])
    }
    private func clearHistoryPresentation() {
        commandAvailability.clear()
        historyUndoTitle = nil; historyRedoTitle = nil
        entryActionStamp = nil
    }
    func historyMenuEnabled(redo: Bool) -> Bool {
        commandIsEnabled(redo ? "redoRequested" : "undoRequested")
    }
    func historyMenuTitle(redo: Bool) -> String? { redo ? historyRedoTitle : historyUndoTitle }
    private func commandStamp() -> [String: Any] {
        var stamp: [String: Any] = ["selection": NSNull(), "handle": NSNull(), "epoch": NSNull()]
        if let selectionID { stamp["selection"] = selectionID }
        if let activeSession { stamp["handle"] = activeSession.handle; stamp["epoch"] = activeSession.epoch }
        return stamp
    }
    func requestHistoryCommand(redo: Bool) {
        guard historyMenuEnabled(redo: redo) else { return }
        channel?.invokeMethod(redo ? "redoRequested" : "undoRequested", arguments: commandStamp())
    }
    func entryMenuEnabled(recycle: Bool) -> Bool {
        // The stamp is published only with an accepted, unblocked Flutter snapshot.
        entryActionStamp != nil &&
            commandIsEnabled(recycle ? "recycleSelectionRequested" : "entryEditRequested")
    }
    func requestEntryCommand(recycle: Bool) {
        guard entryMenuEnabled(recycle: recycle), let stamp = entryActionStamp,
              let activeSession, let selectionID,
              attachmentSessionIsCurrent(activeSession.handle, activeSession.epoch) else { return }
        channel?.invokeMethod(recycle ? "recycleSelectionRequested" : "entryEditRequested", arguments: [
            "selection": selectionID, "handle": activeSession.handle,
            "epoch": activeSession.epoch, "entryActionStamp": stamp
        ])
    }
    func commandIsEnabled(_ name: String) -> Bool { commandAvailability.isEnabled(name) }
    enum QuickUnlockEvent: String {
        case change = "quickUnlockRequested"
        case refresh = "quickUnlockRefreshRequested"
    }
    func requestQuickUnlockEvent(_ event: QuickUnlockEvent, arguments: Any? = nil, result: FlutterResult? = nil) {
        guard let channel else { result?(false); return }
        channel.invokeMethod(event.rawValue, arguments: arguments, result: result)
    }
    func requestAction(_ name: String) {
        guard commandIsEnabled(name) else { return }
        channel?.invokeMethod(name, arguments: commandStamp())
    }
    func requestClose(conflictExit: Bool, _ completion: @escaping (Bool) -> Void) {
        guard !closePending, let channel else { completion(false); return }
        let started = generation
        let intent = locationIntent
        let handle = activeSession?.handle
        let epoch = activeSession?.epoch
        closePending = true
        var retiredGeneration: KlWorkToken?
        var retiredIntent: LocationIntent?
        closeWithdrawal = { [weak self] in
            guard let self, self.isCurrentWork(started), self.locationIntent === intent,
                  self.presents(handle, epoch) else {
                return false
            }
            let status = self.reset(UInt32(KL_DEPART_WINDOW_CLOSE))
            guard status == KL_OK else {
                self.systemLockStream.receipts.record(confirmed: false)
                return false
            }
            retiredGeneration = self.generation
            retiredIntent = self.locationIntent
            return true
        }
        var arguments = commandStamp()
        arguments["conflictExit"] = conflictExit
        channel.invokeMethod("requestClose", arguments: arguments) { value in
            self.closePending = false
            self.closeWithdrawal = nil
            if (value as AnyObject?) === FlutterMethodNotImplemented {
                guard self.isCurrentWork(started), self.locationIntent === intent else {
                    completion(false)
                    return
                }
                let effects = ClipboardWithdrawalEffects(self, .source(host: self.host))
                let status = withExtendedLifetime(effects) {
                    kl_close_startup_window(self.host, conflictExit, self.workspacePresented,
                        self.selectionID != nil || self.openCandidate != nil || self.activeSession != nil,
                        ClipboardWithdrawalEffects.perform, Unmanaged.passUnretained(effects).toOpaque())
                }
                completion(status == KL_OK)
                return
            }
            completion(value as? Bool == true &&
                retiredGeneration.map(self.isCurrentWork) == true && retiredIntent === self.locationIntent)
        }
    }

    private func selectVaultWriteScope(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard args["selection"] as? String == selectionID, let selectionID,
              editingAuthorizationSelection == nil,
              let url = vaultURL, let workspace, let sourceID, let writes = writeAccess,
              let source = binding else {
            result(FlutterError(code: "stale", message: "密码库已切换，请重新打开后重试", details: nil)); return
        }
        let token: KlSessionToken?
        let keys = Set(args.keys)
        if keys == Set(["selection", "host", "handle", "epoch"]) {
            guard args["host"] as? UInt64 == host,
                  let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
                  presents(handle, epoch),
                  attachmentSessionIsCurrent(handle, epoch) else {
                result(FlutterError(code: "stale", message: "操作已失效，请重新解锁密码库", details: nil)); return
            }
            token = KlSessionToken(handle: handle, epoch: epoch)
        } else {
            guard keys == Set(["selection"]), activeSession == nil, local == nil else {
                result(FlutterError(code: "stale", message: "请重新检查密码库状态", details: nil)); return
            }
            token = nil
        }
        let previous = local, previousGrant = writeCapability, started = generation
        if let previous {
            let identity = previous.transportIdentity
            guard let token, identity.host == host, sameSession(identity.handle, identity.epoch, token) else {
                result(FlutterError(code: "stale", message: "操作已失效，请重新解锁密码库", details: nil)); return
            }
        }
        // Reuse only a persisted explicit directory grant, never derive parent
        // authority from the selected file's read bookmark. Each attempt gets a
        // fresh capability so cancellation cannot revoke the current writer.
        do {
            guard pending < 4 else {
                result(FlutterError(code: "busy", message: "请等待当前操作完成", details: nil)); return
            }
            guard let stored = try workspace.location(sourceID: sourceID)?.location.writeDirectoryBookmark else {
                throw FileAccessFailure.unavailable
            }
            let bookmark = try directoryGrants.restoreBookmark(stored)
            let selected = try directoryGrants.regularChildURL(bookmark, filename: url.lastPathComponent)
            guard selected.standardizedFileURL == url.standardizedFileURL else { throw FileAccessFailure.conflict }
            let capability = try writes.openBookmark(bookmark)
            guard isCurrentWork(started) else { writes.revoke(capability); throw FileAccessFailure.revoked }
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
                    // Borrowing the already stored OS grant does not change the locator.
                    let scope = try token.map { _ in
                        try NativeRestoreScopeRegistration(host: source.host, source: source.source, sourceID: sourceID,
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
              sameSession(args["handle"] as? UInt64, args["epoch"] as? UInt64, token),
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
        guard Set(args.keys) == Set(["registration", "complete"]),
              let choice = editingAuthorizationSelection, let scope = choice.scope,
              args["registration"] as? UInt64 == scope.registration else { result(false); return }
        guard let complete = args["complete"] as? Bool else {
            result(failure(NativeCoreFailure(status: UInt32(KL_INVALID_ARGUMENT)))); return
        }
        if complete && !choice.transferred {
            guard let token = choice.token, let candidate = choice.candidate, local === choice.previous,
                  selectionID == choice.selection, binding?.source == choice.source,
                  attachmentSessionIsCurrent(token.handle, token.epoch) else {
                let status = withdraw(&editingAuthorizationSelection) { $0.close() }
                if status == KL_OK { result(false) } else { respondScopeWithdrawal(status, result) }
                return
            }
            candidate.claimEditingOwnership()
            local = candidate
            writeCapability = choice.grant
            choice.transferred = true
            if let old = choice.previousGrant, old != choice.grant { choice.writes.revoke(old) }
        }
        let status = withdraw(&editingAuthorizationSelection) { $0.close() }
        respondScopeWithdrawal(status, result)
    }

    private func creationTransport(_ choice: CreationSelection) -> [String: Any] {
        ["host": choice.scope.host, "registration": choice.scope.registration,
         "selection": choice.selection.map { $0 as Any } ?? NSNull(), "ticket": choice.attempt]
    }
    private func borrowDestination(_ selection: NativeDestinationSelection,
                                   isCurrent: () -> Bool) throws -> NewLocation {
        guard isCurrent() else { throw FileAccessFailure.revoked }
        let access = directoryGrants.makeAccess()
        do {
            let bookmark = try directoryGrants.selectedDirectoryBookmark(selection.directory)
            let capability = try access.openBookmark(bookmark)
            guard isCurrent(), access.isCurrent(capability) else { throw FileAccessFailure.revoked }
            let url = selection.directory.appendingPathComponent(selection.filename, isDirectory: false)
            return NewLocation(url: url, access: access, capability: capability, bookmark: bookmark)
        } catch {
            access.shutdown()
            throw error
        }
    }

    private func prepareCreationScope(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard Set(args.keys) == Set(["host", "selection", "filename", "attempt", "prompt"]),
              let targetHost = args["host"] as? UInt64, targetHost != 0, targetHost != host,
              args["selection"] is NSNull || args["selection"] is String,
              args["selection"] as? String == selectionID,
              let filename = args["filename"] as? String, !filename.isEmpty, filename.utf8.count <= 512,
              let attempt = args["attempt"] as? String, !attempt.isEmpty, attempt.utf8.count <= 128 else {
            result(FlutterError(code: "stale", message: "当前窗口已改变，请重试", details: nil)); return
        }
        let started = generation, selection = selectionID
        do {
            try finishPendingSelectionRevocation()
            guard creationSelection == nil else { throw FileAccessFailure.revoked }
            func isCurrent() -> Bool { isCurrentWork(started) && selectionID == selection && creationSelection == nil }
            let prompt = Self.prompt(args)
            let selected = try filePicker.chooseDestination(suggestedFilename: filename,
                title: prompt.title, message: prompt.message)
            guard isCurrent() else { throw FileAccessFailure.revoked }
            guard let selected else { result(nil); return }
            let location = try borrowDestination(selected, isCurrent: isCurrent)
            do {
                guard isCurrentWork(started), selectionID == selection, creationSelection == nil else { throw FileAccessFailure.revoked }
                let scope = try NativeCreationScopeRegistration(host: targetHost, name: location.url.lastPathComponent,
                    access: location.access, capability: location.capability)
                let choice = CreationSelection(attempt: attempt, selection: selection, generation: started, location: location, scope: scope)
                creationSelection = choice
                result(creationTransport(choice))
            } catch { location.access.shutdown(); throw error }
        } catch { result(failure(error)) }
    }
    private enum CreationGrantSource: String {
        case current, saved, selectedDirectory
    }

    private func renewCreationScope(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard Set(args.keys) == Set(["host", "request", "attempt", "source", "prompt"]),
              let rawSource = args["source"] as? String,
              let source = CreationGrantSource(rawValue: rawSource),
              let choice = creationSelection, args["host"] as? UInt64 == choice.scope.host,
              args["attempt"] as? String == choice.attempt,
              let request = args["request"] as? UInt64, request != 0,
              choice.selection == selectionID, isCurrentWork(choice.generation) else {
            result(FlutterError(code: "stale", message: "创建操作已失效，请重试", details: nil)); return
        }
        do {
            func open(_ bookmark: DirectoryWriteBookmark) throws -> NewLocation {
                let writes = directoryGrants.makeAccess()
                do {
                    let capability = try writes.openBookmark(bookmark)
                    let selected = try directoryGrants.regularChildURL(bookmark, filename: choice.location.url.lastPathComponent)
                    guard selected.standardizedFileURL == choice.location.url.standardizedFileURL else { throw FileAccessFailure.invalidGrant }
                    return NewLocation(url: choice.location.url, access: writes, capability: capability, bookmark: bookmark)
                } catch { writes.shutdown(); throw error }
            }
            let location: NewLocation
            switch source {
            case .current:
                result(choice.location.access.isCurrent(choice.location.capability) ? creationTransport(choice) : nil)
                return
            case .saved:
                do { location = try open(directoryGrants.restoreBookmark(choice.location.bookmark.storedData())) }
                catch let error as FileAccessFailure {
                    let code: String
                    switch error {
                    case .invalidGrant: code = "bookmark_invalid"
                    case .staleBookmark: code = "bookmark_stale"
                    case .permissionDenied: code = "bookmark_denied"
                    case .notFound: code = "bookmark_missing"
                    default: throw error
                    }
                    result(FlutterError(code: code, message: nil, details: nil)); return
                }
            case .selectedDirectory:
                guard creationSelection === choice, isCurrentWork(choice.generation), choice.selection == selectionID else { throw FileAccessFailure.revoked }
                let prompt = Self.prompt(args)
                guard let directory = try filePicker.choose(.directory, title: prompt.title,
                    message: prompt.message,
                    initialDirectory: choice.location.url.deletingLastPathComponent()) else { result(nil); return }
                guard directory.standardizedFileURL == choice.location.url.deletingLastPathComponent().standardizedFileURL else { throw FileAccessFailure.invalidGrant }
                location = try open(directoryGrants.selectedDirectoryBookmark(directory))
            }
            do {
                guard creationSelection === choice, isCurrentWork(choice.generation), choice.selection == selectionID else { throw FileAccessFailure.revoked }
                // Rust retires the previous registration as part of renewal.
                let scope = try NativeCreationScopeRegistration(host: choice.scope.host, request: request, name: location.url.lastPathComponent,
                    access: location.access, capability: location.capability)
                let replacement = CreationSelection(attempt: choice.attempt, selection: choice.selection,
                    generation: choice.generation, location: location, scope: scope)
                creationSelection = replacement
                choice.close(replacedByRust: true)
                result(creationTransport(replacement))
            } catch { location.access.shutdown(); throw error }
        } catch { result(failure(error)) }
    }
    /// Borrows the picker grant and marshals window-owned handles onto main.
    /// Rust verifies the published file and drives lookup, preparation and withdrawal.
    private final class CreatedReadAccess {
        let owner: CoreBridge
        let choice: CreationSelection
        let request: UInt64
        var bookmark: Data?
        var candidate: OpenCandidate?
        var prepared: PreparedOpen?
        var reply: [String: String]?

        init(owner: CoreBridge, choice: CreationSelection, request: UInt64) {
            self.owner = owner
            self.choice = choice
            self.request = request
        }

        private var current: Bool {
            owner.creationSelection === choice && choice.selection == owner.selectionID &&
                owner.isCurrentWork(choice.generation)
        }

        func perform(_ step: UInt32) throws -> UInt32 {
            switch step {
            case UInt32(KL_CREATED_LOOKUP):
                return DispatchQueue.main.sync {
                    guard current else { return UInt32(KL_STALE_EPOCH) }
                    guard choice.transferred else { return UInt32(KL_NOT_FOUND) }
                    guard let found = owner.openCandidate, found.creation?.choice === choice,
                          found.creation?.request == request, found.prepared != nil else {
                        return UInt32(KL_STALE_EPOCH)
                    }
                    reply = found.transport
                    return UInt32(KL_OK)
                }
            case UInt32(KL_CREATED_BOOKMARK):
                bookmark = try choice.location.access.withDirectory(choice.location.capability) { lease in
                    try lease.withDescriptor { _ in
                        try owner.fileBookmarks.issueBookmark(for: choice.location.url, permission: .readOnly)
                    }
                }
            case UInt32(KL_CREATED_BIND):
                try DispatchQueue.main.sync {
                    guard current, !choice.transferred, let bookmark else { throw FileAccessFailure.revoked }
                    let intent = try owner.replaceLocationIntent()
                    let opened = try OpenCandidate(url: choice.location.url, bookmark: bookmark,
                        creation: (choice, request), intent: intent, fileBookmarks: owner.fileBookmarks, workspaceStorage: owner.workspaceStorage)
                    candidate = opened
                    owner.openCandidate = opened
                    choice.transferred = true
                }
            case UInt32(KL_CREATED_INSPECT):
                guard let candidate else { throw FileAccessFailure.revoked }
                prepared = try candidate.intent.inspect(candidate, expected: nil)
            case UInt32(KL_CREATED_PUBLISH):
                try DispatchQueue.main.sync {
                    guard current, let candidate, owner.openCandidate === candidate,
                          candidate.intent === owner.locationIntent, let prepared else { throw FileAccessFailure.revoked }
                    candidate.prepared = prepared
                    reply = candidate.transport
                }
            case UInt32(KL_CREATED_WITHDRAW):
                return DispatchQueue.main.sync {
                    if let candidate { return owner.discardOpenCandidate(candidate) }
                    return owner.endCreation(choice)
                }
            default:
                return UInt32(KL_INVALID_ARGUMENT)
            }
            return UInt32(KL_OK)
        }

        func resolve() throws -> [String: String] {
            let status = kl_scoped_created_location(choice.scope.host, request, choice.scope.registration, { raw, step in
                guard let raw else { return UInt32(KL_INVALID_ARGUMENT) }
                do { return try Unmanaged<CreatedReadAccess>.fromOpaque(raw).takeUnretainedValue().perform(step) }
                catch let error as NativeCoreFailure { return error.status }
                catch FileAccessFailure.revoked { return UInt32(KL_STALE_EPOCH) }
                catch { return UInt32(KL_STORAGE_UNAVAILABLE) }
            }, Unmanaged.passUnretained(self).toOpaque())
            guard status == KL_OK else { throw NativeCoreFailure(status: status) }
            guard let reply else { throw FileAccessFailure.unavailable }
            return reply
        }
    }

    private func activateCreatedVault(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard Set(args.keys) == Set(["host", "request", "registration", "attempt"]),
              let choice = creationSelection, args["host"] as? UInt64 == choice.scope.host,
              args["attempt"] as? String == choice.attempt,
              args["registration"] as? UInt64 == choice.scope.registration,
              let request = args["request"] as? UInt64, request != 0 else {
            result(FlutterError(code: "stale", message: nil, details: nil)); return
        }
        let access = CreatedReadAccess(owner: self, choice: choice, request: request)
        work(result) { try access.resolve() }
    }
    private func attachmentSessionIsCurrent(_ handle: UInt64, _ epoch: UInt64) -> Bool {
        Self.sessionIsCurrent(host: host, handle: handle, epoch: epoch)
    }

    /// Rust decides whether the token is still current (unknown, stale epoch or
    /// locked all fail); the platform only passes the opaque token back.
    private static func sessionIsCurrent(host: UInt64, handle: UInt64, epoch: UInt64) -> Bool {
        var revision: UInt64 = 0
        return kl_session_revision(host, KlSessionToken(handle: handle, epoch: epoch), &revision) == KL_OK
    }
    private func stageAttachment(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard let local, let handle = args["handle"] as? UInt64,
              let epoch = args["epoch"] as? UInt64,
              args["host"] as? UInt64 == host,
              args["writer"] as? UInt64 == local.writerHandle,
              let registration = args["registration"] as? UInt64,
              registration != 0,
              local.acceptsSession(handle: handle, epoch: epoch),
              attachmentSessionIsCurrent(handle, epoch) else {
            result(FlutterError(code: "authorization", message: "请先授权编辑此密码库", details: nil)); return
        }
        let started = generation
        do {
            let prompt = Self.prompt(args)
            guard let url = try filePicker.choose(.file, title: prompt.title,
                message: prompt.message,
                initialDirectory: nil) else { result(nil); return }
            guard pending < 4 else { result(FlutterError(code: "busy", message: "请等待当前操作完成", details: nil)); return }
            guard isCurrentWork(started), attachmentSessionIsCurrent(handle, epoch), attachmentRead == nil else { throw FileAccessFailure.revoked }
            let identity = try local.existingSaveScopeIdentity(registration: registration)
            let reads = NativeFileAccess(backend: fileBookmarks)
            let grant = try reads.openBookmark(fileBookmarks.issueBookmark(for: url, permission: .readOnly))
            attachmentRead = reads
            let completion: FlutterResult = { payload in
                if self.attachmentRead === reads { self.attachmentRead = nil }
                result(payload)
            }
            work(completion) {
                defer { reads.shutdown() }
                let name = url.lastPathComponent
                let staged = try reads.withReadableDescriptor(grant) { descriptor, confirm in
                    try local.stageAttachment(name: name, descriptor: descriptor, identity: identity, confirm: confirm)
                }
                return ["token": staged.token, "name": name, "bytes": staged.size]
            }
        } catch { result(failure(error)) }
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
            func isCurrent() -> Bool {
                isCurrentWork(started) && attachmentSessionIsCurrent(handle, epoch) && attachmentExportScope == nil
            }
            let selected = try filePicker.chooseDestination(
                suggestedFilename: suggestedName,
                title: Self.prompt(args).title, message: Self.prompt(args).message)
            guard isCurrent() else { throw FileAccessFailure.revoked }
            guard let selected else { result(nil); return }
            let location = try borrowDestination(selected, isCurrent: isCurrent)
            let url = location.url, writes = location.access, grant = location.capability
            do {
                let scope = try NativeOutputScopeRegistration(host: host, token: KlSessionToken(handle: handle, epoch: epoch),
                    name: url.lastPathComponent, access: writes, capability: grant)
                attachmentExportScope = scope
                result(["host": host, "handle": handle, "epoch": epoch, "registration": scope.registration])
            } catch { writes.shutdown(); throw error }
        } catch { result(failure(error)) }
    }

    static func totpImagePayload(_ candidates: [String]) -> String? {
        guard var encoded = try? JSONEncoder().encode(candidates) else { return nil }
        defer { encoded.resetBytes(in: 0..<encoded.count) }
        var selected = 0
        let status = encoded.withUnsafeBytes { raw in
            kl_totp_image_payload_index(raw.bindMemory(to: UInt8.self).baseAddress, raw.count, &selected)
        }
        guard status == KL_OK, candidates.indices.contains(selected) else { return nil }
        return candidates[selected]
    }

    private func imageResult(_ result: @escaping FlutterResult) -> (NativeQRCodeImageResult) -> Void {
        let started = generation
        return { [weak self] value in
            guard let self, self.isCurrentWork(started) else {
                result(FlutterError(code: "core_4", message: nil, details: nil)); return
            }
            switch value {
            case .cancelled: result(nil)
            case .detections(let payloads):
                if let text = Self.totpImagePayload(payloads) { result(text) }
                else { result(Self.invalidQRCodeImage) }
            case .unreadableSelection:
                result(FlutterError(code: "qr_image", message: "无法取得所选图片，请重新选择", details: nil))
            case .emptyClipboard:
                result(FlutterError(code: "qr_clipboard", message: "剪贴板中没有可读取的二维码图片", details: nil))
            case .invalidImage:
                result(Self.invalidQRCodeImage)
            }
        }
    }

    private static var invalidQRCodeImage: FlutterError {
        FlutterError(code: "qr_image", message: "无法读取唯一二维码，请使用清晰且只包含一个二维码的图片", details: nil)
    }

    private func initializeVaultHost(_ result: @escaping FlutterResult) {
        guard kl_abi_version() == 32 else {
            result(FlutterError(code: "unavailable", message: "无法启动，请重新打开应用", details: nil))
            return
        }
        if host == 0 {
            var created: UInt64 = 0
            let status = kl_host_create(&created)
            guard status == KL_OK, created != 0 else {
                result(failure(NativeCoreFailure(status: status == KL_OK ? UInt32(KL_INTERNAL) : status)))
                return
            }
            host = created
        }
        result(true)
    }

    private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        if call.method == "initializeVaultHost" {
            initializeVaultHost(result)
            return
        }
        // Read-only migration from the previous host store.
        if call.method == "preferences" {
            guard let legacy = try? workspaceStorage.legacyPreferences() else {
                result(FlutterError(code: "preferences", message: "无法读取应用设置，请重新打开应用。", details: nil))
                return
            }
            result(legacy.transport)
            return
        }
        if call.method == "clearLegacyNavigation" {
            workspaceStorage.clearLegacyNavigation()
            result(true)
            return
        }
        if call.method == "applyPreferencesPresentation" {
            guard let raw = call.arguments as? [String: Any],
                  let value = NativeAppPreferences(transport: raw) else {
                result(false); return
            }
            preferences = value
            applyAppearance()
            result(true)
            return
        }
        guard host != 0, kl_abi_version() == 32 else { result(FlutterError(code: "unavailable", message: "无法启动，请重新打开应用", details: nil)); return }
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "selectTotpQrImage": qrImages.selectQRCodeImage(title: Self.prompt(args).title, imageResult(result))
        case "pasteTotpQrImage": qrImages.pasteQRCodeImage(imageResult(result))
        case "windowPaneWidths":
            do { result(try workspaceStorage.legacyPaneWidths()) }
            catch { result(FlutterError(code: "window_preferences", message: "无法读取窗口布局", details: nil)) }
        case "quickUnlockContext":
            guard Set(args.keys) == Set(["selection"]),
                  args["selection"] as? String == selectionID, let selectionID, let source = binding else {
                result(FlutterError(code: "core_4", message: "密码库已切换，请重新打开", details: nil)); return
            }
            let available = NativeBiometricCapability.available(calls: biometricCapabilities)
            result(["host": host, "source": source.source, "selection": selectionID, "available": available])
        case "interfaceState":
            guard Set(args.keys) == Set(["selection", "blocked", "handle", "epoch", "documentEdited",
                                        "commandAvailability", "quickUnlock", "vaultName", "undoTitle",
                                        "redoTitle", "entryActionStamp"]),
                  args["selection"] is NSNull || args["selection"] is String,
                  args["selection"] as? String == selectionID,
                  args["vaultName"] is NSNull || args["vaultName"] is String,
                  let blocked = args["blocked"] as? Bool,
                  let edited = args["documentEdited"] as? Bool else { result(false); return }
            let handle = args["handle"] as? UInt64, epoch = args["epoch"] as? UInt64
            guard (handle != nil && epoch != nil) || (args["handle"] is NSNull && args["epoch"] is NSNull) else {
                result(false); return
            }
            let contextMatches = presents(handle, epoch)
            var nextCommands = NativeCommandAvailability()
            let commandsAccepted = nextCommands.update(args["commandAvailability"],
                documentEdited: activeSession != nil && edited,
                contextMatches: contextMatches,
                allowsPendingRevocation: blocked && handle == nil && epoch == nil)
            guard commandsAccepted || nextCommands.isEnabled("lockRequested") else { result(false); return }

            if commandsAccepted {
                guard let value = NativeQuickUnlockPresentation.decode(args["quickUnlock"]) else {
                    result(false); return
                }
                quickUnlockPresentation = value
                if activeSession != nil, let name = args["vaultName"] as? String, name.utf8.count <= 32768 {
                    displayVaultName = name
                } else {
                    displayVaultName = nil
                }
            }
            workspacePresented = true
            interfaceBlocked = blocked
            clearHistoryPresentation()
            commandAvailability = nextCommands

            if commandsAccepted {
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
            if commandsAccepted, !blocked, activeSession != nil,
               let stamp = args["entryActionStamp"] as? UInt64 {
                entryActionStamp = stamp
            }
            result(true)
        case "clipboardContext": result(clipboardContext)
        case "clipboardNoticeSeconds": result(clipboardNoticeSeconds)
        case "copyText":
            guard args["context"] as? String == clipboardContext, let text = args["text"] as? String else { result(false); return }
            if let token = activeSession, !attachmentSessionIsCurrent(token.handle, token.epoch) {
                systemLock(); result(false); return
            }
            do {
                let window = try NativeClipboardWriteWindow.parse(args)
                try clipboard.write(text, window: window)
                result(true)
            }
            catch { result(false) }
        case "navigationLocation":
            guard args["host"] as? UInt64 == host, args["selection"] as? String == selectionID,
                  let sourceID, let handle = args["handle"] as? UInt64,
                  let epoch = args["epoch"] as? UInt64,
                  presents(handle, epoch),
                  attachmentSessionIsCurrent(handle, epoch) else {
                result(FlutterError(code: "stale", message: "请重新解锁密码库", details: nil)); return
            }
            do { result(try workspaceStorage.legacyNavigation(source: sourceID)) }
            catch { result(FlutterError(code: "navigation_unavailable", message: "无法读取旧浏览位置", details: nil)) }
        case "showSettingsWindow":
            result(applicationWindow.showSettings())
        case "open": select(args, result)
        case "refreshRecoverySource":
            guard args["selection"] as? String == selectionID, let source = binding,
                  activeSession == nil, local == nil else {
                result(failure(NativeCoreFailure(status: UInt32(KL_STALE_EPOCH)))); return
            }
            work(result, publish: { _ in
                guard self.binding === source, self.activeSession == nil, self.local == nil else {
                    throw FileAccessFailure.revoked
                }
                return true
            }) { try source.refresh() }
        case "prepareRecoveryReadScope":
            guard admitSessionGrants(result) else { return }
            guard args["selection"] as? String == selectionID, let selectionID,
                  activeSession == nil, local == nil, let source = binding else {
                result(FlutterError(code: "stale", message: "操作已失效，请重新打开密码库", details: nil)); return
            }
            let withdrawn = withdraw(&recoveryReadScope) { $0.close() }
            guard withdrawn == KL_OK else { respondScopeWithdrawal(withdrawn, result); return }
            guard let workspace, let sourceID else {
                result(FlutterError(code: "recovery_unavailable", message: "无法检查此前保留的修改，请重新打开密码库", details: nil))
                return
            }
            // Registration stores callbacks. File access happens only when Rust invokes them.
            // Withdraw, register and record the new owner in the same channel turn.
            do {
                let scope = try NativeRecoveryReadScopeRegistration(host: source.host, source: source.source, sourceID: sourceID,
                    access: workspace.recoveryAccess, capability: workspace.recovery)
                recoveryReadScope = scope
                result(["host": scope.host, "source": scope.source, "registration": scope.registration, "selection": selectionID])
            } catch { result(failure(error)) }
        case "closeRecoveryReadScope":
            guard let registration = args["registration"] as? UInt64,
                  let scope = recoveryReadScope, scope.registration == registration else { result(false); return }
            respondScopeWithdrawal(withdraw(&recoveryReadScope) { $0.close() }, result)
        case "entryMetadata":
            guard args["host"] as? UInt64 == host,
                  args["selection"] as? String == selectionID,
                  let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
                  let sourceID, presents(handle, epoch),
                  attachmentSessionIsCurrent(handle, epoch) else {
                result(FlutterError(code: "metadata_stale", message: "操作已失效，请重新选择密码库", details: nil)); return
            }
            let selection = selectionID
            let isCurrent = {
                self.selectionID == selection && self.sourceID == sourceID &&
                self.presents(handle, epoch) &&
                self.attachmentSessionIsCurrent(handle, epoch)
            }
            do {
                result(try workspaceStorage.legacyEntryMetadata(source: sourceID, isCurrent: isCurrent))
            } catch NativeEntryMetadataFailure.revoked {
                result(FlutterError(code: "metadata_stale", message: "操作已失效，请重新选择密码库", details: nil))
            } catch {
                result(FlutterError(code: "metadata_invalid", message: "无法读取旧收藏记录，请重试", details: nil))
            }
        case "adoptSelection":
            guard Set(args.keys) == Set(["selection"]),
                  let selection = args["selection"] as? String else { result(false); return }
            commitSelection(selection, result)
        case "closeSelection":
            guard Set(args.keys) == Set(["selection"]),
                  let selection = args["selection"] as? String, !selection.isEmpty else {
                result(FlutterError(code: "invalid", message: "文件选择无效", details: nil)); return
            }
            if let candidate = openCandidate, candidate.selection == selection {
                let status = invalidateLocationIntent()
                if status == KL_OK { result(true) } else { result(failure(NativeCoreFailure(status: status))) }
                return
            }
            let pendingStatus = retrySourceRetirement(selection)
            if pendingStatus != KL_NOT_FOUND {
                if pendingStatus == KL_OK { result(true) }
                else { result(failure(NativeCoreFailure(status: pendingStatus))) }
                return
            }
            guard selection == selectionID else {
                result(false); return
            }
            let status = reset(UInt32(KL_DEPART_RELEASE))
            if status == KL_OK { result(true) }
            else { result(failure(NativeCoreFailure(status: status))) }
        case "vaultMetadataDirectory":
            work(result) { [workspaceStorage] in try workspaceStorage.metadataDirectory().path }
        case "identifyFileReference", "retainFileReference":
            let identifying = call.method == "identifyFileReference"
            let keys = identifying ? Set(["selection"]) : Set(["selection", "reference"])
            guard Set(args.keys) == keys,
                  let selection = args["selection"] as? String, selection == selectionID,
                  let sourceID, let url = vaultURL, let binding, let workspace else {
                result(failure(FileAccessFailure.revoked)); return
            }
            let reference = sourceID.base64EncodedString()
            if identifying {
                result(["reference": reference, "host": host, "source": binding.source]); return
            }
            guard args["reference"] as? String == reference else {
                result(failure(FileAccessFailure.revoked)); return
            }
            let record: [String: Any] = [
                "reference": reference,
                "host": binding.host,
                "source": binding.source,
                "filename": url.lastPathComponent,
                "directory": url.deletingLastPathComponent().path,
                "readOnly": !selectedFileWritable,
            ]
            let intent = locationIntent
            work(result, publish: { _ in
                guard self.selectionID == selection, self.locationIntent === intent else {
                    throw FileAccessFailure.revoked
                }
                return record
            }) {
                try workspace.setRecentAccess(sourceID: sourceID, retained: true, publication: intent.publish)
                return true
            }
        case "releaseFileReference":
            guard Set(args.keys) == Set(["reference"]),
                  let value = args["reference"] as? String, value.utf8.count <= 64,
                  let identity = Data(base64Encoded: value), identity.count == 32 else {
                result(failure(FileAccessFailure.invalidGrant)); return
            }
            // This effect owns an application-level bookmark, not window resources.
            DispatchQueue.global(qos: .utility).async { [workspaceStorage] in
                let reply: Any
                do {
                    let workspace = try workspaceStorage.openRecoveryWorkspace()
                    try workspace.setRecentAccess(sourceID: identity, retained: false)
                    reply = true
                } catch {
                    reply = FlutterError(code: "recent_history", message: "暂时无法释放文件授权。", details: nil)
                }
                DispatchQueue.main.async { result(reply) }
            }
        case "legacyFileReferences":
            work(result) { [fileBookmarks, workspaceStorage] in
                let workspace = try workspaceStorage.openRecoveryWorkspace()
                return try workspace.legacyRecentLocations().map { location -> [String: Any] in
                    var record: [String: Any] = [
                        "reference": location.sourceID.base64EncodedString(),
                        "filename": location.filename,
                    ]
                    if let file = try? fileBookmarks.resolve(location.readBookmark) {
                        record["directory"] = file.url.deletingLastPathComponent().path
                    }
                    return record
                }
            }
        case "reopenFileReference":
            guard Set(args.keys) == Set(["selection", "reference"]),
                  args["selection"] is NSNull || args["selection"] is String,
                  args["selection"] as? String == selectionID, let value = args["reference"] as? String,
                  value.utf8.count <= 64, let identity = Data(base64Encoded: value), identity.count == 32 else {
                result(failure(FileAccessFailure.invalidGrant)); return
            }
            do { try finishPendingSelectionRevocation() }
            catch { result(failure(error)); return }
            let intent: LocationIntent
            do { intent = try replaceLocationIntent() } catch { result(failure(error)); return }
            work(result, publish: { payload in
                guard self.locationIntent === intent else { throw FileAccessFailure.revoked }
                guard let read = payload as? NativeRecoveryWorkspace.RecentReadSelection else { throw FileAccessFailure.invalidGrant }
                self.prepareLocation(url: read.url, bookmark: read.bookmark, expectedSource: identity,
                    intent: intent, result: result)
                return DeferredResult.pending
            }) { [workspaceStorage] in
                let workspace = try workspaceStorage.openRecoveryWorkspace()
                return try workspace.recentReadSelection(sourceID: identity, publication: intent.publish)
            }

        case "prepareCreationScope": prepareCreationScope(args, result)
        case "renewCreationScope": renewCreationScope(args, result)
        case "activateCreatedVault": activateCreatedVault(args, result)
        case "endCreationScope":
            guard Set(args.keys) == Set(["attempt"]), let attempt = args["attempt"] as? String,
                  let choice = creationSelection, choice.attempt == attempt else { result(false); return }
            let status = endCreation(choice)
            if openCandidate?.creation?.choice === choice {
                let withdrawal = invalidateLocationIntent()
                if withdrawal != KL_OK { result(failure(NativeCoreFailure(status: withdrawal))); return }
            }
            respondScopeWithdrawal(status, result)
        case "retireWindowSource":
            let withdraw = closeWithdrawal
            closeWithdrawal = nil
            result(withdraw?() ?? false)
        case "clearSensitiveClipboard":
            revokePrivacyContext()
            result(clearClipboard())
        case "openPreparedWebsite":
            guard Set(args.keys) == Set(["host", "handle", "epoch", "ticket"]),
                  args["host"] as? UInt64 == host,
                  let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
                  let launchToken = args["ticket"] as? UInt64, launchToken != 0 else {
                result(failure(NativeWebsiteFailure.stale)); return
            }
            let token = KlSessionToken(handle: handle, epoch: epoch)
            let started = generation
            do {
                try NativeWebsiteLaunchBinding.consume(host: host, token: token, launchToken: launchToken,
                    // TODO(阶段 4.1): window generation moves into Rust with selection.
                    isCurrent: { _ in
                        self.isCurrentWork(started) && self.presents(handle, epoch)
                    }, launch: websiteOpener.open)
                result(true)
            } catch { result(failure(error)) }
        case "stageAttachment": stageAttachment(args, result)
        case "prepareAttachmentExportScope": prepareAttachmentExportScope(args, result)
        case "closeAttachmentExportScope":
            guard let scope = attachmentExportScope, args["host"] as? UInt64 == host,
                  args["registration"] as? UInt64 == scope.registration else { result(false); return }
            let status = withdraw(&attachmentExportScope) { $0.close() }
            respondScopeWithdrawal(status, result)
        case "selectVaultWriteScope": selectVaultWriteScope(args, result)
        case "adoptEditingAuthorization": adoptEditingAuthorization(args, result)
        case "closeEditingAuthorizationScope": closeEditingAuthorizationScope(args, result)
        case "saveScopeIdentity":
            guard let local, let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
                  presents(handle, epoch),
                  local.acceptsSession(handle: handle, epoch: epoch) else {
                result(FlutterError(code: "stale", message: "操作已失效，请重新解锁密码库", details: nil)); return
            }
            work(result) {
                let identity = try local.prepareSaveScopePort().scopeIdentity
                return ["host": identity.host, "writer": identity.writer,
                        "handle": identity.handle, "epoch": identity.epoch,
                        "registration": identity.registration] as [String: Any]
            }
        case "refreshSavedLocation":
            guard Set(args.keys) == Set(["host", "writer", "handle", "epoch", "revision"]),
                  let local, args["host"] as? UInt64 == host,
                  args["writer"] as? UInt64 == local.writerHandle,
                  let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
                  let revision = args["revision"] as? UInt64,
                  presents(handle, epoch),
                  local.acceptsSession(handle: handle, epoch: epoch) else {
                result(FlutterError(code: "stale", message: "操作已失效，请重新解锁密码库", details: nil)); return
            }
            let workspace = self.workspace, identity = sourceID, url = vaultURL
            let host = self.host
            func checkCurrent() throws {
                try Self.checkSavedLocation(local, host: host, handle: handle, epoch: epoch, revision: revision)
            }
            work(result, publish: { payload in
                guard self.local === local else { throw FileAccessFailure.revoked }
                try checkCurrent()
                guard let bookmark = payload as? Data else { return false }
                self.readBookmark = bookmark
                return true
            }) {
                try checkCurrent()
                guard let workspace, let identity, let url else { throw FileAccessFailure.unavailable }
                let bookmark = try SavedReference(local, revision: revision, workspace: workspace, identity: identity, url: url, fileBookmarks: self.fileBookmarks).refresh()
                try checkCurrent()
                return bookmark
            }
        case "prepareCleanupRecoveryScope":
            guard admitSessionGrants(result) else { return }
            guard args["selection"] as? String == selectionID, let selectionID,
                  activeSession == nil, local == nil,
                  let workspace, let sourceID, let url = vaultURL, let source = binding,
                  let original = originalFileAccess(sourceID: sourceID, requireWritable: false) else {
                result(FlutterError(code: "stale", message: "请重新打开密码库后重试", details: nil)); return
            }
            let withdrawn = withdraw(&recoveryCleanupCapability) { $0.scope.close() }
            guard withdrawn == KL_OK else { respondScopeWithdrawal(withdrawn, result); return }
            do {
                let scope = try NativeRestoreScopeRegistration(host: source.host, source: source.source, sourceID: sourceID,
                    name: url.lastPathComponent, original: original,
                    recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
                recoveryCleanupCapability = RecoveryCleanupCapability(scope: scope)
                result(["host": scope.host, "source": scope.source, "selection": selectionID,
                        "registration": scope.registration])
            } catch { result(failure(error)) }
        case "closeCleanupRecoveryScope":
            guard let capability = recoveryCleanupCapability,
                  args["registration"] as? UInt64 == capability.scope.registration else {
                result(false); return
            }
            respondScopeWithdrawal(withdraw(&recoveryCleanupCapability) { $0.scope.close() }, result)
        case "requestQuit":
            if !applicationWindow.requestTermination({ allowed in result(allowed) }) {
                result(FlutterMethodNotImplemented)
            }
        case "lock":
            let status = sessionLock()
            if status == KL_OK { result(true) }
            else { result(failure(NativeCoreFailure(status: status))) }
        case "revokeUnlocked":
            guard Set(args.keys) == Set(["selection", "host", "handle", "epoch"]),
                  let selection = args["selection"] as? String, !selection.isEmpty,
                  let requestedHost = args["host"] as? UInt64, requestedHost != 0,
                  let handle = args["handle"] as? UInt64, handle != 0,
                  let epoch = args["epoch"] as? UInt64, epoch != 0 else {
                result(failure(NativeCoreFailure(status: UInt32(KL_INVALID_ARGUMENT)))); return
            }
            guard requestedHost == host else { result(false); return }
            let observed = selection == selectionID && presents(handle, epoch)
            var matched = false
            let effects = ClipboardWithdrawalEffects(self, .session(host: host, handle: handle, epoch: epoch))
            let status = withExtendedLifetime(effects) {
                kl_scoped_session_withdraw(host, KlSessionToken(handle: handle, epoch: epoch), observed,
                    ClipboardWithdrawalEffects.perform, Unmanaged.passUnretained(effects).toOpaque(), &matched)
            }
            if status == KL_OK { result(matched) } else { result(failure(NativeCoreFailure(status: status))) }
        case "borrowUnlockFileScope":
            withUnlockFileScope(args, result) { selection, source, ticket, requireWrite, register in
                if requireWrite && register == nil { throw FlutterUnlockScopeError.recoveryPermission }
                try self.requireWithdrawal(self.closeUnlockFileScope())
                let scope = try register?()
                self.unlockFileScope = UnlockFileScope(ticket: ticket, selection: selection,
                    source: source, generation: self.generation, scope: scope, requiresWrite: requireWrite)
                return scope.map { ["registration": $0.registration] } ?? [:]
            }
        case "adoptUnlockEditing":
            guard Set(args.keys) == Set(["ticket", "selection", "host", "source", "registration", "handle", "epoch", "writer", "authority", "reusedWriter"]),
                  let choice = unlockFileScope, !choice.requiresWrite, let scope = choice.scope,
                  args["ticket"] as? String == choice.ticket, args["selection"] as? String == choice.selection,
                  args["host"] as? UInt64 == host, args["source"] as? UInt64 == choice.source,
                  args["registration"] as? UInt64 == scope.registration, args["reusedWriter"] as? Bool == false,
                  let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64,
                  let writer = args["writer"] as? UInt64, writer != 0,
                  let authority = args["authority"] as? UInt64, authority != 0,
                  isCurrentWork(choice.generation), choice.selection == selectionID,
                  binding?.source == choice.source, activeSession == nil, local == nil,
                  choice.candidate == nil else { result(false); return }
            let token = KlSessionToken(handle: handle, epoch: epoch)
            work(result, publish: { payload in
                guard self.unlockFileScope === choice, let candidate = payload as? NativeLocalWriteBinding,
                      self.isCurrentWork(choice.generation), choice.selection == self.selectionID,
                      self.activeSession == nil, self.local == nil else { throw FileAccessFailure.revoked }
                try scope.checkEditing(token: token, writer: writer, authority: authority)
                choice.candidate = candidate; choice.token = token
                return true
            }) {
                try scope.adoptEditing(token: token, writer: writer, authority: authority, previous: nil)
            }
        case "releaseUnlockFileScope":
            let keys = Set(args.keys)
            guard keys == Set(["selection", "ticket"]) || keys == Set(["selection", "ticket", "registration"]),
                  let selection = args["selection"] as? String, let ticket = args["ticket"] as? String else {
                result(false); return
            }
            guard let choice = unlockFileScope, choice.selection == selection, choice.ticket == ticket else {
                result(false); return
            }
            guard args["registration"] == nil ||
                    (args["registration"] is NSNull && choice.scope == nil) ||
                    (args["registration"] as? UInt64).map({ $0 == choice.scope?.registration }) == true else {
                result(failure(NativeCoreFailure(status: UInt32(KL_INVALID_ARGUMENT)))); return
            }
            respondScopeWithdrawal(closeUnlockFileScope(), result)
        case "activateUnlocked":
            guard let ticket = args["ticket"] as? String,
                  let selection = args["selection"] as? String, selectionID == selection,
                  args["host"] as? UInt64 == host, let source = args["source"] as? UInt64,
                  binding?.source == source, activeSession == nil, local == nil,
                  let handle = args["handle"] as? UInt64, let epoch = args["epoch"] as? UInt64 else {
                result(FlutterError(code: "stale", message: "解锁操作已失效，请重试", details: nil)); return
            }
            let token = KlSessionToken(handle: handle, epoch: epoch)
            guard let choice = unlockFileScope, choice.ticket == ticket, choice.selection == selection,
                  choice.source == source, isCurrentWork(choice.generation) else { result(false); return }
            guard let suppliedWriter = args["writer"] else {
                guard !choice.requiresWrite, choice.candidate == nil,
                      args["registration"] == nil, args["authority"] == nil else {
                    result(failure(FileAccessFailure.revoked)); return
                }
                do {
                    try publishUnlocked(UnlockPayload(token: token, local: nil))
                    result(true)
                } catch { result(failure(error)) }
                return
            }
            guard let scope = choice.scope,
                  args["registration"] as? UInt64 == scope.registration,
                  scope.host == host,
                  let writer = suppliedWriter as? UInt64, writer != 0,
                  let authority = args["authority"] as? UInt64, authority != 0 else {
                result(failure(FileAccessFailure.revoked)); return
            }
            if let candidate = choice.candidate {
                guard candidate.writerHandle == writer, candidate.boundAuthority == authority,
                      choice.token.map({ sameSession(handle, epoch, $0) }) == true else {
                    result(failure(FileAccessFailure.revoked)); return
                }
                do {
                    candidate.claimEditingOwnership()
                    try publishUnlocked(UnlockPayload(token: token, local: candidate))
                    result(true)
                } catch { result(failure(error)) }
                return
            }
            guard choice.canPublish else { result(failure(FileAccessFailure.revoked)); return }
            choice.canPublish = false
            work(result, publish: { payload in
                guard let owned = payload as? UnlockPayload,
                      self.unlockFileScope === choice,
                      self.selectionID == selection,
                      self.binding?.source == source,
                      self.activeSession == nil, self.local == nil else { throw FileAccessFailure.revoked }
                try self.publishUnlocked(owned)
                return true
            }) {
                guard Self.sessionIsCurrent(host: scope.host, handle: token.handle, epoch: token.epoch) else {
                    throw FileAccessFailure.revoked
                }
                let local = try scope.installPendingWriter(token: token, writer: writer, authority: authority)
                let owned = UnlockPayload(token: token, local: local)
                guard Self.sessionIsCurrent(host: scope.host, handle: token.handle, epoch: token.epoch) else {
                    throw FileAccessFailure.revoked
                }
                return owned
            }
        default: result(FlutterMethodNotImplemented)
        }
    }
}

