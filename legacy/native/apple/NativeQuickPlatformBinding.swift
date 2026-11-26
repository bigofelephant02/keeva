import Foundation
import KeepluneNative

protocol NativeProtectedKeychainProviding: Sendable {
    func withCallbacks<T>(_ action: (inout KlProtectedKeychainCallbacks) throws -> T) rethrows -> T
}

struct MacosProtectedKeychainProvider: NativeProtectedKeychainProviding {
    func withCallbacks<T>(_ action: (inout KlProtectedKeychainCallbacks) throws -> T) rethrows -> T {
        let context = klSwiftBiometricProviderCreate()
        // Register takes its own +1; no OS item operation occurs here.
        defer { klSwiftBiometricProviderRelease(context) }
        // Explicit noncapturing adapters avoid duplicate @_cdecl thunks in Debug.
        var callbacks = KlProtectedKeychainCallbacks(version: 1, reserved: 0, context: context,
            retain: { klSwiftBiometricProviderRetain($0) }, release: { klSwiftBiometricProviderRelease($0) },
            operation_create: { klSwiftBiometricOperationCreate($0) },
            operation_cancel: { klSwiftBiometricOperationCancel($0, $1) },
            operation_release: { klSwiftBiometricOperationRelease($0, $1) },
            add: { klSwiftBiometricAdd($0, $1, $2, $3, $4, $5, $6, $7) }, read: { klSwiftBiometricRead($0, $1, $2, $3, $4, $5, $6, $7) },
            delete_owned: { klSwiftBiometricDelete($0, $1, $2, $3, $4) })
        return try action(&callbacks)
    }
}
