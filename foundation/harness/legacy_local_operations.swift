import Foundation
import KeepluneNative

#if KEEPLUNE_LEGACY_HARNESS
// Historical C business transport only. Never compiled into the product.
struct NativeNewAttachment: Sendable {
    let name: String
    let data: Data
}

// Keep every Data borrow alive until the synchronous Rust call returns.
private func withNewAttachments<T>(_ attachments: [NativeNewAttachment],
                                   _ action: (UnsafePointer<KlNewAttachment>?, Int) throws -> T) throws -> T {
    var descriptors: [KlNewAttachment] = []
    func borrow(_ index: Int) throws -> T {
        if index == attachments.count {
            return try descriptors.withUnsafeBufferPointer { try action($0.baseAddress, $0.count) }
        }
        let name = Array(attachments[index].name.utf8)
        return try name.withUnsafeBufferPointer { name in
            try attachments[index].data.withUnsafeBytes { data in
                descriptors.append(KlNewAttachment(name: name.baseAddress, name_len: name.count,
                    data: data.bindMemory(to: UInt8.self).baseAddress, data_len: data.count))
                defer { descriptors.removeLast() }
                return try borrow(index + 1)
            }
        }
    }
    return try borrow(0)
}

extension NativeLocalWriteBinding {
    func state() throws -> KlLocalState {
        var state = KlLocalState()
        let code = kl_local_state(transportIdentity.host, transportIdentity.writer, &state)
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        return state
    }

    static func bindLegacy(host: UInt64, token: KlSessionToken, name: String, sourceID: Data,
                     vaultAccess: NativeWriteDirectoryAccess, vault: WriteDirectoryCapability,
                     recoveryAccess: NativeWriteDirectoryAccess, recovery: WriteDirectoryCapability) throws -> NativeLocalWriteBinding {
        guard kl_local_abi_version() == 1, sourceID.count == 32 else { throw NativeCoreFailure(status: UInt32(KL_UNSUPPORTED_FORMAT)) }
        var context: UInt64 = 0, authority: UInt64 = 0
        do {
            let status = try Self.legacyScopes(vaultAccess, vault, recoveryAccess, recovery) { v, r in
                try Self.legacySelection(name, sourceID) { n, count, id in
                    kl_local_bind(host, token, v, r, n, count, id, &context, &authority)
                }
            }
            guard status == KL_OK else { throw NativeCoreFailure(status: status) }
        } catch { if context != 0 { _ = kl_local_close(host, context) }; throw error }
        return try Self.adoptRestored(host: host, token: token, context: context, authority: authority,
                      vaultAccess: vaultAccess, vault: vault, recoveryAccess: recoveryAccess, recovery: recovery)
    }

    private static func legacySelection<T>(_ name: String, _ sourceID: Data,
                                     _ body: (UnsafePointer<UInt8>?, Int, UnsafePointer<UInt8>?) throws -> T) throws -> T {
        guard sourceID.count == 32 else { throw NativeCoreFailure(status: UInt32(KL_INVALID_ARGUMENT)) }
        let bytes = Array(name.utf8)
        return try bytes.withUnsafeBufferPointer { n in try sourceID.withUnsafeBytes { id in
            try body(n.baseAddress, n.count, id.bindMemory(to: UInt8.self).baseAddress)
        } }
    }
    private static func legacyScopes<T>(_ vAccess: NativeWriteDirectoryAccess, _ vault: WriteDirectoryCapability,
                                  _ rAccess: NativeWriteDirectoryAccess, _ recovery: WriteDirectoryCapability,
                                  _ body: (KlLocalScope, KlLocalScope) throws -> T) throws -> T {
        try vAccess.withDirectory(vault) { v in try rAccess.withDirectory(recovery) { r in
            try withLocalDirectoryScope(v) { vs in try withLocalDirectoryScope(r) { rs in try body(vs, rs) } }
        } }
    }


    static func unlockSource(host: UInt64, source: UInt64, password: Data?, keyfile: Data?) throws -> KlSessionToken {
        var p = password ?? Data(), k = keyfile ?? Data(), token = KlSessionToken()
        defer { p.resetBytes(in: 0..<p.count); k.resetBytes(in: 0..<k.count) }
        let flags = (password == nil ? 0 : UInt32(KL_CREDENTIAL_PASSWORD)) | (keyfile == nil ? 0 : UInt32(KL_CREDENTIAL_KEY_FILE))
        let code = p.withUnsafeBytes { passwordBytes in k.withUnsafeBytes { keyBytes in
            kl_local_source_unlock(host, source, password == nil ? nil : passwordBytes.bindMemory(to: UInt8.self).baseAddress, passwordBytes.count,
                keyfile == nil ? nil : keyBytes.bindMemory(to: UInt8.self).baseAddress, keyBytes.count, flags, &token)
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        return token
    }

    func edit(entry: String, group: String? = nil, tags: Data? = nil,
              removals: [String] = [], fields: Data) throws {
        let id = Array(entry.utf8), destination = group.map { Array($0.utf8) }
        var json = fields
        var tagJSON = tags
        var removalJSON = removals.isEmpty ? nil : try JSONSerialization.data(withJSONObject: removals)
        defer {
            json.resetBytes(in: 0..<json.count)
            if tagJSON != nil { tagJSON!.resetBytes(in: 0..<tagJSON!.count) }
            if removalJSON != nil { removalJSON!.resetBytes(in: 0..<removalJSON!.count) }
        }
        if let removalJSON {
            let code = try legacyRecoveryAccess.withDirectory(legacyRecovery) { lease in try withLocalDirectoryScope(lease) { scope in
                id.withUnsafeBufferPointer { identity in json.withUnsafeBytes { input in
                    if let tagJSON {
                        return tagJSON.withUnsafeBytes { tags in
                            removalJSON.withUnsafeBytes { removes in
                                destination?.withUnsafeBufferPointer { target in
                                    kl_local_edit_with_removals(transportIdentity.host, transportIdentity.writer, scope,
                                                                identity.baseAddress, identity.count,
                                                                target.baseAddress, target.count,
                                                                tags.bindMemory(to: UInt8.self).baseAddress, tags.count,
                                                                removes.bindMemory(to: UInt8.self).baseAddress, removes.count,
                                                                input.bindMemory(to: UInt8.self).baseAddress, input.count)
                                } ?? kl_local_edit_with_removals(transportIdentity.host, transportIdentity.writer, scope,
                                                                 identity.baseAddress, identity.count,
                                                                 nil, 0,
                                                                 tags.bindMemory(to: UInt8.self).baseAddress, tags.count,
                                                                 removes.bindMemory(to: UInt8.self).baseAddress, removes.count,
                                                                 input.bindMemory(to: UInt8.self).baseAddress, input.count)
                            }
                        }
                    }
                    return removalJSON.withUnsafeBytes { removes in
                        destination?.withUnsafeBufferPointer { target in
                            kl_local_edit_with_removals(transportIdentity.host, transportIdentity.writer, scope,
                                                        identity.baseAddress, identity.count,
                                                        target.baseAddress, target.count,
                                                        nil, 0,
                                                        removes.bindMemory(to: UInt8.self).baseAddress, removes.count,
                                                        input.bindMemory(to: UInt8.self).baseAddress, input.count)
                        } ?? kl_local_edit_with_removals(transportIdentity.host, transportIdentity.writer, scope,
                                                         identity.baseAddress, identity.count,
                                                         nil, 0, nil, 0,
                                                         removes.bindMemory(to: UInt8.self).baseAddress, removes.count,
                                                         input.bindMemory(to: UInt8.self).baseAddress, input.count)
                    }
                } }
            } }
            guard code == KL_OK else { throw NativeCoreFailure(status: code) }
            return
        }
        let code = try legacyRecoveryAccess.withDirectory(legacyRecovery) { lease in try withLocalDirectoryScope(lease) { scope in
            id.withUnsafeBufferPointer { identity in json.withUnsafeBytes { input in
                if let tagJSON {
                    return tagJSON.withUnsafeBytes { tags in
                        destination?.withUnsafeBufferPointer { target in
                            kl_local_edit_with_tags(transportIdentity.host, transportIdentity.writer, scope, identity.baseAddress, identity.count,
                                                    target.baseAddress, target.count,
                                                    tags.bindMemory(to: UInt8.self).baseAddress, tags.count,
                                                    input.bindMemory(to: UInt8.self).baseAddress, input.count)
                        } ?? kl_local_edit_with_tags(transportIdentity.host, transportIdentity.writer, scope, identity.baseAddress, identity.count,
                                                     nil, 0, tags.bindMemory(to: UInt8.self).baseAddress, tags.count,
                                                     input.bindMemory(to: UInt8.self).baseAddress, input.count)
                    }
                }
                if let destination {
                    return destination.withUnsafeBufferPointer { target in
                        kl_local_edit_in_group(transportIdentity.host, transportIdentity.writer, scope, identity.baseAddress, identity.count,
                                               target.baseAddress, target.count,
                                               input.bindMemory(to: UInt8.self).baseAddress, input.count)
                    }
                }
                return kl_local_edit(transportIdentity.host, transportIdentity.writer, scope, identity.baseAddress, identity.count,
                                     input.bindMemory(to: UInt8.self).baseAddress, input.count)
            } }
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }
    func mutate(_ input: Data) throws {
        var json = input
        defer { json.resetBytes(in: 0..<json.count) }
        let code = try legacyRecoveryAccess.withDirectory(legacyRecovery) { lease in try withLocalDirectoryScope(lease) { scope in
            json.withUnsafeBytes { bytes in kl_local_mutate(transportIdentity.host, transportIdentity.writer, scope, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count) }
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }
    func createEntry(_ input: Data, attachments: [NativeNewAttachment]) throws {
        guard attachments.count <= 8 else { throw NativeCoreFailure(status: UInt32(KL_RESOURCE_LIMIT)) }
        var json = input
        defer { json.resetBytes(in: 0..<json.count) }
        let code = try legacyRecoveryAccess.withDirectory(legacyRecovery) { lease in try withLocalDirectoryScope(lease) { scope in
            try withNewAttachments(attachments) { attachments, count in
                json.withUnsafeBytes { input in
                    kl_local_create_with_attachments(transportIdentity.host, transportIdentity.writer, scope,
                        input.bindMemory(to: UInt8.self).baseAddress, input.count, attachments, count)
                }
            }
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }
    func editEntry(_ input: Data, attachments: [NativeNewAttachment]) throws {
        guard attachments.count <= 8 else { throw NativeCoreFailure(status: UInt32(KL_RESOURCE_LIMIT)) }
        var json = input
        defer { json.resetBytes(in: 0..<json.count) }
        let code = try legacyRecoveryAccess.withDirectory(legacyRecovery) { lease in try withLocalDirectoryScope(lease) { scope in
            try withNewAttachments(attachments) { attachments, count in
                json.withUnsafeBytes { input in
                    kl_local_edit_with_attachments(transportIdentity.host, transportIdentity.writer, scope,
                        input.bindMemory(to: UInt8.self).baseAddress, input.count, attachments, count)
                }
            }
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }
    func changeCredentials(password: Data?, keyfile: Data?, revision: UInt64) throws {
        var p = password ?? Data(), k = keyfile ?? Data()
        defer { p.resetBytes(in: 0..<p.count); k.resetBytes(in: 0..<k.count) }
        let flags: UInt32 = (password == nil ? 0 : 1) | (keyfile == nil ? 0 : 2)
        let code = try legacyRecoveryAccess.withDirectory(legacyRecovery) { lease in try withLocalDirectoryScope(lease) { scope in
            p.withUnsafeBytes { p in k.withUnsafeBytes { k in
                kl_local_change_credentials(transportIdentity.host, transportIdentity.writer, scope, revision,
                    password == nil ? nil : p.bindMemory(to: UInt8.self).baseAddress, p.count,
                    keyfile == nil ? nil : k.bindMemory(to: UInt8.self).baseAddress, k.count, flags)
            } }
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }
    func addAttachment(entry: String, name: String, data: Data, revision: UInt64) throws {
        let id = Array(entry.utf8), name = Array(name.utf8)
        let code = try legacyRecoveryAccess.withDirectory(legacyRecovery) { lease in try withLocalDirectoryScope(lease) { scope in
            id.withUnsafeBufferPointer { id in name.withUnsafeBufferPointer { name in data.withUnsafeBytes { input in
                kl_local_attachment_add(transportIdentity.host, transportIdentity.writer, scope, id.baseAddress, id.count, name.baseAddress, name.count,
                    input.bindMemory(to: UInt8.self).baseAddress, input.count, revision)
            } } }
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }
    func restoreBackup(root: String, vaultID: String, limit: UInt32,
                       name: String, password: Data) throws {
        // This root is the app-owned backup workspace, never an external grant.
        let (access, capability) = try NativeWriteDirectoryAccess.forPrivateContainerDirectory(URL(fileURLWithPath: root, isDirectory: true))
        defer { access.shutdown() }
        try restoreBackup(backupAccess: access, backup: capability,
                          vaultID: vaultID, limit: limit, name: name, password: password)
    }
    func restoreBackup(backupAccess: NativeWriteDirectoryAccess, backup: WriteDirectoryCapability,
                       vaultID: String, limit: UInt32, name: String, password: Data) throws {
        let vaultBytes = Array(vaultID.utf8), nameBytes = Array(name.utf8)
        var secret = password
        defer { secret.resetBytes(in: 0..<secret.count) }
        var attempted = false, code = UInt32(KL_STORAGE_UNAVAILABLE)
        do {
            try Self.legacyScopes(legacyVaultAccess, legacyVault, backupAccess, backup) { v, b in
                try legacyRecoveryAccess.withDirectory(legacyRecovery) { lease in
                    try withLocalDirectoryScope(lease) { r in
                        attempted = true
                        code = vaultBytes.withUnsafeBufferPointer { identity in
                            nameBytes.withUnsafeBufferPointer { entry in secret.withUnsafeBytes { payload in
                                kl_local_restore_backup_recovery(transportIdentity.host, transportIdentity.writer, v, b, r,
                                    identity.baseAddress, identity.count, limit, entry.baseAddress, entry.count,
                                    payload.bindMemory(to: UInt8.self).baseAddress, payload.count)
                            } }
                        }
                    }
                }
            }
            guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        } catch {
            if attempted && (code == KL_OK || code == KL_COMMIT_UNCERTAIN) { throw NativeCoreFailure(status: UInt32(KL_COMMIT_UNCERTAIN)) }
            throw error
        }
    }

    func save() throws {
        var attempted = false, code = UInt32(KL_STORAGE_UNAVAILABLE)
        do {
            try Self.legacyScopes(legacyVaultAccess, legacyVault, legacyRecoveryAccess, legacyRecovery) { v, r in
                attempted = true; code = kl_local_save(transportIdentity.host, transportIdentity.writer, v, r)
            }
            guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        } catch {
            // A lease/coordination failure after success cannot prove rollback.
            if attempted && (code == KL_OK || code == KL_COMMIT_UNCERTAIN) { throw NativeCoreFailure(status: UInt32(KL_COMMIT_UNCERTAIN)) }
            throw error
        }
    }

    static func restore(host: UInt64, source: UInt64, name: String, sourceID: Data,
                        password: Data?, keyfile: Data?, vaultAccess: NativeWriteDirectoryAccess,
                        vault: WriteDirectoryCapability, recoveryAccess: NativeWriteDirectoryAccess,
                        recovery: WriteDirectoryCapability) throws -> (NativeLocalWriteBinding, KlSessionToken) {
        guard kl_local_abi_version() == 1 else { throw NativeCoreFailure(status: UInt32(KL_UNSUPPORTED_FORMAT)) }
        var context: UInt64 = 0, authority: UInt64 = 0, token = KlSessionToken()
        var p = password ?? Data(), k = keyfile ?? Data()
        defer { p.resetBytes(in: 0..<p.count); k.resetBytes(in: 0..<k.count) }
        let flags = (password == nil ? 0 : UInt32(KL_CREDENTIAL_PASSWORD)) | (keyfile == nil ? 0 : UInt32(KL_CREDENTIAL_KEY_FILE))
        do {
            let code = try Self.legacyScopes(vaultAccess, vault, recoveryAccess, recovery) { v, r in
                try Self.legacySelection(name, sourceID) { n, count, id in
                    // Only the explicit restore action reaches here. Settle the
                    // interrupted file transaction before binding the original;
                    // encrypted draft authentication remains mandatory below.
                    let recovered = kl_local_file_recover(v, n, count)
                    guard recovered == KL_OK else { throw NativeCoreFailure(status: recovered) }
                    return p.withUnsafeBytes { pb in k.withUnsafeBytes { kb in
                        kl_local_restore(host, source, v, r, n, count, id,
                            password == nil ? nil : pb.bindMemory(to: UInt8.self).baseAddress, pb.count,
                            keyfile == nil ? nil : kb.bindMemory(to: UInt8.self).baseAddress, kb.count,
                            flags, &token, &context, &authority)
                    } }
                }
            }
            guard code == KL_OK else { throw NativeCoreFailure(status: code) }
            let binding = try Self.adoptRestored(host: host, token: token, context: context, authority: authority,
                                   vaultAccess: vaultAccess, vault: vault, recoveryAccess: recoveryAccess, recovery: recovery)
            return (binding, token)
        } catch {
            if context != 0 { _ = kl_local_close(host, context) }
            if token.handle != 0 { _ = kl_session_close(host, token.handle) }
            throw error
        }
    }
}
#endif
