import Foundation
import Security
import LocalAuthentication

// Internal dlopen fixture only. Never include this source in an application.
// All item operations are memory-only; only inert ACL object construction uses
// Security. No policy evaluation, real Keychain item, credential log or file.
private final class FixtureContext: LAContext {
    override func invalidate() {}
}
private final class FixtureSecurity: NativeBiometricKeyStoreCalls, @unchecked Sendable {
    private struct Item { let ownership: Data; let payload: Data }
    private let lock = NSLock()
    private var items: [String: Item] = [:]
    private var readMode: UInt32 = 0
    func count() -> UInt32 { lock.lock(); defer { lock.unlock() }; return UInt32(items.count) }
    func mode(_ value: UInt32) { lock.lock(); defer { lock.unlock() }; readMode = value }
    func authenticationContext() -> LAContext { FixtureContext() }
    func accessControl(accessibility: CFString, flags: SecAccessControlCreateFlags) throws -> SecAccessControl {
        guard CFEqual(accessibility, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly), flags == .biometryCurrentSet,
              let control = SecAccessControlCreateWithFlags(nil, accessibility, flags, nil) else {
            throw NativeBiometricKeyStoreFailure(status: errSecParam)
        }
        return control
    }
    private func identity(_ value: CFDictionary) -> (String, Data)? {
        let query = value as! [String: Any]
        guard query[kSecClass as String] as? String == kSecClassGenericPassword as String,
              query[kSecAttrService as String] as? String == "dev.keeplune.biometric-key.v1",
              query[kSecUseDataProtectionKeychain as String] as? Bool == true,
              query[kSecAttrSynchronizable as String] as? Bool == false,
              let account = query[kSecAttrAccount as String] as? String,
              account.utf8.count == 128, account.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              let ownership = query[kSecAttrGeneric as String] as? Data, ownership.count == 32,
              query[kSecUseAuthenticationContext as String] is LAContext else { return nil }
        return (account, ownership)
    }
    func add(_ value: CFDictionary) -> OSStatus {
        guard let (account, ownership) = identity(value) else { return errSecParam }
        let query = value as! [String: Any]
        guard let data = query[kSecValueData as String] as? Data, data.count == 144,
              let control = query[kSecAttrAccessControl as String], CFGetTypeID(control as AnyObject) == SecAccessControlGetTypeID(),
              (query[kSecUseAuthenticationContext as String] as? LAContext)?.interactionNotAllowed == true else { return errSecParam }
        lock.lock(); defer { lock.unlock() }
        guard items[account] == nil else { return errSecDuplicateItem }
        items[account] = Item(ownership: ownership, payload: data)
        return errSecSuccess
    }
    func copyMatching(_ value: CFDictionary, result: inout CFTypeRef?) -> OSStatus {
        guard let (account, ownership) = identity(value) else { return errSecParam }
        let query = value as! [String: Any]
        guard query[kSecReturnData as String] as? Bool == true,
              query[kSecMatchLimit as String] as? String == kSecMatchLimitOne as String,
              (query[kSecUseAuthenticationContext as String] as? LAContext)?.interactionNotAllowed == false else { return errSecParam }
        lock.lock(); defer { lock.unlock() }
        switch readMode {
        case 1: return errSecUserCanceled
        case 2: return errSecNotAvailable
        default: break
        }
        guard let item = items[account], item.ownership == ownership else { return errSecItemNotFound }
        if readMode == 3 {
            let malformed: [UInt8] = [0]
            result = malformed.withUnsafeBufferPointer { CFDataCreate(nil, $0.baseAddress, $0.count)! }
        } else {
            var delivered = item.payload
            if readMode == 4 {
                // Preserve the complete 112-byte public envelope and framing;
                // only corrupt the synthetic password factor's final byte.
                delivered[143] ^= 1
            }
            result = delivered.withUnsafeBytes { CFDataCreate(nil, $0.bindMemory(to: UInt8.self).baseAddress, $0.count)! }
        }
        return errSecSuccess
    }
    func delete(_ value: CFDictionary) -> OSStatus {
        guard let (account, ownership) = identity(value) else { return errSecParam }
        let query = value as! [String: Any]
        guard (query[kSecUseAuthenticationContext as String] as? LAContext)?.interactionNotAllowed == true else { return errSecParam }
        lock.lock(); defer { lock.unlock() }
        guard let item = items[account], item.ownership == ownership else { return errSecItemNotFound }
        items.removeValue(forKey: account)
        return errSecSuccess
    }
}
private final class WeakFixtureSecurity { weak var value: FixtureSecurity?; init(_ value: FixtureSecurity) { self.value = value } }
private final class FixtureRegistry: @unchecked Sendable {
    static let shared = FixtureRegistry()
    private let lock = NSLock()
    private var providers: [UInt: WeakFixtureSecurity] = [:]
    func insert(_ context: UnsafeMutableRawPointer, calls: FixtureSecurity) {
        lock.lock(); defer { lock.unlock() }
        providers = providers.filter { $0.value.value != nil }
        providers[UInt(bitPattern: context)] = WeakFixtureSecurity(calls)
    }
    func get(_ context: UnsafeMutableRawPointer?) -> FixtureSecurity? {
        guard let context else { return nil }
        lock.lock(); defer { lock.unlock() }
        return providers[UInt(bitPattern: context)]?.value
    }
}
@_cdecl("kl_fixture_biometric_provider_create")
public func klFixtureBiometricProviderCreate() -> UnsafeMutableRawPointer {
    let calls = FixtureSecurity()
    let context = Unmanaged.passRetained(NativeBiometricProviderBridge(store: NativeBiometricKeyStore(calls: calls))).toOpaque()
    FixtureRegistry.shared.insert(context, calls: calls)
    return context
}
@_cdecl("kl_fixture_biometric_item_count")
public func klFixtureBiometricItemCount(_ context: UnsafeMutableRawPointer?) -> UInt32 {
    FixtureRegistry.shared.get(context)?.count() ?? 0
}
@_cdecl("kl_fixture_biometric_read_mode")
public func klFixtureBiometricReadMode(_ context: UnsafeMutableRawPointer?, _ mode: UInt32) {
    FixtureRegistry.shared.get(context)?.mode(mode)
}
