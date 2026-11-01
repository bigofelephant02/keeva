import Foundation
import Security
import LocalAuthentication

// Apple contracts (markdown reviewed for this adapter):
// https://developer.apple.com/tutorials/data/documentation/security/ksecattrgeneric.md
// https://developer.apple.com/tutorials/data/documentation/security/secitemdelete(_:).md
// https://developer.apple.com/tutorials/data/documentation/security/search-attribute-keys-and-values.md
// https://developer.apple.com/tutorials/data/documentation/security/ksecusedataprotectionkeychain.md
// https://developer.apple.com/tutorials/data/documentation/security/secaccesscontrolcreateflags/biometrycurrentset.md
// https://developer.apple.com/tutorials/data/documentation/security/ksecattraccessiblewhenpasscodesetthisdeviceonly.md
// https://developer.apple.com/tutorials/data/documentation/localauthentication/accessing-keychain-items-with-face-id-or-touch-id.md

// OS capability only. Rust chooses opaque record IDs, material provenance,
// enrollment eligibility, epochs and revocation. Never call through Dart.
struct NativeBiometricKeyStoreFailure: Error, Equatable {
    enum Kind: Equatable { case canceled, unavailable, notFound, duplicate, authenticationFailed, system }
    let status: OSStatus
    var kind: Kind {
        switch status {
        case errSecUserCanceled: return .canceled
        case errSecNotAvailable, errSecInteractionNotAllowed, errSecMissingEntitlement, errSecUnimplemented:
            return .unavailable
        case errSecItemNotFound: return .notFound
        case errSecDuplicateItem: return .duplicate
        case errSecAuthFailed: return .authenticationFailed
        default: return .system
        }
    }
}

// All Security operations are injectable. The synthetic harness never invokes
// the system implementation's add/copy/delete methods or an authentication UI.
protocol NativeBiometricKeyStoreCalls {
    func accessControl(accessibility: CFString, flags: SecAccessControlCreateFlags) throws -> SecAccessControl
    func add(_ attributes: CFDictionary) -> OSStatus
    func copyMatching(_ query: CFDictionary, result: inout CFTypeRef?) -> OSStatus
    func delete(_ query: CFDictionary) -> OSStatus
    func authenticationContext() -> LAContext
}

struct NativeSystemBiometricKeyStoreCalls: NativeBiometricKeyStoreCalls {
    func accessControl(accessibility: CFString, flags: SecAccessControlCreateFlags) throws -> SecAccessControl {
        var failure: Unmanaged<CFError>?
        guard let control = SecAccessControlCreateWithFlags(nil, accessibility, flags, &failure) else {
            let error = failure?.takeRetainedValue()
            let code = error.flatMap { OSStatus(exactly: CFErrorGetCode($0)) } ?? errSecParam
            throw NativeBiometricKeyStoreFailure(status: code)
        }
        return control
    }
    func add(_ attributes: CFDictionary) -> OSStatus { SecItemAdd(attributes, nil) }
    func copyMatching(_ query: CFDictionary, result: inout CFTypeRef?) -> OSStatus { SecItemCopyMatching(query, &result) }
    func delete(_ query: CFDictionary) -> OSStatus { SecItemDelete(query) }
    func authenticationContext() -> LAContext { LAContext() }
}

// One Rust-owned in-flight OS operation. Cancellation can precede context
// creation and permanently prevents this operation from starting another query.
// No secret or business identity is stored here.
final class NativeBiometricOperation: @unchecked Sendable {
    private let lock = NSLock()
    private var canceled = false
    private var contexts: [ObjectIdentifier: LAContext] = [:]
    func check() throws {
        lock.lock(); defer { lock.unlock() }
        if canceled { throw NativeBiometricKeyStoreFailure(status: errSecUserCanceled) }
    }
    func attach(_ context: LAContext) throws {
        lock.lock()
        if canceled {
            lock.unlock()
            context.invalidate()
            throw NativeBiometricKeyStoreFailure(status: errSecUserCanceled)
        }
        contexts[ObjectIdentifier(context)] = context
        lock.unlock()
    }
    func detach(_ context: LAContext) {
        lock.lock(); defer { lock.unlock() }
        contexts.removeValue(forKey: ObjectIdentifier(context))
    }
    func cancel() {
        lock.lock()
        canceled = true
        let active = Array(contexts.values)
        lock.unlock()
        // invalidate can release a blocked Security query. Never hold this lock
        // across an OS call, a Rust visitor, or context invalidation.
        for context in active { context.invalidate() }
    }
}

final class NativeBiometricKeyStore {
    private static let service = "dev.keeplune.biometric-key.v1"
    private static let maximumRecordBytes = 128
    private static let maximumMaterialBytes = 4096
    private let calls: NativeBiometricKeyStoreCalls
    init(calls: NativeBiometricKeyStoreCalls = NativeSystemBiometricKeyStoreCalls()) { self.calls = calls }

    private func locator(_ record: Data, ownership: Data) throws -> [String: Any] {
        guard !record.isEmpty, record.count <= Self.maximumRecordBytes,
              ownership.count == 32 else {
            throw NativeBiometricKeyStoreFailure(status: errSecParam)
        }
        // Only the opaque, non-secret record locator becomes a Keychain account
        // string. Key material is never encoded, normalized or converted to text.
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: Self.service,
                kSecAttrAccount as String: record.map { String(format: "%02x", $0) }.joined(),
                kSecAttrSynchronizable as String: false,
                kSecUseDataProtectionKeychain as String: true]
        query[kSecAttrGeneric as String] = ownership as CFData
        return query
    }
    private func context(reason: String, interactive: Bool) -> LAContext {
        let context = calls.authenticationContext()
        context.localizedReason = reason
        context.localizedFallbackTitle = ""
        context.touchIDAuthenticationAllowableReuseDuration = 0
        context.interactionNotAllowed = !interactive
        return context
    }
    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw NativeBiometricKeyStoreFailure(status: status) }
    }

    // Add only: a duplicate is reported unchanged. Replacing a binding is a Rust
    // decision and must never overwrite another record through an update query.
    // This store is noninteractive: SecItemAdd success means only that OS storage
    // accepted the item. Rust must request an interactive read and validate the
    // returned material before treating biometric configuration as complete.
    // The provider never performs that business verification automatically.
    @discardableResult
    func store(record: Data, material: UnsafeRawBufferPointer, ownership: Data, operation: NativeBiometricOperation? = nil) throws -> OSStatus {
        var query = try locator(record, ownership: ownership)
        guard !material.isEmpty, material.count <= Self.maximumMaterialBytes,
              let bytes = material.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
            throw NativeBiometricKeyStoreFailure(status: errSecParam)
        }
        guard let borrowed = CFDataCreateWithBytesNoCopy(kCFAllocatorDefault, bytes, material.count, kCFAllocatorNull) else {
            throw NativeBiometricKeyStoreFailure(status: errSecAllocate)
        }
        let control = try calls.accessControl(accessibility: kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
                                              flags: .biometryCurrentSet)
        let context = context(reason: "", interactive: false)
        try operation?.attach(context)
        defer { operation?.detach(context); context.invalidate() }
        query[kSecAttrAccessControl as String] = control
        query[kSecUseAuthenticationContext as String] = context
        query[kSecValueData as String] = borrowed
        let status = calls.add(query as CFDictionary)
        try operation?.check()
        try check(status)
        return status
    }

    // The Security-owned CFData is borrowed synchronously and released on every
    // path. No Swift Data/String result or plaintext cache crosses this API.
    // The consumer must not retain the pointer beyond this closure.
    func withMaterial<T>(record: Data, reason: String, ownership: Data, interactive: Bool = true, operation: NativeBiometricOperation? = nil,
                         _ consume: (UnsafeRawBufferPointer) throws -> T) throws -> T {
        var query = try locator(record, ownership: ownership)
        guard (!interactive || !reason.isEmpty), reason.utf8.count <= 512 else {
            throw NativeBiometricKeyStoreFailure(status: errSecParam)
        }
        let context = context(reason: reason, interactive: interactive)
        try operation?.attach(context)
        defer { operation?.detach(context); context.invalidate() }
        query[kSecUseAuthenticationContext as String] = context
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        defer { result = nil }
        let status = calls.copyMatching(query as CFDictionary, result: &result)
        try operation?.check()
        try check(status)
        guard let result, CFGetTypeID(result) == CFDataGetTypeID() else {
            throw NativeBiometricKeyStoreFailure(status: errSecDecode)
        }
        let data = unsafeDowncast(result, to: CFData.self)
        let count = CFDataGetLength(data)
        guard count > 0, count <= Self.maximumMaterialBytes, let bytes = CFDataGetBytePtr(data) else {
            throw NativeBiometricKeyStoreFailure(status: errSecDecode)
        }
        try operation?.check()
        return try consume(UnsafeRawBufferPointer(start: bytes, count: count))
    }

    // A single OS conditional delete: no prior material read and no fallback to
    // an account-only delete if the opaque, non-secret ownership tag differs.
    @discardableResult
    func deleteOwned(record: Data, ownership: Data, operation: NativeBiometricOperation? = nil) throws -> OSStatus {
        var query = try locator(record, ownership: ownership)
        let context = context(reason: "", interactive: false)
        try operation?.attach(context)
        defer { operation?.detach(context); context.invalidate() }
        query[kSecUseAuthenticationContext as String] = context
        let status = calls.delete(query as CFDictionary)
        try operation?.check()
        try check(status)
        return status
    }

}
