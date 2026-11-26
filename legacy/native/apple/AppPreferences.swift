import Foundation
import CoreFoundation
import KeepluneNative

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

// Read the opaque preference and translate Rust's selected record for Flutter.
final class NativeNavigationStore {
    private let defaults: UserDefaults
    private let key = "KeepluneNavigation.v1"
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func load(source: Data) throws -> [String: Any]? {
        guard source.count == 32 else { throw PreferencesFailure.invalid }
        guard let stored = defaults.object(forKey: key) else { return nil }
        guard let data = stored as? Data else { throw PreferencesFailure.invalid }
        var output = Data(count: 8192)
        var length = 0
        let status = data.withUnsafeBytes { payload in
            source.withUnsafeBytes { id in
                output.withUnsafeMutableBytes { result in
                    kl_select_legacy_navigation(payload.bindMemory(to: UInt8.self).baseAddress, payload.count,
                        id.bindMemory(to: UInt8.self).baseAddress, result.bindMemory(to: UInt8.self).baseAddress,
                        result.count, &length)
                }
            }
        }
        guard status == KL_OK, length <= output.count else { throw PreferencesFailure.invalid }
        let reply = try JSONSerialization.jsonObject(with: output.prefix(length), options: [.fragmentsAllowed])
        if reply is NSNull { return nil }
        guard let location = reply as? [String: Any] else { throw PreferencesFailure.invalid }
        return location
    }

    func clearLegacy() { defaults.removeObject(forKey: key) }
}
