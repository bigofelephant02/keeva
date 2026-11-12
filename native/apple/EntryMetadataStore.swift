import Foundation
import CoreFoundation

enum NativeEntryMetadataFailure: Error { case invalid, revoked }

// Read-only adapter for migrating legacy favorites into Rust-owned storage.
final class NativeEntryMetadataStore {
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    static func versionArgument(_ raw: Any?) throws -> Int64 {
        guard let number = raw as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              !["f", "d"].contains(String(cString: number.objCType)), number.int64Value >= 0 else {
            throw NativeEntryMetadataFailure.invalid
        }
        return number.int64Value
    }
    private func suffix(_ source: Data) throws -> String {
        guard source.count == 32 else { throw NativeEntryMetadataFailure.invalid }
        return source.map { String(format: "%02x", $0) }.joined()
    }
    private func snapshot(_ source: Data) throws -> [String: Any] {
        let suffix = try suffix(source)
        let key = "KeepluneEntryMetadata.v2." + suffix
        if defaults.object(forKey: key) != nil && defaults.dictionary(forKey: key) == nil {
            throw NativeEntryMetadataFailure.invalid
        }
        let raw = defaults.dictionary(forKey: key) ?? [
            "version": 0,
            "favorites": defaults.object(forKey: "KeepluneFavorites.v1." + suffix) ?? [String]()
        ]
        let version = try Self.versionArgument(raw["version"])
        guard let favorites = raw["favorites"] as? [String] else {
            throw NativeEntryMetadataFailure.invalid
        }
        let snapshot: [String: Any] = ["version": version, "favorites": favorites]
        guard try JSONSerialization.data(withJSONObject: snapshot).count <= 512 * 1024 else {
            throw NativeEntryMetadataFailure.invalid
        }
        return snapshot
    }
    func read(source: Data, isCurrent: () -> Bool) throws -> [String: Any] {
        guard Thread.isMainThread, isCurrent() else { throw NativeEntryMetadataFailure.revoked }
        return try snapshot(source)
    }
}
