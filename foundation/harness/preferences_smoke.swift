import Foundation
private enum Check: Error { case failed(Int) }
private func check(_ value: @autoclosure () throws -> Bool, _ line: Int = #line) throws { if try !value() { throw Check.failed(line) } }
@main struct Probe {
    static func main() throws {
        if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--cold-disabled" {
            guard let defaults = UserDefaults(suiteName: CommandLine.arguments[2]) else { throw Check.failed(#line) }
            let value = try NativePreferencesStore(defaults: defaults).load()
            try check(!value.restoreRecentVault && value.idleMinutes == 5 && value.clipboardSeconds == 30)
            return
        }
        if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--cold" {
            guard let defaults = UserDefaults(suiteName: CommandLine.arguments[2]) else { throw Check.failed(#line) }
            let value = try NativePreferencesStore(defaults: defaults).load()
            try check(value.appearance == .dark && value.listDensity == .compact && value.idleMinutes == 2 && value.clipboardSeconds == 15 && !value.backupEnabled && value.backupLimit == 3 && value.restoreRecentVault && value.restoreNavigation)
            return
        }
        let suite = "dev.keeplune.preferences-probe-" + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { throw Check.failed(#line) }
        defer { defaults.removePersistentDomain(forName: suite); defaults.synchronize() }
        let store = NativePreferencesStore(defaults: defaults)
        try check(try store.load() == NativeAppPreferences())
        try check(try store.load().restoreRecentVault)
        for a in ["system", "light", "dark"] {
            for minutes in NativeAppPreferences.idleChoices {
                for seconds in NativeAppPreferences.clipboardChoices {
                    for density in ["standard", "compact"] {
                        guard let value = NativeAppPreferences(transport: ["appearance":a,"listDensity":density,"idleMinutes":minutes,"clipboardSeconds":seconds,"backupEnabled":true,"backupLimit":12,"restoreRecentVault":false,"restoreNavigation":false]) else { throw Check.failed(#line) }
                        try store.save(value); try check(try store.load() == value)
                    }
                }
            }
        }
        for bad: [String: Any] in [
            ["appearance":"other","listDensity":"standard","idleMinutes":5,"clipboardSeconds":30],
            ["appearance":"system","listDensity":"other","idleMinutes":5,"clipboardSeconds":30],
            ["appearance":"system","idleMinutes":5,"clipboardSeconds":30],
            ["appearance":"system","listDensity":"standard","idleMinutes":0,"clipboardSeconds":30],
            ["appearance":"system","listDensity":"standard","idleMinutes":5,"clipboardSeconds":0],
            ["appearance":"system","listDensity":"standard","idleMinutes":true,"clipboardSeconds":30],
            ["appearance":"system","listDensity":"standard","idleMinutes":5.5,"clipboardSeconds":30],
            ["appearance":"system","listDensity":"standard","idleMinutes":Double.nan,"clipboardSeconds":30],
            ["appearance":"system","listDensity":"standard","idleMinutes":5,"clipboardSeconds":30,"extra":"refused"]
        ] { try check(NativeAppPreferences(transport: bad) == nil) }
        var invalidRestore = NativeAppPreferences().transport
        invalidRestore["restoreRecentVault"] = 1
        try check(NativeAppPreferences(transport: invalidRestore) == nil)
        invalidRestore["restoreRecentVault"] = true
        try check(NativeAppPreferences(transport: invalidRestore)?.restoreRecentVault == true)
        defaults.set(Data(#"{"appearance":"dark","idleMinutes":2,"clipboardSeconds":15}"#.utf8), forKey:"KeeplunePreferences.v1")
        let migrated = try store.load()
        try check(migrated.appearance == .dark && migrated.listDensity == .standard && migrated.idleMinutes == 2 && migrated.clipboardSeconds == 15 && migrated.backupEnabled && migrated.backupLimit == 12 && migrated.restoreRecentVault)
        for corrupt in [Data("invalid".utf8), Data(repeating: 0, count: 1025),
                        Data(#"{"backupEnabled":null}"#.utf8)] {
            defaults.set(corrupt, forKey: "KeeplunePreferences.v1")
            try check((try? store.load()) == nil)
        }
        try check(!migrated.restoreNavigation)
        var badNavigation = NativeAppPreferences().transport
        badNavigation["restoreNavigation"] = 1
        try check(NativeAppPreferences(transport: badNavigation) == nil)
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
        var disabled = NativeAppPreferences(); disabled.restoreRecentVault = false
        try store.save(disabled); defaults.synchronize()
        let disabledChild = Process(); disabledChild.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]); disabledChild.arguments = ["--cold-disabled", suite]
        try disabledChild.run(); disabledChild.waitUntilExit(); try check(disabledChild.terminationStatus == 0)
        var chosen = NativeAppPreferences(); chosen.appearance = .dark; chosen.listDensity = .compact; chosen.idleMinutes = 2; chosen.clipboardSeconds = 15; chosen.backupEnabled = false; chosen.backupLimit = 3; chosen.restoreRecentVault = true; chosen.restoreNavigation = true
        try store.save(chosen); defaults.synchronize()
        let child = Process(); child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]); child.arguments = ["--cold",suite]
        try child.run(); child.waitUntilExit(); try check(child.terminationStatus == 0)
        print("PASS: bounded app preferences, defaults and cold process")
    }
}
