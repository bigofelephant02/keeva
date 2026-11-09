import Foundation
private enum Check: Error { case failed(Int) }
private func check(_ value: @autoclosure () -> Bool, _ line: Int = #line) throws { if !value() { throw Check.failed(line) } }
@main struct Probe {
    static func main() throws {
        if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--cold-disabled" {
            guard let defaults = UserDefaults(suiteName: CommandLine.arguments[2]) else { throw Check.failed(#line) }
            let value = NativePreferencesStore(defaults: defaults).load()
            try check(!value.restoreRecentVault && value.idleMinutes == 5 && value.clipboardSeconds == 30)
            return
        }
        if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--cold" {
            guard let defaults = UserDefaults(suiteName: CommandLine.arguments[2]) else { throw Check.failed(#line) }
            let value = NativePreferencesStore(defaults: defaults).load()
            try check(value.appearance == .dark && value.listDensity == .compact && value.idleMinutes == 2 && value.clipboardSeconds == 15 && !value.backupEnabled && value.backupLimit == 3 && value.restoreRecentVault && value.restoreNavigation)
            return
        }
        let suite = "dev.keeplune.preferences-probe-" + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { throw Check.failed(#line) }
        defer { defaults.removePersistentDomain(forName: suite); defaults.synchronize() }
        let store = NativePreferencesStore(defaults: defaults)
        try check(store.load() == NativeAppPreferences())
        try check(store.load().restoreRecentVault)
        for a in ["system", "light", "dark"] {
            for minutes in NativeAppPreferences.idleChoices {
                for seconds in NativeAppPreferences.clipboardChoices {
                    for density in ["standard", "compact"] {
                        guard let value = NativeAppPreferences(transport: ["appearance":a,"listDensity":density,"idleMinutes":minutes,"clipboardSeconds":seconds,"backupEnabled":true,"backupLimit":12,"restoreRecentVault":false,"restoreNavigation":false]) else { throw Check.failed(#line) }
                        try store.save(value); try check(store.load() == value)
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
        let migrated = store.load()
        try check(migrated.appearance == .dark && migrated.listDensity == .standard && migrated.idleMinutes == 2 && migrated.clipboardSeconds == 15 && migrated.backupEnabled && migrated.backupLimit == 12 && migrated.restoreRecentVault)
        defaults.set(Data("invalid".utf8), forKey:"KeeplunePreferences.v1")
        try check(store.load() == NativeAppPreferences())
        defaults.set(Data(repeating:0,count:1025), forKey:"KeeplunePreferences.v1")
        try check(store.load() == NativeAppPreferences())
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
        var idle = NativeIdleLockPolicy(now: 100)
        try check(!idle.expired(at:399,minutes:5)); try check(idle.expired(at:400,minutes:5))
        idle.activity(at:399); try check(!idle.expired(at:698,minutes:5)); try check(idle.expired(at:699,minutes:5))
        idle.activity(at:Double.nan); idle.activity(at:Double.infinity); idle.activity(at:1)
        try check(idle.lastActivity == 399)
        try check(!idle.expired(at:Double.nan,minutes:5)); try check(!idle.expired(at:700,minutes:0))
        try check(idle.expired(at:459,minutes:1)); try check(!idle.expired(at:398,minutes:1))
        print("PASS: bounded app preferences, defaults, cold process and monotonic idle policy")
    }
}
