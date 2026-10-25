import Foundation
import CoreFoundation

struct NativeAppPreferences: Codable, Equatable, Sendable {
    enum Appearance: String, Codable, Sendable { case system, light, dark }
    var appearance: Appearance = .system
    var idleMinutes: Int = 5
    var clipboardSeconds: Int = 30
    static let idleChoices = [1, 2, 5, 10, 15, 30]
    static let clipboardChoices = [15, 30, 60]
    var valid: Bool { Self.idleChoices.contains(idleMinutes) && Self.clipboardChoices.contains(clipboardSeconds) }
    var transport: [String: Any] { ["appearance": appearance.rawValue, "idleMinutes": idleMinutes, "clipboardSeconds": clipboardSeconds] }
    init() {}
    init?(transport: [String: Any]) {
        guard transport.count == 3, let a = transport["appearance"] as? String, let appearance = Appearance(rawValue: a),
              let idle = Self.integer(transport["idleMinutes"]), let clipboard = Self.integer(transport["clipboardSeconds"]) else { return nil }
        self.appearance = appearance; idleMinutes = idle; clipboardSeconds = clipboard
        guard valid else { return nil }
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
