import Foundation
import KeepluneNative
private enum Check: Error { case failed(Int) }
private func check(_ value: @autoclosure () throws -> Bool, _ line: Int = #line) throws { if try !value() { throw Check.failed(line) } }
@main struct Probe {
    static func main() throws {
        if CommandLine.arguments.count == 3 {
            guard let defaults = UserDefaults(suiteName: CommandLine.arguments[2]) else { throw Check.failed(#line) }
            let value = try NativePreferencesStore(defaults: defaults).load()
            if CommandLine.arguments[1] == "--cold-disabled" {
                try check(value.transport["restoreRecentVault"] as? Bool == false)
            } else {
                try check(value.appearance == "dark" && value.clipboardLifetime == 15 && value.restoreNavigation)
                try check(value.transport["listDensity"] as? String == "compact")
            }
            return
        }
        let suite = "dev.keeplune.preferences-probe-" + UUID().uuidString
        let presentation = Array("synthetic-settings-window".utf8)
        var receipt = [UInt8](repeating: 0, count: 128)
        var length = 0
        try presentation.withUnsafeBufferPointer { id in
            try check(kl_preferences_window_visibility(id.baseAddress, id.count, 1) == KL_OK)
            try check(receipt.withUnsafeMutableBufferPointer { output in
                kl_preferences_window_receipt(id.baseAddress, id.count, output.baseAddress, output.count, &length)
            } == KL_OK)
            try check(length == 0)
            try check(kl_preferences_window_visibility(id.baseAddress, id.count, 0) == KL_OK)
        }
        guard let defaults = UserDefaults(suiteName: suite) else { throw Check.failed(#line) }
        defer { defaults.removePersistentDomain(forName: suite); defaults.synchronize() }
        let store = NativePreferencesStore(defaults: defaults)
        try check(try store.load().transport.isEmpty)
        defaults.set(Data(#"{"appearance":"dark","idleMinutes":2,"clipboardSeconds":15}"#.utf8), forKey: "KeeplunePreferences.v1")
        let legacy = try store.load()
        try check(legacy.appearance == "dark" && legacy.clipboardLifetime == 15 && !legacy.restoreNavigation)
        try check(legacy.transport.count == 3 && legacy.transport["idleMinutes"] as? Int == 2)
        for corrupt in [Data("invalid".utf8), Data(repeating: 0, count: 1025), Data("[]".utf8)] {
            defaults.set(corrupt, forKey: "KeeplunePreferences.v1")
            try check((try? store.load()) == nil)
        }
        let navigation = NativeNavigationStore(defaults: defaults)
        let source = Data(repeating: 1, count: 32)
        let other = Data(repeating: 2, count: 32)
        let groupID = UUID().uuidString
        try check(try navigation.load(source: source) == nil)
        let old: [[String: Any]] = [
            ["source": source.base64EncodedString(), "location": ["section": "group", "group": groupID]],
            ["source": other.base64EncodedString(), "location": ["section": "recent"]],
        ]
        defaults.set(try JSONSerialization.data(withJSONObject: old), forKey: "KeepluneNavigation.v1")
        try check(try navigation.load(source: source)?["group"] as? String == groupID)
        try check(try navigation.load(source: other)?["section"] as? String == "recent")
        try check(try navigation.load(source: Data(repeating: 3, count: 32)) == nil)
        navigation.clearLegacy()
        try check(try navigation.load(source: source) == nil)
        defaults.set(Data(#"{"restoreRecentVault":false}"#.utf8), forKey: "KeeplunePreferences.v1")
        defaults.synchronize()
        let disabledChild = Process(); disabledChild.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]); disabledChild.arguments = ["--cold-disabled", suite]
        try disabledChild.run(); disabledChild.waitUntilExit(); try check(disabledChild.terminationStatus == 0)
        let chosen: [String: Any] = [
            "appearance": "dark", "listDensity": "compact", "idleMinutes": 2, "clipboardSeconds": 15,
            "backupEnabled": false, "backupLimit": 3, "restoreRecentVault": true, "restoreNavigation": true,
        ]
        defaults.set(try JSONSerialization.data(withJSONObject: chosen), forKey: "KeeplunePreferences.v1")
        defaults.synchronize()
        let child = Process(); child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]); child.arguments = ["--cold",suite]
        try child.run(); child.waitUntilExit(); try check(child.terminationStatus == 0)
        print("PASS: read-only legacy preferences and navigation migration input")
    }
}
