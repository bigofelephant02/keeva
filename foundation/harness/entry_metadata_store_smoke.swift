import Foundation
private enum Failed: Error { case invariant(Int) }
private func check(_ ok: Bool, line: Int = #line) throws { if !ok { throw Failed.invariant(line) } }
private func refuses(_ action: () throws -> Void) throws {
    do { try action() } catch is NativeEntryMetadataFailure { return }
    throw Failed.invariant(#line)
}
@main struct MetadataSmoke {
    static func main() {
        do {
            let name = "dev.keeplune.synthetic.metadata." + UUID().uuidString
            let defaults = UserDefaults(suiteName: name)!
            defer { defaults.removePersistentDomain(forName: name) }
            let a = Data(repeating: 1, count: 32), b = Data(repeating: 2, count: 32)
            let suffix = a.map { String(format: "%02x", $0) }.joined()
            defaults.set(["entry-a"], forKey: "KeepluneFavorites.v1." + suffix)
            defaults.set(["entry-b"], forKey: "KeepluneRecentEntries.v1." + suffix)
            let store = NativeEntryMetadataStore(defaults: defaults)
            let old = try store.read(source: a, isCurrent: { true })
            try check((old["version"] as? NSNumber)?.int64Value == 0 && (old["favorites"] as? [String]) == ["entry-a"])
            let first = try store.compareAndSet(source: a, expected: 0, favorites: ["entry-a", "entry-b"], recent: ["entry-b"], isCurrent: { true })
            try check((first["version"] as? NSNumber)?.int64Value == 1)
            try refuses { _ = try store.compareAndSet(source: a, expected: 0, favorites: [], recent: [], isCurrent: { true }) }
            try refuses { _ = try store.compareAndSet(source: a, expected: 1, favorites: [], recent: [], isCurrent: { false }) }
            var checks = 0
            try refuses { _ = try store.compareAndSet(source: a, expected: 1, favorites: [], recent: [], isCurrent: { checks += 1; return checks == 1 }) }
            let after = try store.read(source: a, isCurrent: { true })
            try check((after["version"] as? NSNumber)?.int64Value == 1 && (after["favorites"] as? [String]) == ["entry-a", "entry-b"])
            let other = try store.read(source: b, isCurrent: { true })
            try check((other["favorites"] as? [String])?.isEmpty == true)
            try check(defaults.array(forKey: "KeepluneFavorites.v1." + suffix) as? [String] == ["entry-a"])
            try refuses { _ = try store.read(source: Data(), isCurrent: { true }) }
            defaults.set(["version": true, "favorites": [String](), "recent": [String]()], forKey: "KeepluneEntryMetadata.v2." + suffix)
            try refuses { _ = try store.read(source: a, isCurrent: { true }) }
            try refuses { _ = try NativeEntryMetadataStore.versionArgument(true) }
            try refuses { _ = try NativeEntryMetadataStore.versionArgument(1.5) }
            defaults.set(["version": Int64.max - 1, "favorites": [String](), "recent": [String]()], forKey: "KeepluneEntryMetadata.v2." + suffix)
            _ = try store.compareAndSet(source: a, expected: Int64.max - 1, favorites: [], recent: [], isCurrent: { true })
            try check(((try store.read(source: a, isCurrent: { true }))["version"] as? NSNumber)?.int64Value == Int64.max)
            try refuses { _ = try store.compareAndSet(source: a, expected: Int64.max, favorites: [], recent: [], isCurrent: { true }) }
            print("PASS: raw preference CAS, legacy read, revoked writes, source isolation and malformed refusal")
        } catch { fputs("Metadata storage invariant failed: \(error)\n", stderr); exit(1) }
    }
}
