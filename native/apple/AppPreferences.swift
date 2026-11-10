import Foundation
import CoreFoundation

/// The stored payload is owned by Flutter. AppKit reads only values needed
/// for native appearance, navigation privacy and clipboard revocation.
struct NativeAppPreferences {
    let transport: [String: Any]
    var appearance: String? { transport["appearance"] as? String }
    var restoreNavigation: Bool {
        guard let flag = transport["restoreNavigation"] as? NSNumber,
              CFGetTypeID(flag) == CFBooleanGetTypeID() else { return false }
        return flag.boolValue
    }
    var clipboardLifetime: NSNumber? { transport["clipboardSeconds"] as? NSNumber }

    init?(transport: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(transport) else { return nil }
        self.transport = transport
    }
}

// Application preferences only: no database locations, credentials or model.
final class NativePreferencesStore {
    private let defaults: UserDefaults
    private let key = "KeeplunePreferences.v1"
    private let maximumBytes = 1024
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func load() throws -> NativeAppPreferences {
        let transport: [String: Any]
        if let stored = defaults.object(forKey: key) {
            guard let bytes = stored as? Data, bytes.count <= maximumBytes,
                  let value = try JSONSerialization.jsonObject(with: bytes) as? [String: Any]
            else { throw PreferencesFailure.invalid }
            transport = value
        } else {
            transport = [:]
        }
        guard let value = NativeAppPreferences(transport: transport) else { throw PreferencesFailure.invalid }
        return value
    }

    func save(_ value: NativeAppPreferences) throws {
        let bytes = try JSONSerialization.data(withJSONObject: value.transport)
        guard bytes.count <= maximumBytes else { throw PreferencesFailure.invalid }
        defaults.set(bytes, forKey: key)
    }
}
enum PreferencesFailure: Error { case invalid }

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
