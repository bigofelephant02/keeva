import Foundation
import Security

// Raw synchronous OS bridge. All pointers are trusted Rust/native caller borrows;
// they must remain valid for their stated lengths. No address reaches Dart.
// release may only occur after every synchronous call/cancel using that handle
// has returned. Operation strongly retains provider until its own release.
final class NativeBiometricProviderBridge {
    let store: NativeBiometricKeyStore
    init(store: NativeBiometricKeyStore = NativeBiometricKeyStore()) { self.store = store }
}
final class NativeBiometricBridgeOperation {
    let provider: NativeBiometricProviderBridge
    let cancellation = NativeBiometricOperation()
    init(provider: NativeBiometricProviderBridge) { self.provider = provider }
}
public typealias NativeBiometricBorrowVisitor = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<UInt8>?, UInt64) -> Void

private func bridge(_ context: UnsafeMutableRawPointer?, _ operation: UnsafeMutableRawPointer?) throws -> NativeBiometricBridgeOperation {
    guard let context, let operation else { throw NativeBiometricKeyStoreFailure(status: errSecParam) }
    let provider = Unmanaged<NativeBiometricProviderBridge>.fromOpaque(context).takeUnretainedValue()
    let value = Unmanaged<NativeBiometricBridgeOperation>.fromOpaque(operation).takeUnretainedValue()
    guard value.provider === provider else { throw NativeBiometricKeyStoreFailure(status: errSecParam) }
    try value.cancellation.check()
    return value
}
private func status(_ body: () throws -> Void) -> Int32 {
    do { try body(); return errSecSuccess }
    catch let error as NativeBiometricKeyStoreFailure { return error.status }
    catch { return errSecInternalComponent }
}
private func metadata(_ pointer: UnsafePointer<UInt8>?, _ count: UInt64, expected: UInt64) throws -> Data {
    guard count == expected, let pointer else { throw NativeBiometricKeyStoreFailure(status: errSecParam) }
    // Only public opaque locator/ownership metadata is copied. Payload is borrowed.
    return Data(bytes: pointer, count: Int(expected))
}

@_cdecl("kl_swift_biometric_provider_create")
public func klSwiftBiometricProviderCreate() -> UnsafeMutableRawPointer {
    Unmanaged.passRetained(NativeBiometricProviderBridge()).toOpaque()
}
@_cdecl("kl_swift_biometric_provider_retain")
public func klSwiftBiometricProviderRetain(_ context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    _ = Unmanaged<NativeBiometricProviderBridge>.fromOpaque(context).retain()
}
@_cdecl("kl_swift_biometric_provider_release")
public func klSwiftBiometricProviderRelease(_ context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    Unmanaged<NativeBiometricProviderBridge>.fromOpaque(context).release()
}
@_cdecl("kl_swift_biometric_operation_create")
public func klSwiftBiometricOperationCreate(_ context: UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer? {
    guard let context else { return nil }
    let provider = Unmanaged<NativeBiometricProviderBridge>.fromOpaque(context).takeUnretainedValue()
    return Unmanaged.passRetained(NativeBiometricBridgeOperation(provider: provider)).toOpaque()
}
@_cdecl("kl_swift_biometric_operation_cancel")
public func klSwiftBiometricOperationCancel(_ context: UnsafeMutableRawPointer?, _ operation: UnsafeMutableRawPointer?) {
    guard let context, let operation else { return }
    let provider = Unmanaged<NativeBiometricProviderBridge>.fromOpaque(context).takeUnretainedValue()
    let value = Unmanaged<NativeBiometricBridgeOperation>.fromOpaque(operation).takeUnretainedValue()
    guard value.provider === provider else { return }
    value.cancellation.cancel()
}
@_cdecl("kl_swift_biometric_operation_release")
public func klSwiftBiometricOperationRelease(_ context: UnsafeMutableRawPointer?, _ operation: UnsafeMutableRawPointer?) {
    guard let context, let operation else { return }
    let provider = Unmanaged<NativeBiometricProviderBridge>.fromOpaque(context).takeUnretainedValue()
    let borrowed = Unmanaged<NativeBiometricBridgeOperation>.fromOpaque(operation).takeUnretainedValue()
    guard borrowed.provider === provider else { return }
    let value = Unmanaged<NativeBiometricBridgeOperation>.fromOpaque(operation).takeRetainedValue()
    value.cancellation.cancel()
}
@_cdecl("kl_swift_biometric_add")
public func klSwiftBiometricAdd(_ context: UnsafeMutableRawPointer?, _ operation: UnsafeMutableRawPointer?,
    _ locator: UnsafePointer<UInt8>?, _ locatorCount: UInt64,
    _ owner: UnsafePointer<UInt8>?, _ ownerCount: UInt64,
    _ payload: UnsafePointer<UInt8>?, _ payloadCount: UInt64) -> Int32 {
    status {
        let call = try bridge(context, operation)
        let record = try metadata(locator, locatorCount, expected: 64)
        let ownership = try metadata(owner, ownerCount, expected: 32)
        guard payloadCount == 144, let payload else { throw NativeBiometricKeyStoreFailure(status: errSecParam) }
        try call.provider.store.store(record: record,
            material: UnsafeRawBufferPointer(start: payload, count: 144), ownership: ownership, operation: call.cancellation)
    }
}
@_cdecl("kl_swift_biometric_read")
public func klSwiftBiometricRead(_ context: UnsafeMutableRawPointer?, _ operation: UnsafeMutableRawPointer?,
    _ locator: UnsafePointer<UInt8>?, _ locatorCount: UInt64,
    _ owner: UnsafePointer<UInt8>?, _ ownerCount: UInt64,
    _ visitorContext: UnsafeMutableRawPointer?, _ visitor: NativeBiometricBorrowVisitor?) -> Int32 {
    status {
        let call = try bridge(context, operation)
        let record = try metadata(locator, locatorCount, expected: 64)
        let ownership = try metadata(owner, ownerCount, expected: 32)
        guard let visitor else { throw NativeBiometricKeyStoreFailure(status: errSecParam) }
        try call.provider.store.withMaterial(record: record, reason: "使用 Touch ID 验证密码库", ownership: ownership,
            operation: call.cancellation) { bytes in
            // Core must also fence the visitor against lifecycle revocation;
            // cancellation can race any synchronous borrow already in progress.
            try call.cancellation.check()
            guard bytes.count == 144 else { throw NativeBiometricKeyStoreFailure(status: errSecDecode) }
            visitor(visitorContext, bytes.baseAddress?.assumingMemoryBound(to: UInt8.self), UInt64(bytes.count))
        }
    }
}
@_cdecl("kl_swift_biometric_delete")
public func klSwiftBiometricDelete(_ context: UnsafeMutableRawPointer?,
    _ locator: UnsafePointer<UInt8>?, _ locatorCount: UInt64,
    _ owner: UnsafePointer<UInt8>?, _ ownerCount: UInt64) -> Int32 {
    status {
        guard let context else { throw NativeBiometricKeyStoreFailure(status: errSecParam) }
        let provider = Unmanaged<NativeBiometricProviderBridge>.fromOpaque(context).takeUnretainedValue()
        // Cleanup deliberately uses a fresh noninteractive OS context, even if
        // the enrollment operation has already been canceled.
        try provider.store.deleteOwned(record: metadata(locator, locatorCount, expected: 64),
            ownership: metadata(owner, ownerCount, expected: 32))
    }
}
