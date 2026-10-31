import Foundation
import CoreFoundation

enum NativeEntryMetadataFailure: Error { case invalid, conflict, revoked }

// Raw OS preference storage only. Ordering, normalization and limits belong to Flutter.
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
            "favorites": defaults.object(forKey: "KeepluneFavorites.v1." + suffix) ?? [String](),
            "recent": defaults.object(forKey: "KeepluneRecentEntries.v1." + suffix) ?? [String]()
        ]
        _ = try Self.versionArgument(raw["version"])
        guard raw["favorites"] is [String], raw["recent"] is [String],
              JSONSerialization.isValidJSONObject(raw),
              try JSONSerialization.data(withJSONObject: raw).count <= 512 * 1024 else {
            throw NativeEntryMetadataFailure.invalid
        }
        return raw
    }
    func read(source: Data, isCurrent: () -> Bool) throws -> [String: Any] {
        guard Thread.isMainThread, isCurrent() else { throw NativeEntryMetadataFailure.revoked }
        return try snapshot(source)
    }
    func compareAndSet(source: Data, expected: Int64, favorites: [String], recent: [String],
                       isCurrent: () -> Bool) throws -> [String: Any] {
        guard Thread.isMainThread, isCurrent() else { throw NativeEntryMetadataFailure.revoked }
        guard expected >= 0, expected < Int64.max else { throw NativeEntryMetadataFailure.invalid }
        let current = try snapshot(source)
        guard (current["version"] as? NSNumber)?.int64Value == expected else {
            throw NativeEntryMetadataFailure.conflict
        }
        let next: [String: Any] = ["version": expected + 1, "favorites": favorites, "recent": recent]
        guard try JSONSerialization.data(withJSONObject: next).count <= 512 * 1024 else {
            throw NativeEntryMetadataFailure.invalid
        }
        guard isCurrent() else { throw NativeEntryMetadataFailure.revoked }
        defaults.set(next, forKey: "KeepluneEntryMetadata.v2." + (try suffix(source)))
        return next
    }
}
