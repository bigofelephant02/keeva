import Foundation
import CoreFoundation
import KeepluneNative

enum NativeEntryMetadataFailure: Error { case invalid, revoked }

// Native reads one requested preference key. Rust decides import precedence.
final class NativeEntryMetadataStore {
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private final class Snapshot {
        let defaults: UserDefaults
        let suffix: String
        init(_ defaults: UserDefaults, _ source: Data) {
            self.defaults = defaults
            self.suffix = source.map { String(format: "%02x", $0) }.joined()
        }

        func bytes(_ format: UInt32) throws -> Data? {
            let prefix = format == 2 ? "KeepluneEntryMetadata.v2." : "KeepluneFavorites.v1."
            guard let raw = defaults.object(forKey: prefix + suffix) else { return nil }
            if format == 2, let version = (raw as? [String: Any])?["version"] as? NSNumber {
                // JSON may serialize an integral double as an integer. Preserve
                // the old preference's distinction between storage types.
                guard CFGetTypeID(version) != CFBooleanGetTypeID(),
                      !["f", "d"].contains(String(cString: version.objCType)) else {
                    throw NativeEntryMetadataFailure.invalid
                }
            }
            return try JSONSerialization.data(withJSONObject: raw, options: [.fragmentsAllowed])
        }
    }

    func read(source: Data, isCurrent: () -> Bool) throws -> [String: Any] {
        guard Thread.isMainThread, isCurrent() else { throw NativeEntryMetadataFailure.revoked }
        guard source.count == 32 else { throw NativeEntryMetadataFailure.invalid }
        let snapshot = Snapshot(defaults, source)
        var payload = Data(count: 512 * 1024)
        var length = 0
        let status = withExtendedLifetime(snapshot) {
            payload.withUnsafeMutableBytes { buffer in
                kl_select_legacy_favorites({ raw, format, out, capacity, length in
                    guard let raw, let out, let length else { return UInt32(KL_INVALID_ARGUMENT) }
                    let snapshot = Unmanaged<Snapshot>.fromOpaque(raw).takeUnretainedValue()
                    do {
                        guard let data = try snapshot.bytes(format) else { return UInt32(KL_NOT_FOUND) }
                        guard data.count <= capacity else { return UInt32(KL_RESOURCE_LIMIT) }
                        data.copyBytes(to: out, count: data.count)
                        length.pointee = data.count
                        return UInt32(KL_OK)
                    } catch { return UInt32(KL_INVALID_ARGUMENT) }
                }, Unmanaged.passUnretained(snapshot).toOpaque(), buffer.bindMemory(to: UInt8.self).baseAddress,
                   buffer.count, &length)
            }
        }
        guard status == KL_OK, length <= payload.count,
              let value = try JSONSerialization.jsonObject(with: payload.prefix(length)) as? [String: Any] else {
            throw NativeEntryMetadataFailure.invalid
        }
        guard isCurrent() else { throw NativeEntryMetadataFailure.revoked }
        return value
    }
}
