import Foundation
import Security
import LocalAuthentication

private enum Failure: Error { case invariant(Int) }
private func require(_ value: @autoclosure () -> Bool, line: Int = #line) throws {
    if !value() { throw Failure.invariant(line) }
}
private final class Context: LAContext {
    var invalidations = 0
    override func invalidate() { invalidations += 1 }
}
private final class MemoryCalls: NativeBiometricKeyStoreCalls {
    var payload: CFData?
    var owner: Data?
    var contexts: [Context] = []
    var addCount = 0, readCount = 0, deleteCount = 0
    var expectedAddress: UnsafeRawPointer?
    var beforeReadReturns: (() -> Void)?
    var forcedStatus: OSStatus?
    func accessControl(accessibility: CFString, flags: SecAccessControlCreateFlags) throws -> SecAccessControl {
        guard CFEqual(accessibility, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly), flags == .biometryCurrentSet,
              let control = SecAccessControlCreateWithFlags(nil, accessibility, flags, nil) else { throw Failure.invariant(#line) }
        return control
    }
    func authenticationContext() -> LAContext { let context = Context(); contexts.append(context); return context }
    private func query(_ value: CFDictionary) -> [String: Any] { value as! [String: Any] }
    func add(_ value: CFDictionary) -> OSStatus {
        addCount += 1
        if let forcedStatus { return forcedStatus }
        guard payload == nil else { return errSecDuplicateItem }
        let value = query(value)
        let data = value[kSecValueData as String] as! CFData
        guard UnsafeRawPointer(CFDataGetBytePtr(data)) == expectedAddress else { return errSecDecode }
        guard value[kSecUseDataProtectionKeychain as String] as? Bool == true,
              value[kSecAttrSynchronizable as String] as? Bool == false else { return errSecParam }
        payload = CFDataCreate(nil, CFDataGetBytePtr(data), CFDataGetLength(data))!
        owner = value[kSecAttrGeneric as String] as? Data
        return errSecSuccess
    }
    func copyMatching(_ value: CFDictionary, result: inout CFTypeRef?) -> OSStatus {
        readCount += 1
        if let forcedStatus { return forcedStatus }
        guard owner == query(value)[kSecAttrGeneric as String] as? Data, let payload else { return errSecItemNotFound }
        result = payload
        beforeReadReturns?()
        return errSecSuccess
    }
    func delete(_ value: CFDictionary) -> OSStatus {
        deleteCount += 1
        if let forcedStatus { return forcedStatus }
        guard owner == query(value)[kSecAttrGeneric as String] as? Data, payload != nil else { return errSecItemNotFound }
        payload = nil; owner = nil; return errSecSuccess
    }
}
private final class VisitorState {
    var visits = 0
    var address: UnsafeRawPointer?
    var matched = false
}
private let visitor: NativeBiometricBorrowVisitor = { context, bytes, count in
    guard let context, let bytes else { return }
    let state = Unmanaged<VisitorState>.fromOpaque(context).takeUnretainedValue()
    state.visits += 1
    state.matched = count == 144 && UnsafeRawPointer(bytes) == state.address && UnsafeBufferPointer(start: bytes, count: Int(count)).allSatisfy { $0 == 17 }
}
// The test owns every pointer until the worker joins. Semaphores fence access
// to result/state and make cancellation occur inside a blocked synthetic query.
private final class ReadThreadTask: @unchecked Sendable {
    let handle: UnsafeMutableRawPointer
    let operation: UnsafeMutableRawPointer
    let state: VisitorState
    let done = DispatchSemaphore(value: 0)
    var result: OSStatus = errSecInternalComponent
    init(handle: UnsafeMutableRawPointer, operation: UnsafeMutableRawPointer, state: VisitorState) {
        self.handle = handle; self.operation = operation; self.state = state
    }
    func run() {
        let locator = [UInt8](repeating: 7, count: 64), owner = [UInt8](repeating: 8, count: 32)
        result = locator.withUnsafeBufferPointer { l in owner.withUnsafeBufferPointer { o in
            klSwiftBiometricRead(handle, operation, l.baseAddress, 64, o.baseAddress, 32,
                Unmanaged.passUnretained(state).toOpaque(), visitor)
        } }
        done.signal()
    }
}

@main
struct BiometricBridgeSmoke {
    static func main() {
        do { try run(); print("PASS: borrowed raw biometric bridge, retained ownership, exact OSStatus and in-flight cancellation; memory-only Security calls") }
        catch Failure.invariant(let line) { fputs("BIOMETRIC_BRIDGE_FAILURE_\(line)\n", stderr); exit(1) }
        catch { fputs("BIOMETRIC_BRIDGE_FAILURE\n", stderr); exit(1) }
    }
    static func run() throws {
        let calls = MemoryCalls()
        let provider = NativeBiometricProviderBridge(store: NativeBiometricKeyStore(calls: calls))
        let handle = Unmanaged.passRetained(provider).toOpaque()
        klSwiftBiometricProviderRetain(handle)
        klSwiftBiometricProviderRelease(handle) // Rust's independent +1 remains.
        defer { klSwiftBiometricProviderRelease(handle) }
        let operation = klSwiftBiometricOperationCreate(handle)!
        defer { klSwiftBiometricOperationRelease(handle, operation) }
        let locator = [UInt8](repeating: 7, count: 64), owner = [UInt8](repeating: 8, count: 32), payload = [UInt8](repeating: 17, count: 144)
        try locator.withUnsafeBufferPointer { l in try owner.withUnsafeBufferPointer { o in try payload.withUnsafeBufferPointer { p in
            calls.expectedAddress = UnsafeRawPointer(p.baseAddress!)
            try require(klSwiftBiometricAdd(handle, operation, l.baseAddress, 64, o.baseAddress, 32, p.baseAddress, 143) == errSecParam)
            try require(calls.addCount == 0)
            try require(klSwiftBiometricAdd(handle, operation, l.baseAddress, 64, o.baseAddress, 32, p.baseAddress, 144) == errSecSuccess)
            try require(klSwiftBiometricAdd(handle, operation, l.baseAddress, 64, o.baseAddress, 32, p.baseAddress, 144) == errSecDuplicateItem)
            let state = VisitorState(); state.address = UnsafeRawPointer(CFDataGetBytePtr(calls.payload!))
            let stateHandle = Unmanaged.passUnretained(state).toOpaque()
            try require(klSwiftBiometricRead(handle, operation, l.baseAddress, 64, o.baseAddress, 32, stateHandle, visitor) == errSecSuccess)
            try require(state.visits == 1 && state.matched)
            try require(!calls.contexts.last!.interactionNotAllowed)
            // Simulate Security returning data after cancellation won while the
            // query was in flight. The active context must be invalidated and
            // the delayed successful CFData must never enter the Rust visitor.
            calls.beforeReadReturns = {
                klSwiftBiometricOperationCancel(handle, operation)
                precondition(calls.contexts.last!.invalidations > 0)
            }
            try require(klSwiftBiometricRead(handle, operation, l.baseAddress, 64, o.baseAddress, 32, stateHandle, visitor) == errSecUserCanceled)
            try require(state.visits == 1)
            calls.beforeReadReturns = nil
            let count = calls.readCount
            try require(klSwiftBiometricRead(handle, operation, l.baseAddress, 64, o.baseAddress, 32, stateHandle, visitor) == errSecUserCanceled)
            try require(calls.readCount == count)
            // Cleanup is independent of the canceled operation.
            let foreign = [UInt8](repeating: 9, count: 32)
            try foreign.withUnsafeBufferPointer { f in
                try require(klSwiftBiometricDelete(handle, l.baseAddress, 64, f.baseAddress, 32) == errSecItemNotFound)
                try require(calls.payload != nil)
            }
            try require(klSwiftBiometricDelete(handle, l.baseAddress, 64, o.baseAddress, 32) == errSecSuccess)
            try require(calls.contexts.last!.interactionNotAllowed)
            let next = klSwiftBiometricOperationCreate(handle)!
            defer { klSwiftBiometricOperationRelease(handle, next) }
            calls.forcedStatus = errSecMissingEntitlement
            try require(klSwiftBiometricAdd(handle, next, l.baseAddress, 64, o.baseAddress, 32, p.baseAddress, 144) == errSecMissingEntitlement)
            try require(klSwiftBiometricRead(handle, next, l.baseAddress, 64, o.baseAddress, 32, stateHandle, visitor) == errSecMissingEntitlement)
            try require(klSwiftBiometricDelete(handle, l.baseAddress, 64, o.baseAddress, 32) == errSecMissingEntitlement)
        } } }
        let canceled = klSwiftBiometricOperationCreate(handle)!
        klSwiftBiometricOperationCancel(handle, canceled)
        let count = calls.contexts.count
        try require(klSwiftBiometricRead(handle, canceled, nil, 64, nil, 32, nil, visitor) == errSecUserCanceled)
        try require(calls.contexts.count == count)
        klSwiftBiometricOperationRelease(handle, canceled)
        // A real background thread remains blocked in the injected OS call
        // while another thread cancels and invalidates its active LAContext.
        calls.forcedStatus = nil
        let concurrent = klSwiftBiometricOperationCreate(handle)!
        defer { klSwiftBiometricOperationRelease(handle, concurrent) }
        locator.withUnsafeBufferPointer { l in owner.withUnsafeBufferPointer { o in payload.withUnsafeBufferPointer { p in
            calls.expectedAddress = UnsafeRawPointer(p.baseAddress!)
            precondition(klSwiftBiometricAdd(handle, concurrent, l.baseAddress, 64, o.baseAddress, 32, p.baseAddress, 144) == errSecSuccess)
        } } }
        let entered = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        calls.beforeReadReturns = { entered.signal(); precondition(resume.wait(timeout: .now() + 5) == .success) }
        let state = VisitorState(); state.address = UnsafeRawPointer(CFDataGetBytePtr(calls.payload!))
        let task = ReadThreadTask(handle: handle, operation: concurrent, state: state)
        Thread { task.run() }.start()
        try require(entered.wait(timeout: .now() + 5) == .success)
        klSwiftBiometricOperationCancel(handle, concurrent)
        try require(calls.contexts.last!.invalidations > 0)
        resume.signal()
        try require(task.done.wait(timeout: .now() + 5) == .success)
        try require(task.result == errSecUserCanceled && state.visits == 0)
        calls.beforeReadReturns = nil
    }
}
