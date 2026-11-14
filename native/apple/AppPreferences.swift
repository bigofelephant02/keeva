import Foundation
import CoreFoundation

/// Rust owns preferences; AppKit receives only values needed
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

// Read-only legacy preferences snapshot for migration into Rust.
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


}
enum PreferencesFailure: Error { case invalid }

// Opaque routing identifiers only; never persist names, queries or entry content.
// This is presentation state, not permission to open or unlock a vault.
struct NativeNavigationLocation: Codable, Equatable {
    let section: String
    let group: String?
    var transport: [String: Any] {
        var value: [String: Any] = ["section": section]
        if let group { value["group"] = group }
        return value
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
        return values
    }
    func load(source: Data) throws -> NativeNavigationLocation? {
        guard source.count == 32 else { throw PreferencesFailure.invalid }
        return try records().first { $0.source == source }?.location
    }
    func clearLegacy() { defaults.removeObject(forKey: key) }
}
