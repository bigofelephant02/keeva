import Foundation

@main struct CommandAvailabilitySmoke {
  static func main() {
    precondition(NativeCommandAvailability.names.count == 12)
    precondition(!NativeCommandAvailability.names.contains("authorizeEditingRequested"))
    var presentation = NativeCommandAvailability()
    precondition(!presentation.isEnabled("saveRequested"))
    let all = Dictionary(uniqueKeysWithValues: NativeCommandAvailability.names.map { ($0, true) })
    precondition(presentation.update(all, contextMatches: true))
    precondition(presentation.isEnabled("entryEditRequested"))
    precondition(presentation.update(all, documentEdited: true, contextMatches: true))
    precondition(presentation.documentEdited)
    precondition(!presentation.update(all, documentEdited: true, contextMatches: false))
    precondition(!presentation.documentEdited)
    precondition(presentation.update(all, documentEdited: true, contextMatches: true))
    presentation.clear()
    precondition(!presentation.documentEdited)
    var guarded = all
    guarded["entryEditRequested"] = false
    guarded["newEntryRequested"] = false
    precondition(presentation.update(guarded, contextMatches: true))
    precondition(!presentation.isEnabled("entryEditRequested") && !presentation.isEnabled("newEntryRequested"))
    precondition(presentation.isEnabled("lockRequested"))
    precondition(!presentation.update(all, contextMatches: false))
    precondition(!presentation.isEnabled("lockRequested"))
    precondition(!presentation.update(all, contextMatches: false, allowsPendingRevocation: true))
    precondition(presentation.isEnabled("lockRequested"))
    precondition(NativeCommandAvailability.names.filter { $0 != "lockRequested" }.allSatisfy { !presentation.isEnabled($0) })
    var extra = all; extra["unrecognized"] = true
    precondition(!presentation.update(extra, contextMatches: true))
    var obsolete = all; obsolete["authorizeEditingRequested"] = true
    precondition(!presentation.update(obsolete, contextMatches: true))
    var missing = all; missing.removeValue(forKey: "entryEditRequested")
    precondition(!presentation.update(missing, contextMatches: true))
    var malformed: [String: Any] = all; malformed["entryEditRequested"] = "enabled"
    precondition(!presentation.update(malformed, contextMatches: true))
    precondition(presentation.update(all, contextMatches: true))
    presentation.clear()
    precondition(NativeCommandAvailability.names.allSatisfy { !presentation.isEnabled($0) })
    print("PASS: exact UI command schema, guarded availability, stale context and reset refusal; no business rules")
  }
}
