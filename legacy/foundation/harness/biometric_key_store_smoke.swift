import Foundation
import Security
import LocalAuthentication

private enum SyntheticFailure: Error { case invariant(Int), consumer }
private func require(_ value: @autoclosure () throws -> Bool, line: Int = #line) throws {
    if try !value() { throw SyntheticFailure.invariant(line) }
}
private func rejected(_ expected: OSStatus, _ action: () throws -> Void) throws {
    do { try action() }
    catch let failure as NativeBiometricKeyStoreFailure {
        try require(failure.status == expected)
        return
    }
    throw SyntheticFailure.invariant(#line)
}

private final class SyntheticContext: LAContext {
    var invalidations = 0
    override func invalidate() { invalidations += 1 }
}

// A memory-only synthetic Keychain. Only ACL object construction uses Security;
// it neither reads/writes a real item nor evaluates any authentication policy.
private final class SyntheticSecurity: NativeBiometricKeyStoreCalls {
    var records: [String: Data] = [:]
    var owners: [String: Data] = [:]
    var replacementOwnerBeforeDelete: Data?
    var queries: [[String: Any]] = []
    var controls: [(CFString, SecAccessControlCreateFlags)] = []
    var contexts: [SyntheticContext] = []
    var addStatus: OSStatus?
    var readStatus: OSStatus?
    var deleteStatus: OSStatus?
    var controlStatus: OSStatus?
    var malformedResult: CFTypeRef?
    var useMalformedResult = false
    var addCount = 0, readCount = 0, deleteCount = 0
    var materialAddress: UnsafeRawPointer?
    var expectedStoreAddress: UnsafeRawPointer?
    private func dictionary(_ value: CFDictionary) -> [String: Any] { value as! [String: Any] }
    private func key(_ query: [String: Any]) -> String {
        (query[kSecAttrService as String] as! String) + ":" + (query[kSecAttrAccount as String] as! String)
    }
    private func observe(_ query: [String: Any]) {
        var metadata = query
        metadata.removeValue(forKey: kSecValueData as String)
        queries.append(metadata)
    }
    private func matchesOwnership(_ query: [String: Any]) -> Bool {
        guard let expected = query[kSecAttrGeneric as String] as? Data else { return false }
        return owners[key(query)] == expected
    }
    func accessControl(accessibility: CFString, flags: SecAccessControlCreateFlags) throws -> SecAccessControl {
        controls.append((accessibility, flags))
        if let controlStatus { throw NativeBiometricKeyStoreFailure(status: controlStatus) }
        var error: Unmanaged<CFError>?
        guard let control = SecAccessControlCreateWithFlags(nil, accessibility, flags, &error) else {
            throw SyntheticFailure.invariant(#line)
        }
        return control
    }
    func authenticationContext() -> LAContext {
        let context = SyntheticContext()
        contexts.append(context)
        return context
    }
    func add(_ attributes: CFDictionary) -> OSStatus {
        addCount += 1
        let query = dictionary(attributes)
        observe(query)
        let data = query[kSecValueData as String] as! CFData
        let address = UnsafeRawPointer(CFDataGetBytePtr(data))
        if let expectedStoreAddress, expectedStoreAddress != address { return errSecDecode }
        if let addStatus { return addStatus }
        let name = key(query)
        if records[name] != nil { return errSecDuplicateItem }
        owners[name] = query[kSecAttrGeneric as String] as? Data
        records[name] = Data(bytes: CFDataGetBytePtr(data)!, count: CFDataGetLength(data))
        return errSecSuccess
    }
    func copyMatching(_ value: CFDictionary, result: inout CFTypeRef?) -> OSStatus {
        readCount += 1
        let query = dictionary(value)
        observe(query)
        if let readStatus { return readStatus }
        if useMalformedResult { result = malformedResult; return errSecSuccess }
        guard let data = records[key(query)], matchesOwnership(query) else { return errSecItemNotFound }
        let owned = data.withUnsafeBytes { CFDataCreate(nil, $0.bindMemory(to: UInt8.self).baseAddress!, $0.count)! }
        materialAddress = UnsafeRawPointer(CFDataGetBytePtr(owned))
        result = owned
        return errSecSuccess
    }
    func delete(_ value: CFDictionary) -> OSStatus {
        deleteCount += 1
        let query = dictionary(value)
        observe(query)
        if let deleteStatus { return deleteStatus }
        if let replacementOwnerBeforeDelete { owners[key(query)] = replacementOwnerBeforeDelete }
        guard matchesOwnership(query), records[key(query)] != nil else { return errSecItemNotFound }
        owners.removeValue(forKey: key(query))
        records.removeValue(forKey: key(query))
        return errSecSuccess
    }
}

private final class SyntheticCapability: NativeBiometricCapabilityCalls {
    let identity: Bool, biometric: Bool
    var policyCalls = 0
    init(identity: Bool, biometric: Bool) { self.identity = identity; self.biometric = biometric }
    func hasSignedDataProtectionIdentity() -> Bool { identity }
    func canEvaluateBiometrics() -> Bool { policyCalls += 1; return biometric }
}

@main
struct BiometricKeyStoreSmoke {
    static func main() {
        do {
            try run()
            print("PASS: synthetic biometric Keychain attributes, exact records, conditional ownership, borrowed bytes, cancellation and failures; no real Keychain operations or biometric prompts")
        } catch SyntheticFailure.invariant(let line) {
            fputs("BIOMETRIC_SYNTHETIC_FAILURE_\(line)\n", stderr)
            exit(1)
        } catch {
            fputs("BIOMETRIC_SYNTHETIC_FAILURE\n", stderr)
            exit(1)
        }
    }
    private static func run() throws {
        for identity in [false, true] { for biometric in [false, true] {
            let capability = SyntheticCapability(identity: identity, biometric: biometric)
            try require(NativeBiometricCapability.available(calls: capability) == (identity && biometric))
            try require(capability.policyCalls == (identity ? 1 : 0))
        } }
        try require(NativeBiometricCapability.hasIdentity(team: "SYNTHETIC1", identifier: "dev.synthetic.app", applicationIdentifier: "SYNTHETIC1.dev.synthetic.app", accessGroups: nil))
        try require(!NativeBiometricCapability.hasIdentity(team: "", identifier: "dev.synthetic.app", applicationIdentifier: nil, accessGroups: nil))
        try require(!NativeBiometricCapability.hasIdentity(team: "SYNTHETIC1", identifier: "dev.synthetic.app", applicationIdentifier: "OTHERTEAM.dev.synthetic.app", accessGroups: nil))
        try require(NativeBiometricCapability.hasIdentity(team: "SYNTHETIC1", identifier: "dev.synthetic.app", applicationIdentifier: nil, accessGroups: ["SYNTHETIC1.private"]))
        try require(!NativeBiometricCapability.hasIdentity(team: "SYNTHETIC1", identifier: "dev.synthetic.app", applicationIdentifier: nil, accessGroups: ["OTHERTEAM.private", "SYNTHETIC1.*"]))
        let calls = SyntheticSecurity(), store = NativeBiometricKeyStore(calls: calls)
        let first = Data([0x17, 0x01]), second = Data([0x17, 0x02])
        let fixtureOwnership = Data(repeating: 0x63, count: 32)
        let material = Data((0..<32).map(UInt8.init)), other = Data(repeating: 0xA7, count: 32)
        try material.withUnsafeBytes { bytes in
            calls.expectedStoreAddress = bytes.baseAddress
            try require(try store.store(record: first, material: bytes, ownership: fixtureOwnership) == errSecSuccess)
        }
        calls.expectedStoreAddress = nil
        try require(calls.addCount == 1 && calls.readCount == 0 && calls.deleteCount == 0)
        try require(calls.controls.count == 1)
        try require(CFEqual(calls.controls[0].0, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly))
        try require(calls.controls[0].1 == .biometryCurrentSet)
        try require(calls.contexts[0].interactionNotAllowed && calls.contexts[0].invalidations == 1)
        let added = calls.queries[0]
        try require(CFGetTypeID(added[kSecAttrAccessControl as String]! as AnyObject) == SecAccessControlGetTypeID())
        try require(added[kSecAttrAccessible as String] == nil)
        try other.withUnsafeBytes { bytes in
            try rejected(errSecDuplicateItem) { _ = try store.store(record: first, material: bytes, ownership: fixtureOwnership) }
            _ = try store.store(record: second, material: bytes, ownership: fixtureOwnership)
        }
        try require(calls.records.count == 2 && calls.deleteCount == 0)
        let read = try store.withMaterial(record: first, reason: "Synthetic authentication", ownership: fixtureOwnership) { bytes in
            try require(bytes.baseAddress == calls.materialAddress)
            try require(bytes.elementsEqual(material))
            return bytes.count
        }
        try require(read == 32)
        let context = calls.contexts.last!
        try require(!context.interactionNotAllowed && context.invalidations == 1)
        try require(context.localizedFallbackTitle == "" && context.touchIDAuthenticationAllowableReuseDuration == 0)
        let lookup = calls.queries.last!
        try require(lookup[kSecReturnData as String] as? Bool == true)
        try require(lookup[kSecMatchLimit as String] as? String == kSecMatchLimitOne as String)
        do {
            _ = try store.withMaterial(record: first, reason: "Synthetic authentication", ownership: fixtureOwnership) { _ -> Int in throw SyntheticFailure.consumer }
            throw SyntheticFailure.invariant(#line)
        } catch SyntheticFailure.consumer { }
        try require(calls.contexts.last!.invalidations == 1)
        for status in [errSecUserCanceled, errSecNotAvailable, errSecMissingEntitlement,
                       errSecInteractionNotAllowed, errSecAuthFailed, errSecItemNotFound, OSStatus(-12345)] {
            calls.readStatus = status
            let before = calls.readCount
            try rejected(status) { _ = try store.withMaterial(record: first, reason: "Synthetic authentication", ownership: fixtureOwnership) { _ in throw SyntheticFailure.invariant(#line) } }
            try require(calls.readCount == before + 1 && calls.contexts.last!.invalidations == 1)
        }
        calls.readStatus = nil
        try require(NativeBiometricKeyStoreFailure(status: errSecUserCanceled).kind == .canceled)
        try require(NativeBiometricKeyStoreFailure(status: errSecMissingEntitlement).kind == .unavailable)
        calls.useMalformedResult = true
        for value: CFTypeRef? in [nil, "not material" as CFString, Data() as CFData, Data(repeating: 0, count: 4097) as CFData] {
            calls.malformedResult = value
            try rejected(errSecDecode) { _ = try store.withMaterial(record: first, reason: "Synthetic authentication", ownership: fixtureOwnership) { _ in throw SyntheticFailure.invariant(#line) } }
        }
        calls.useMalformedResult = false
        _ = try store.deleteOwned(record: first, ownership: fixtureOwnership)
        try require(calls.records.count == 1)
        try require(calls.contexts.last!.interactionNotAllowed && calls.contexts.last!.invalidations == 1)
        try rejected(errSecItemNotFound) { _ = try store.deleteOwned(record: first, ownership: fixtureOwnership) }
        _ = try store.withMaterial(record: second, reason: "Synthetic authentication", ownership: fixtureOwnership) { try require($0.elementsEqual(other)) }
        calls.deleteStatus = errSecNotAvailable
        try rejected(errSecNotAvailable) { _ = try store.deleteOwned(record: second, ownership: fixtureOwnership) }
        try require(calls.records.count == 1)
        calls.deleteStatus = nil
        calls.addStatus = errSecMissingEntitlement
        try material.withUnsafeBytes { bytes in try rejected(errSecMissingEntitlement) { _ = try store.store(record: Data([0x44]), material: bytes, ownership: fixtureOwnership) } }
        calls.addStatus = nil
        let before = calls.addCount
        calls.controlStatus = errSecNotAvailable
        try material.withUnsafeBytes { bytes in try rejected(errSecNotAvailable) { _ = try store.store(record: Data([0x45]), material: bytes, ownership: fixtureOwnership) } }
        try require(calls.addCount == before)
        calls.controlStatus = nil
        let invalidBefore = calls.addCount
        try material.withUnsafeBytes { bytes in
            for record in [Data(), Data(repeating: 1, count: 129)] {
                try rejected(errSecParam) { _ = try store.store(record: record, material: bytes, ownership: fixtureOwnership) }
            }
        }
        for invalid in [Data(), Data(repeating: 0, count: 4097)] {
            try invalid.withUnsafeBytes { bytes in try rejected(errSecParam) { _ = try store.store(record: first, material: bytes, ownership: fixtureOwnership) } }
        }
        try rejected(errSecParam) { _ = try store.withMaterial(record: second, reason: "", ownership: fixtureOwnership) { _ in 0 } }
        try require(calls.addCount == invalidBefore)
        // These are injected matching semantics, not evidence of Keychain's
        // actual implementation or signed-app biometric behavior.
        let ownedRecord = Data([0x53]), owner = Data(repeating: 0x31, count: 32)
        let foreign = Data(repeating: 0x32, count: 32)
        let start = calls.queries.count
        try material.withUnsafeBytes { bytes in
            _ = try store.store(record: ownedRecord, material: bytes, ownership: owner)
            try rejected(errSecDuplicateItem) { _ = try store.store(record: ownedRecord, material: bytes, ownership: foreign) }
        }
        try require(calls.queries[start][kSecAttrGeneric as String] as? Data == owner)
        let noninteractive = try store.withMaterial(record: ownedRecord, reason: "", ownership: owner, interactive: false) { bytes in
            try require(bytes.elementsEqual(material))
            return bytes.count
        }
        try require(noninteractive == material.count)
        _ = try store.withMaterial(record: ownedRecord, reason: "Synthetic ownership authentication", ownership: owner) { try require($0.elementsEqual(material)) }
        try require(!calls.contexts.last!.interactionNotAllowed && calls.contexts.last!.invalidations == 1)
        _ = try store.withMaterial(record: ownedRecord, reason: "", ownership: owner, interactive: false) { _ in 0 }
        try require(calls.queries.last![kSecAttrGeneric as String] as? Data == owner)
        try require(calls.contexts.last!.interactionNotAllowed && calls.contexts.last!.invalidations == 1)
        try require(calls.contexts.last!.touchIDAuthenticationAllowableReuseDuration == 0)
        try rejected(errSecItemNotFound) { _ = try store.withMaterial(record: ownedRecord, reason: "", ownership: foreign, interactive: false) { _ in throw SyntheticFailure.invariant(#line) } }
        let beforeDeleteRead = calls.readCount, beforeDelete = calls.deleteCount
        try rejected(errSecItemNotFound) { _ = try store.deleteOwned(record: ownedRecord, ownership: foreign) }
        try require(calls.readCount == beforeDeleteRead && calls.deleteCount == beforeDelete + 1)
        try require(calls.queries.last![kSecAttrGeneric as String] as? Data == foreign)
        _ = try store.withMaterial(record: ownedRecord, reason: "", ownership: owner, interactive: false) { try require($0.elementsEqual(material)) }
        // Replacement between callers' observations and the delete must match
        // the ownership condition in that one delete, never a stale prior read.
        calls.replacementOwnerBeforeDelete = foreign
        try rejected(errSecItemNotFound) { _ = try store.deleteOwned(record: ownedRecord, ownership: owner) }
        calls.replacementOwnerBeforeDelete = nil
        _ = try store.withMaterial(record: ownedRecord, reason: "", ownership: foreign, interactive: false) { try require($0.elementsEqual(material)) }
        calls.deleteStatus = errSecInteractionNotAllowed
        let deniedReadCount = calls.readCount, deniedDeleteCount = calls.deleteCount
        try rejected(errSecInteractionNotAllowed) { _ = try store.deleteOwned(record: ownedRecord, ownership: foreign) }
        try require(calls.readCount == deniedReadCount && calls.deleteCount == deniedDeleteCount + 1)
        try require(calls.contexts.last!.interactionNotAllowed && calls.contexts.last!.invalidations == 1)
        calls.deleteStatus = nil
        let readBeforeOwnedDelete = calls.readCount
        _ = try store.deleteOwned(record: ownedRecord, ownership: foreign)
        try require(calls.readCount == readBeforeOwnedDelete)
        try require(calls.queries.last![kSecAttrGeneric as String] as? Data == foreign)
        try require(calls.contexts.last!.interactionNotAllowed && calls.contexts.last!.invalidations == 1)
        try require(calls.queries.last![kSecReturnData as String] == nil)
        try rejected(errSecItemNotFound) { _ = try store.deleteOwned(record: ownedRecord, ownership: foreign) }
        let invalidCounts = (calls.addCount, calls.readCount, calls.deleteCount, calls.contexts.count)
        for invalid in [Data(), Data(repeating: 0, count: 31), Data(repeating: 0, count: 33)] {
            try material.withUnsafeBytes { bytes in
                try rejected(errSecParam) { _ = try store.store(record: ownedRecord, material: bytes, ownership: invalid) }
            }
            try rejected(errSecParam) { _ = try store.withMaterial(record: ownedRecord, reason: "", ownership: invalid, interactive: false) { _ in 0 } }
            try rejected(errSecParam) { _ = try store.deleteOwned(record: ownedRecord, ownership: invalid) }
        }
        for invalidRecord in [Data(), Data(repeating: 0, count: 129)] {
            try rejected(errSecParam) { _ = try store.withMaterial(record: invalidRecord, reason: "", ownership: owner, interactive: false) { _ in 0 } }
            try rejected(errSecParam) { _ = try store.deleteOwned(record: invalidRecord, ownership: owner) }
        }
        try require(invalidCounts == (calls.addCount, calls.readCount, calls.deleteCount, calls.contexts.count))
        for query in calls.queries {
            try require(query[kSecClass as String] as? String == kSecClassGenericPassword as String)
            try require(query[kSecAttrService as String] as? String == "dev.keeplune.biometric-key.v1")
            try require(!(query[kSecAttrAccount as String] as? String ?? "").isEmpty)
            try require(query[kSecUseDataProtectionKeychain as String] as? Bool == true)
            try require(query[kSecAttrSynchronizable as String] as? Bool == false)
            try require(query[kSecUseKeychain as String] == nil && query[kSecMatchSearchList as String] == nil)
            try require(query[kSecAttrAccessGroup as String] == nil)
            try require((query[kSecAttrGeneric as String] as? Data)?.count == 32)
        }
        try require(calls.controls.allSatisfy { $0.1 == .biometryCurrentSet })
    }
}
