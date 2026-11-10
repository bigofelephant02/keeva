import Foundation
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
        guard let group = NativeNavigationLocation(transport: ["section": "group", "group": groupID]),
              let favorites = NativeNavigationLocation(transport: ["section": "favorites"]) else { throw Check.failed(#line) }
        try check(try navigation.load(source: source) == nil)
        try navigation.save(group, source: source)
        try navigation.save(favorites, source: other)
        try check(try NativeNavigationStore(defaults: defaults).load(source: source) == group)
        try check(try navigation.load(source: other) == favorites)
        for bad: [String: Any] in [
            ["section": "group", "group": "not-a-uuid"],
            ["section": "all", "group": groupID],
            ["section": "favorites", "query": "synthetic-query"],
            ["section": "entry"], ["section": "recent"], ["section": "all", "group": 1]
        ] { try check(NativeNavigationLocation(transport: bad) == nil) }
        for value in 3...13 { try navigation.save(favorites, source: Data(repeating: UInt8(value), count: 32)) }
        try check(try navigation.load(source: source) == nil)
        navigation.clear(); try check(try navigation.load(source: other) == nil)
        guard let disabled = NativeAppPreferences(transport: ["restoreRecentVault": false]) else { throw Check.failed(#line) }
        try store.save(disabled); defaults.synchronize()
        let disabledChild = Process(); disabledChild.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]); disabledChild.arguments = ["--cold-disabled", suite]
        try disabledChild.run(); disabledChild.waitUntilExit(); try check(disabledChild.terminationStatus == 0)
        guard let chosen = NativeAppPreferences(transport: [
            "appearance": "dark", "listDensity": "compact", "idleMinutes": 2, "clipboardSeconds": 15,
            "backupEnabled": false, "backupLimit": 3, "restoreRecentVault": true, "restoreNavigation": true
        ]) else { throw Check.failed(#line) }
        try store.save(chosen); defaults.synchronize()
        let child = Process(); child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]); child.arguments = ["--cold",suite]
        try child.run(); child.waitUntilExit(); try check(child.terminationStatus == 0)
        print("PASS: bounded app preference storage and cold process")
    }
}
