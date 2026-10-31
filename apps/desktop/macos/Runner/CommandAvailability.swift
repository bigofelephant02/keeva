import Foundation

// UI presentation only. Flutter's Registry owns these booleans; Rust still
// decides whether a vault operation is valid. Never retain arguments or values.
struct NativeCommandAvailability {
  static let names: Set<String> = [
    "helpRequested", "recoveryRequested", "authorizeEditingRequested",
    "undoRequested", "redoRequested", "findRequested", "newEntryRequested",
    "saveRequested", "openRequested", "openRecentRequested", "newRequested",
    "saveAsRequested", "settingsRequested", "vaultSettingsRequested",
    "toggleSidebarRequested", "lockRequested", "manualBackupRequested",
    "backupListRequested"
  ]
  private var enabled: Set<String> = []
  private(set) var documentEdited = false
  mutating func clear() { enabled.removeAll(keepingCapacity: true); documentEdited = false }
  @discardableResult mutating func update(_ snapshot: Any?, documentEdited: Bool = false, contextMatches: Bool, allowsPendingRevocation: Bool = false) -> Bool {
    clear()
    guard let flags = snapshot as? [String: Bool],
          Set(flags.keys) == Self.names else { return false }
    guard contextMatches else {
      // Unlock may have published the Native token before Flutter receives it.
      // The matching-source busy UI can still request revocation, never reads
      // or writes. Final dispatch always rechecks the live Flutter Registry.
      if allowsPendingRevocation && flags["lockRequested"] == true {
        enabled.insert("lockRequested")
      }
      return false
    }
    self.documentEdited = documentEdited
    enabled = Set(flags.compactMap { $0.value ? $0.key : nil })
    return true
  }
  func isEnabled(_ name: String) -> Bool { enabled.contains(name) }
}
