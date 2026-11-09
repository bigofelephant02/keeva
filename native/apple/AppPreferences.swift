import Foundation
import CoreFoundation

struct NativeAppPreferences: Codable, Equatable, Sendable {
    enum Appearance: String, Codable, Sendable { case system, light, dark }
    enum ListDensity: String, Codable, Sendable { case standard, compact }
    var appearance: Appearance = .system
    var listDensity: ListDensity = .standard
    var idleMinutes: Int = 5
    var clipboardSeconds: Int = 30
    var restoreRecentVault: Bool = true
    var restoreNavigation: Bool = false
    var backupEnabled: Bool = true
    var backupLimit: Int = 12
    static let idleChoices = [1, 2, 5, 10, 15, 30]
    static let clipboardChoices = [15, 30, 60]
    static let backupChoices = [1, 3, 6, 12]
    var valid: Bool {
        Self.idleChoices.contains(idleMinutes)
            && Self.clipboardChoices.contains(clipboardSeconds)
            && Self.backupChoices.contains(backupLimit)
    }
    var transport: [String: Any] {
        ["appearance": appearance.rawValue, "listDensity": listDensity.rawValue,
         "idleMinutes": idleMinutes, "clipboardSeconds": clipboardSeconds,
         "restoreRecentVault": restoreRecentVault, "restoreNavigation": restoreNavigation, "backupEnabled": backupEnabled, "backupLimit": backupLimit]
    }
    init() {}
    init?(transport: [String: Any]) {
        guard transport.count == 8, let a = transport["appearance"] as? String, let appearance = Appearance(rawValue: a),
              let d = transport["listDensity"] as? String, let density = ListDensity(rawValue: d),
              let idle = Self.integer(transport["idleMinutes"]),
              let clipboard = Self.integer(transport["clipboardSeconds"]),
              let enabled = transport["backupEnabled"] as? NSNumber,
              CFGetTypeID(enabled) == CFBooleanGetTypeID(),
              let restore = transport["restoreRecentVault"] as? NSNumber,
              CFGetTypeID(restore) == CFBooleanGetTypeID(),
              let navigation = transport["restoreNavigation"] as? NSNumber,
              CFGetTypeID(navigation) == CFBooleanGetTypeID(),
              let backup = Self.integer(transport["backupLimit"]) else { return nil }
        self.appearance = appearance; listDensity = density; idleMinutes = idle; clipboardSeconds = clipboard
        restoreNavigation = navigation.boolValue
        backupEnabled = enabled.boolValue; backupLimit = backup; restoreRecentVault = restore.boolValue
        guard valid else { return nil }
    }
    private enum CodingKeys: String, CodingKey {
        case appearance, listDensity, idleMinutes, clipboardSeconds, backupEnabled, backupLimit, restoreRecentVault, restoreNavigation
    }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        appearance = try values.decode(Appearance.self, forKey: .appearance)
        listDensity = try values.decodeIfPresent(ListDensity.self, forKey: .listDensity) ?? .standard
        idleMinutes = try values.decode(Int.self, forKey: .idleMinutes)
        clipboardSeconds = try values.decode(Int.self, forKey: .clipboardSeconds)
        restoreNavigation = try values.decodeIfPresent(Bool.self, forKey: .restoreNavigation) ?? false
        restoreRecentVault = try values.decodeIfPresent(Bool.self, forKey: .restoreRecentVault) ?? true
        backupEnabled = try values.decodeIfPresent(Bool.self, forKey: .backupEnabled) ?? true
        backupLimit = try values.decodeIfPresent(Int.self, forKey: .backupLimit) ?? 12
    }
    private static func integer(_ value: Any?) -> Int? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite,
              n.doubleValue >= 0, n.doubleValue <= 60, Double(n.intValue) == n.doubleValue else { return nil }
        return n.intValue
    }
}

// Application preferences only: no database locations, credentials or model.
final class NativePreferencesStore {
    private let defaults: UserDefaults
    private let key = "KeeplunePreferences.v1"
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    func load() -> NativeAppPreferences {
        guard let bytes = defaults.data(forKey: key), bytes.count <= 1024,
              let value = try? JSONDecoder().decode(NativeAppPreferences.self, from: bytes), value.valid else { return NativeAppPreferences() }
        return value
    }
    func save(_ value: NativeAppPreferences) throws {
        guard value.valid else { throw PreferencesFailure.invalid }
        defaults.set(try JSONEncoder().encode(value), forKey: key)
    }
}
enum PreferencesFailure: Error { case invalid }

// Monotonic policy. Native observes only that an app event happened, never its
// characters or field contents. The platform drives ticks independently of UI.
struct NativeIdleLockPolicy {
    private(set) var lastActivity: TimeInterval
    init(now: TimeInterval) { lastActivity = now.isFinite && now >= 0 ? now : 0 }
    mutating func activity(at now: TimeInterval) {
        if now.isFinite && now >= lastActivity { lastActivity = now }
    }
    func expired(at now: TimeInterval, minutes: Int) -> Bool {
        guard NativeAppPreferences.idleChoices.contains(minutes), now.isFinite, now >= lastActivity else { return false }
        return now - lastActivity >= Double(minutes * 60)
    }
}

// Opaque routing identifiers only; never persist names, queries or entry content.
// This is presentation state, not permission to open or unlock a vault.
struct NativeNavigationLocation: Codable, Equatable {
    enum Section: String, Codable {
        case all, favorites, group

        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            let name = try value.decode(String.self)
            if name == "recent" {
                self = .all
            } else if let section = Self(rawValue: name) {
                self = section
            } else {
                throw DecodingError.dataCorruptedError(in: value, debugDescription: "Invalid navigation section")
            }
        }
    }
    let section: Section
    let group: String?
    var valid: Bool {
        section == .group ? group.flatMap(UUID.init(uuidString:)) != nil : group == nil
    }
    var transport: [String: Any] {
        var value: [String: Any] = ["section": section.rawValue]
        if let group { value["group"] = group }
        return value
    }
    init?(transport: [String: Any]) {
        guard let raw = transport["section"] as? String, let section = Section(rawValue: raw),
              Set(transport.keys).isSubset(of: ["section", "group"]) else { return nil }
        self.section = section
        group = transport["group"] as? String
        guard valid, transport["group"] == nil || group != nil else { return nil }
    }
}
final class NativeNavigationStore {
    private struct Record: Codable { let source: Data; let location: NativeNavigationLocation }
    private let defaults: UserDefaults
    private let key = "KeepluneNavigation.v1"
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    private func records() throws -> [Record] {
        guard let stored = defaults.object(forKey: key) else { return [] }
        guard let data = stored as? Data, data.count <= 8192 else { throw PreferencesFailure.invalid }
        let values = try JSONDecoder().decode([Record].self, from: data)
        guard values.count <= 10, values.allSatisfy({ $0.source.count == 32 && $0.location.valid }),
              Set(values.map(\.source)).count == values.count else { throw PreferencesFailure.invalid }
        return values
    }
    func load(source: Data) throws -> NativeNavigationLocation? {
        guard source.count == 32 else { throw PreferencesFailure.invalid }
        return try records().first { $0.source == source }?.location
    }
    func save(_ location: NativeNavigationLocation, source: Data) throws {
        guard source.count == 32, location.valid else { throw PreferencesFailure.invalid }
        let stored = try records()
        if stored.first(where: { $0.source == source })?.location == location { return }
        var values = stored.filter { $0.source != source }
        values.insert(Record(source: source, location: location), at: 0)
        defaults.set(try JSONEncoder().encode(Array(values.prefix(10))), forKey: key)
    }
    func clear() { defaults.removeObject(forKey: key) }
}
