import Foundation
import KeepluneNative

// An OS launch capability adapter. Rust owns one-use authority and field reads.
enum NativeWebsiteLaunchBinding {
    private final class Request {
        let isCurrent: (UInt64) throws -> Bool
        let launch: (URL) -> Bool
        var failure: Error?
        init(isCurrent: @escaping (UInt64) throws -> Bool,
             launch: @escaping (URL) -> Bool) {
            self.isCurrent = isCurrent; self.launch = launch
        }
    }
    static func consume(host: UInt64, token: KlSessionToken, launchToken: UInt64,
                        isCurrent: @escaping (UInt64) throws -> Bool,
                        launch: @escaping (URL) -> Bool) throws {
        guard Thread.isMainThread else { throw NativeWebsiteFailure.stale }
        let request = Request(isCurrent: isCurrent, launch: launch)
        let status = kl_website_consume(host, token, launchToken, { context, bytes, length, revision in
            guard let context else { return UInt32(KL_INVALID_ARGUMENT) }
            let request = Unmanaged<Request>.fromOpaque(context).takeUnretainedValue()
            do {
                guard Thread.isMainThread, length <= 8192,
                      let bytes, let text = String(bytes: UnsafeBufferPointer(start: bytes, count: length), encoding: .utf8) else {
                    throw NativeWebsiteFailure.invalidAddress
                }
                let url = try NativeWebsiteLink.parse(text)
                try NativeWebsiteLink.open(url, isCurrent: { try request.isCurrent(revision) }, launch: request.launch)
                return UInt32(KL_OK)
            } catch {
                request.failure = error
                return UInt32(KL_INTERNAL)
            }
        }, Unmanaged.passUnretained(request).toOpaque())
        withExtendedLifetime(request) {}
        if let error = request.failure { throw error }
        guard status == KL_OK else { throw NativeCoreFailure(status: status) }
    }
}
