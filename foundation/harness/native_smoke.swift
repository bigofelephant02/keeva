// Exercises the real C header and Rust codec. No Flutter/Dart runtime is linked.
import Foundation
import KeepluneNative

struct CheckFailure: Error, CustomStringConvertible {
    let description: String
}

func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw CheckFailure(description: message) }
}

func expect(_ result: UInt32, _ expected: Int, _ operation: String) throws {
    try require(result == UInt32(expected), "\(operation): status \(result), expected \(expected)")
}

// Only lifecycle metadata is decoded here. No vault projection enters event state.
struct LifecycleCursor: Codable, Equatable {
    let stream: UInt64
    let sequence: UInt64
    var cValue: KlHostCursor { KlHostCursor(stream: stream, sequence: sequence) }
}
struct LifecycleSession: Decodable { let handle: UInt64; let epoch: UInt64; let unlocked: Bool; let source: UInt64? }
struct LifecycleSource: Decodable { let handle: UInt64; let epoch: UInt64; let has_snapshot: Bool; let read_pending: Bool }
struct LifecycleSnapshot: Decodable {
    let cursor: LifecycleCursor; let generation: UInt64
    let sessions: [LifecycleSession]; let sources: [LifecycleSource]
}
struct LifecycleEvent: Decodable { let sequence: UInt64 }
struct LifecycleBatch: Decodable {
    let cursor: LifecycleCursor; let watermark: LifecycleCursor
    let resync_required: Bool; let events: [LifecycleEvent]
}
struct SessionWriteStatus: Decodable {
    let epoch: UInt64; let revision: UInt64
    let can_save: Bool; let read_only_reasons: [String]
}
func lifecycleJSON<T: Decodable>(_ type: T.Type, _ query: (UnsafeMutablePointer<UInt8>?, Int, UnsafeMutablePointer<Int>?) -> UInt32) throws -> T {
    for _ in 0..<4 {
        var length = 0
        try expect(query(nil, 0, &length), Int(KL_BUFFER_TOO_SMALL), "lifecycle size probe")
        try require(length > 0 && length <= 64 * 1024, "lifecycle response budget")
        var bytes = [UInt8](repeating: 0, count: length)
        let status = bytes.withUnsafeMutableBufferPointer { query($0.baseAddress, $0.count, &length) }
        if status == KL_BUFFER_TOO_SMALL { continue }
        try expect(status, Int(KL_OK), "lifecycle query")
        do { return try JSONDecoder().decode(type, from: Data(bytes.prefix(length))) }
        catch { throw CheckFailure(description: "lifecycle schema mismatch") }
    }
    throw CheckFailure(description: "lifecycle query changed during bounded retries")
}

func checkGeneratedPasswords(_ host: UInt64, _ token: KlSessionToken) throws {
    var buffer = [UInt8](repeating: 0, count:1024), length = 0
    defer { _ = buffer.withUnsafeMutableBytes { $0.initializeMemory(as: UInt8.self, repeating: 0) } }
    for classes: UInt32 in [1,2,4,8,15] {
        for count: UInt32 in [8,24,128] {
            for exclude: UInt32 in [0,1] {
                try expect(buffer.withUnsafeMutableBufferPointer { kl_password_generate(host, token, count, classes, exclude, $0.baseAddress, $0.count, &length) }, Int(KL_OK), "generate password")
                var data = Data(buffer.prefix(length))
                defer { data.resetBytes(in: 0..<data.count) }
                let payload = try JSONSerialization.jsonObject(with: data) as? [String:Any]
                guard let value = payload?["value"] as? String, let epoch = payload?["epoch"] as? UInt64,
                      let entropyBits = payload?["entropyBits"] as? Int else { throw CheckFailure(description:"generated schema") }
                try require(epoch == token.epoch && value.utf8.count == Int(count), "generated length and epoch")
                try require((0...1000).contains(entropyBits), "generated policy entropy estimate")
                var seen: UInt32 = 0
                for byte in value.utf8 {
                    let category: UInt32 = (65...90).contains(byte) ? 1 : (97...122).contains(byte) ? 2 : (48...57).contains(byte) ? 4 : 8
                    try require(category & classes != 0, "generated allowed character class")
                    if exclude == 1 { try require(!Array("IlOo01".utf8).contains(byte), "ambiguous character excluded") }
                    seen |= category
                }
                try require(seen == classes, "all selected character classes")
            }
        }
    }
    let excluded = Array("@#0Z".utf8)
    try excluded.withUnsafeBufferPointer { input in
        try expect(buffer.withUnsafeMutableBufferPointer {
            kl_password_generate_ex(host, token, 24, 15, 0, input.baseAddress, input.count, $0.baseAddress, $0.count, &length)
        }, Int(KL_OK), "generate password with excluded characters")
    }
    var filtered = Data(buffer.prefix(length))
    defer { filtered.resetBytes(in: 0..<filtered.count) }
    let filteredPayload = try JSONSerialization.jsonObject(with: filtered) as? [String:Any]
    guard let filteredValue = filteredPayload?["value"] as? String else { throw CheckFailure(description:"filtered generator schema") }
    try require(filteredValue.utf8.count == 24 && filteredValue.utf8.allSatisfy { !excluded.contains($0) }, "excluded characters absent")
    let noDigits = Array("0123456789".utf8)
    length = 99
    try noDigits.withUnsafeBufferPointer { input in
        try expect(buffer.withUnsafeMutableBufferPointer {
            kl_password_generate_ex(host, token, 24, 4, 0, input.baseAddress, input.count, $0.baseAddress, $0.count, &length)
        }, Int(KL_INVALID_ARGUMENT), "generator rejects emptied class")
    }
    try require(length == 0, "filtered generator error clears length")
    for count: UInt32 in [6, 12] {
        try expect(buffer.withUnsafeMutableBufferPointer {
            kl_password_phrase_generate(host, token, count, $0.baseAddress, $0.count, &length)
        }, Int(KL_OK), "generate passphrase")
        var phraseData = Data(buffer.prefix(length))
        defer { phraseData.resetBytes(in: 0..<phraseData.count) }
        let payload = try JSONSerialization.jsonObject(with: phraseData) as? [String:Any]
        guard let phrase = payload?["value"] as? String, let epoch = payload?["epoch"] as? UInt64,
              let entropyBits = payload?["entropyBits"] as? Int else {
            throw CheckFailure(description: "passphrase schema")
        }
        try require(epoch == token.epoch && phrase.split(separator: " ").count == Int(count), "passphrase count and epoch")
        try require(entropyBits == (count == 6 ? 77 : 155), "passphrase entropy estimate")
        try require(phrase.utf8.allSatisfy { (97...122).contains($0) || $0 == 45 || $0 == 32 }, "passphrase alphabet")
    }
    for count: UInt32 in [0, 5, 13] {
        length = 99
        try expect(buffer.withUnsafeMutableBufferPointer {
            kl_password_phrase_generate(host, token, count, $0.baseAddress, $0.count, &length)
        }, Int(KL_INVALID_ARGUMENT), "passphrase rejects invalid count")
        try require(length == 0, "passphrase error clears length")
    }
    for policy: (UInt32,UInt32,UInt32) in [(7,15,1),(129,15,1),(24,0,1),(24,16,1),(24,15,2)] {
        length = 99
        try expect(buffer.withUnsafeMutableBufferPointer { kl_password_generate(host, token, policy.0, policy.1, policy.2, $0.baseAddress, $0.count, &length) }, Int(KL_INVALID_ARGUMENT), "generator rejects invalid policy")
        try require(length == 0, "generator error length cleared")
    }
    var small = [UInt8](repeating: 0xA5, count:8)
    try expect(small.withUnsafeMutableBufferPointer { kl_password_generate(host, token, 24, 15, 1, $0.baseAddress, $0.count, &length) }, Int(KL_BUFFER_TOO_SMALL), "generator short buffer")
    try require(length > small.count && small.allSatisfy { $0 == 0xA5 }, "generator never emits partial secret")
}

func checkQrCandidates() throws {
    let secret = "otpauth://totp/Synthetic?secret=JBSWY3DPEHPK3PXP"
    let cases: [([String], Int)] = [
        ([secret, secret], KL_OK),
        ([secret, "different synthetic payload"], KL_INVALID_ARGUMENT),
        ([], KL_NOT_FOUND),
        ([String(repeating: "a", count: 4097)], KL_RESOURCE_LIMIT),
    ]
    for (candidates, status) in cases {
        let encoded = try JSONEncoder().encode(candidates)
        var index = 17
        let result = encoded.withUnsafeBytes { raw in
            kl_totp_image_payload_index(raw.bindMemory(to: UInt8.self).baseAddress, raw.count, &index)
        }
        try expect(result, status, "QR candidate selection")
        try require(index == (status == KL_OK ? 0 : 17), "QR selection index must reflect status")
    }
}

func run() throws {
    try checkQrCandidates()
    try require(CommandLine.arguments.count == 4, "expected three synthetic fixture paths")
    try require(kl_abi_version() == 31, "ABI version mismatch")
    let metadataDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("keelune-native-metadata-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: metadataDirectory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: metadataDirectory) }
    let metadataPath = Array(metadataDirectory.path.utf8)
    var clearLegacy: UInt32 = 0
    try expect(metadataPath.withUnsafeBufferPointer {
        kl_set_workspace_navigation_enabled($0.baseAddress, $0.count, 1, 0, &clearLegacy)
    }, Int(KL_OK), "disable shared navigation")
    try require(clearLegacy == 1, "legacy navigation cleanup not requested")
    try require(MemoryLayout<KlProtectedKeychainCallbacks>.size == 80, "protected provider ABI layout mismatch")
    let encrypted = [UInt8](try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
    var previous: UInt64 = 0, candidate: UInt64 = 0, candidateSource: UInt64 = 0
    try expect(kl_host_create(&previous), Int(KL_OK), "create previous host")
    try expect(kl_host_create(&candidate), Int(KL_OK), "create candidate host")
    defer { _ = kl_host_destroy(previous); _ = kl_host_destroy(candidate) }
    try expect(kl_source_create(candidate, &candidateSource), Int(KL_OK), "create candidate source")
    try expect(kl_adopt_vault_source(candidate, candidateSource, previous),
               Int(KL_CONFLICT), "incomplete candidate keeps old host")
    var oldSource: UInt64 = 0
    try expect(kl_source_create(previous, &oldSource), Int(KL_OK), "old host still available")
    var candidateRead = KlSourceReadTicket(source: 0, request: 0), candidateVersion: UInt64 = 0
    try expect(kl_source_read_begin(candidate, candidateSource, &candidateRead),
               Int(KL_OK), "begin candidate snapshot")
    try expect(encrypted.withUnsafeBufferPointer {
        kl_source_read_publish(candidate, candidateRead, $0.baseAddress, $0.count, &candidateVersion)
    }, Int(KL_OK), "complete candidate snapshot")
    try expect(kl_adopt_vault_source(candidate, candidateSource, previous),
               Int(KL_OK), "adopt candidate and retire previous")
    try expect(kl_source_create(previous, &oldSource), Int(KL_INVALID_HANDLE), "retired host rejected")
    var host: UInt64 = 0
    try expect(kl_host_create(&host), Int(KL_OK), "create host")
    defer { _ = kl_host_destroy(host) }
    try expect(kl_website_consume(host, KlSessionToken(handle: 0, epoch: 0), 0, nil, nil),
               Int(KL_INVALID_ARGUMENT), "website callback/authority contract")

    func unlock(_ passwordText: String) -> (UInt32, KlSessionToken) {
        let password = Array(passwordText.utf8)
        var token = KlSessionToken(handle: 0, epoch: 0)
        let result = encrypted.withUnsafeBufferPointer { input in
            password.withUnsafeBufferPointer { secret in
                kl_vault_unlock(host, input.baseAddress, input.count, secret.baseAddress, secret.count, &token)
            }
        }
        return (result, token)
    }

    let wrong = unlock("synthetic-wrong-password")
    try expect(wrong.0, Int(KL_AUTHENTICATION_FAILED), "wrong password")
    try require(wrong.1.handle == 0, "failed unlock published a session")
    let (result, token) = unlock("fixture-only")
    try expect(result, Int(KL_OK), "unlock KDBX")
    try checkGeneratedPasswords(host, token)
    let readOnly = try lifecycleJSON(SessionWriteStatus.self) { kl_session_write_status(host, token, $0, $1, $2) }
    try require(readOnly.epoch == token.epoch && !readOnly.can_save && readOnly.read_only_reasons.contains("writer_unavailable") && readOnly.read_only_reasons.contains("format_not_fully_validated") && readOnly.read_only_reasons.contains("no_storage_source"), "Rust write restrictions")
    let vaultName = try lifecycleJSON(String?.self) { kl_session_vault_name(host, token, $0, $1, $2) }
    try require(vaultName != nil && !vaultName!.isEmpty && !vaultName!.contains(".kdbx"), "authenticated vault name")

    var length = 0
    try expect(kl_entries_page(host, token, 0, 100, nil, 0, &length), Int(KL_BUFFER_TOO_SMALL), "size probe")
    try require(length > 0 && length < 2_000_000, "unexpected page length")
    var shortBuffer: [UInt8] = [0xA5]
    try expect(shortBuffer.withUnsafeMutableBufferPointer {
        kl_entries_page(host, token, 0, 100, $0.baseAddress, $0.count, &length)
    }, Int(KL_BUFFER_TOO_SMALL), "short output buffer")
    try require(shortBuffer == [0xA5], "short-buffer query wrote partial data")

    var buffer = [UInt8](repeating: 0, count: length)
    try expect(buffer.withUnsafeMutableBufferPointer {
        kl_entries_page(host, token, 0, 100, $0.baseAddress, $0.count, &length)
    }, Int(KL_OK), "query page")
    let data = Data(buffer.prefix(length))
    let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    try require((json?["total"] as? Int) == 2, "expected two synthetic entries")
    try require((json?["entries"] as? [[String: Any]])?.count == 2, "page shape mismatch")
    let text = String(decoding: data, as: UTF8.self)
    try require(!text.contains("NEVER_EXPORT") && !text.contains("password"), "secret escaped projection")

    // V6 metadata never includes values; explicit field read is scoped by epoch.
    let entryID = ((json?["entries"] as? [[String: Any]])?.first?["id"] as? String) ?? ""
    let identity = Array(entryID.utf8)
    var detailLength = 0
    try identity.withUnsafeBufferPointer { id in
        try expect(kl_entry_detail(host, token, id.baseAddress, id.count, nil, 0, &detailLength), Int(KL_BUFFER_TOO_SMALL), "detail probe")
        try require(detailLength <= 256 * 1024, "selected detail respects JSON bound")
        var metadata = [UInt8](repeating: 0, count: detailLength)
        try expect(metadata.withUnsafeMutableBufferPointer { kl_entry_detail(host, token, id.baseAddress, id.count, $0.baseAddress, $0.count, &detailLength) }, Int(KL_OK), "detail metadata")
        let object = try JSONSerialization.jsonObject(with: Data(metadata.prefix(detailLength))) as? [String: Any]
        let fields = object?["fields"] as? [[String: Any]] ?? []
        try require(!fields.isEmpty && fields.allSatisfy { $0["value"] == nil }, "metadata excludes all field values")
        try require(fields.allSatisfy { $0["empty"] is Bool }, "metadata exposes only the empty-state boolean")
        let location = object?["location"] as? [String: Any]
        try require(location?["name"] is String, "selected entry location includes parent group name")
        if let icon = object?["icon"] as? [String: Any] {
            let kind = icon["kind"] as? String
            try require(kind == "built_in" || kind == "custom_png", "selected icon kind")
            if kind == "built_in" { try require(icon["index"] is Int, "built-in icon index") }
            if kind == "custom_png" {
                let source = icon["base64"] as? String
                let bytes = source.flatMap { Data(base64Encoded: $0) }
                try require(bytes != nil && bytes!.count <= 128 * 1024, "custom icon PNG bound")
            }
        }
        let field = Array("Title".utf8)
        try field.withUnsafeBufferPointer { key in
            var size = 99
            try expect(kl_entry_field(host, token, id.baseAddress, id.count, key.baseAddress, key.count, nil, 0, &size), Int(KL_BUFFER_TOO_SMALL), "explicit field probe")
            var small: [UInt8] = [0xA5]
            try expect(small.withUnsafeMutableBufferPointer { kl_entry_field(host, token, id.baseAddress, id.count, key.baseAddress, key.count, $0.baseAddress, $0.count, &size) }, Int(KL_BUFFER_TOO_SMALL), "field short buffer")
            try require(small == [0xA5], "field failure wrote no partial secret")
        }
    }

    var other: UInt64 = 0
    try expect(kl_host_create(&other), Int(KL_OK), "create second host")
    defer { _ = kl_host_destroy(other) }
    var status = KlSessionStatus(epoch: 0, unlocked: 0, reserved: 0)
    try expect(kl_session_status(other, token.handle, &status), Int(KL_INVALID_HANDLE), "cross-host handle")
    try expect(kl_session_lock(host, token.handle, &status), Int(KL_OK), "lock")
    try require(status.epoch > token.epoch && status.unlocked == 0, "lock did not revoke epoch")
    var nameLength = 99
    try expect(kl_session_vault_name(host, token, nil, 0, &nameLength), Int(KL_STALE_EPOCH), "vault name stale epoch")
    try require(nameLength == 0, "stale name length cleared")
    var generatedLength = 99
    try expect(kl_password_generate(host, token, 24, 15, 1, nil, 0, &generatedLength), Int(KL_STALE_EPOCH), "generator revoked token")
    try expect(kl_password_phrase_generate(host, token, 6, nil, 0, &generatedLength), Int(KL_STALE_EPOCH), "passphrase revoked token")
    try require(generatedLength == 0, "revoked generation output cleared")
    try identity.withUnsafeBufferPointer { id in
        detailLength = 99
        try expect(kl_entry_detail(host, token, id.baseAddress, id.count, nil, 0, &detailLength), Int(KL_STALE_EPOCH), "detail stale epoch")
        try require(detailLength == 0, "stale detail length cleared")
    }
    var writeLength = 99
    try expect(kl_session_write_status(host, token, nil, 0, &writeLength), Int(KL_STALE_EPOCH), "write status stale epoch")
    try require(writeLength == 0, "failed write status retained length")
    try expect(kl_session_write_status(host, KlSessionToken(handle: token.handle, epoch: status.epoch), nil, 0, &writeLength), Int(KL_LOCKED), "write status locked")

    try expect(kl_entries_page(host, token, 0, 1, nil, 0, &length), Int(KL_STALE_EPOCH), "old epoch")
    try require(length == 0, "failed query retained output length")
    let lockedToken = KlSessionToken(handle: token.handle, epoch: status.epoch)
    try expect(kl_entries_page(host, lockedToken, 0, 1, nil, 0, &length), Int(KL_LOCKED), "locked session")
    try expect(kl_session_close(host, token.handle), Int(KL_OK), "close")
    try expect(kl_session_close(host, token.handle), Int(KL_INVALID_HANDLE), "double close")

    let second = unlock("fixture-only")
    try expect(second.0, Int(KL_OK), "reopen")
    try require(second.1.handle != token.handle, "closed session handle reused")
    try expect(kl_host_lock_all(host), Int(KL_OK), "lock all")
    try expect(kl_session_status(host, second.1.handle, &status), Int(KL_INVALID_HANDLE), "revoked handle")

    func keyedUnlock(_ input: [UInt8], _ key: [UInt8]?, _ password: [UInt8]?) -> (UInt32, KlSessionToken) {
        var token = KlSessionToken(handle: 999, epoch: 999)
        let flags = (password == nil ? 0 : UInt32(KL_CREDENTIAL_PASSWORD)) | (key == nil ? 0 : UInt32(KL_CREDENTIAL_KEY_FILE))
        let passwordBuffer = password ?? []
        let keyBuffer = key ?? []
        let result = input.withUnsafeBufferPointer { data in
            passwordBuffer.withUnsafeBufferPointer { secret in
                keyBuffer.withUnsafeBufferPointer { file in
                    kl_vault_unlock_with_keyfile(host, data.baseAddress, data.count,
                        password == nil ? nil : secret.baseAddress, secret.count,
                        key == nil ? nil : file.baseAddress, file.count, flags, &token)
                }
            }
        }
        return (result, token)
    }

    for index in 2...3 {
        let url = URL(fileURLWithPath: CommandLine.arguments[index])
        let input = [UInt8](try Data(contentsOf: url))
        let key = [UInt8](try Data(contentsOf: url.deletingPathExtension().appendingPathExtension("keyx")))
        let password: [UInt8]? = index == 2 ? Array("fixture-only".utf8) : nil
        let badKey = keyedUnlock(input, [UInt8](repeating: 8, count: 32), password)
        try expect(badKey.0, Int(KL_AUTHENTICATION_FAILED), "wrong keyfile")
        try require(badKey.1.handle == 0 && badKey.1.epoch == 0, "keyfile failure published token")
        let corrupt = String(decoding: key, as: UTF8.self).replacingOccurrences(
            of: "Hash=\"[0-9A-Fa-f]{8}\"", with: "Hash=\"00000000\"", options: .regularExpression)
        let badChecksum = keyedUnlock(input, Array(corrupt.utf8), password)
        try expect(badChecksum.0, Int(KL_INVALID_KEY_FILE), "keyfile checksum")
        try require(badChecksum.1.handle == 0 && badChecksum.1.epoch == 0, "checksum failure published token")
        let wrongPassword = keyedUnlock(input, key, Array("synthetic-wrong-password".utf8))
        try expect(wrongPassword.0, Int(KL_AUTHENTICATION_FAILED), "wrong keyfile password combination")
        let emptyPassword = keyedUnlock(input, key, [])
        try expect(emptyPassword.0, Int(KL_AUTHENTICATION_FAILED), "explicit empty differs from absent password")
        let valid = keyedUnlock(input, key, password)
        try expect(valid.0, Int(KL_OK), "keyfile unlock")
        try expect(kl_session_lock(host, valid.1.handle, &status), Int(KL_OK), "keyfile lock")
        try expect(kl_entries_page(host, valid.1, 0, 1, nil, 0, &length), Int(KL_STALE_EPOCH), "keyfile epoch revocation")
        try expect(kl_session_close(host, valid.1.handle), Int(KL_OK), "keyfile close")
    }

    // V3 StorageProvider credential parsing and ticket contracts through the C header.
    try expect(kl_vault_check_header(nil, 0), Int(KL_INVALID_DATABASE), "reject missing candidate header")
    for index in 1...3 {
        let url = URL(fileURLWithPath: CommandLine.arguments[index])
        let input = [UInt8](try Data(contentsOf: url))
        try expect(input.withUnsafeBufferPointer {
            kl_vault_check_header($0.baseAddress, min($0.count, 12))
        }, Int(KL_OK), "check candidate header without replacing a source")
        let password: [UInt8]? = index == 3 ? nil : Array("fixture-only".utf8)
        let key: [UInt8]? = index == 1 ? nil : [UInt8](try Data(contentsOf: url.deletingPathExtension().appendingPathExtension("keyx")))
        var source: UInt64 = 0
        try expect(kl_source_create(host, &source), Int(KL_OK), "create source")
        var ticket = KlSourceReadTicket(source: 0, request: 0)
        try expect(kl_source_read_begin(other, source, &ticket), Int(KL_INVALID_HANDLE), "foreign source")
        try expect(kl_source_read_begin(host, source, &ticket), Int(KL_OK), "read ticket")
        var version: UInt64 = 999
        try expect(kl_source_read_publish(host, ticket, nil, 0, &version), Int(KL_INVALID_DATABASE), "reject missing KDBX header")
        try require(version == 0, "failed version not cleared")
        try expect(input.withUnsafeBufferPointer {
            kl_source_read_publish(host, ticket, $0.baseAddress, $0.count, &version)
        }, Int(KL_OK), "publish source snapshot")
        try require(version != 0, "source version missing")
        try expect(kl_source_read_publish(host, ticket, nil, 0, &version), Int(KL_STALE_EPOCH), "replayed ticket")
        try require(version == 0, "failed version not cleared")
        let flags = (password == nil ? 0 : UInt32(KL_CREDENTIAL_PASSWORD)) | (key == nil ? 0 : UInt32(KL_CREDENTIAL_KEY_FILE))
        let secret = password ?? [], keyBytes = key ?? []
        var sourceToken = KlSessionToken(handle: 9, epoch: 9)
        try expect(kl_source_unlock(host, source, nil, 0, nil, 0, 4, &sourceToken), Int(KL_INVALID_ARGUMENT), "source unknown credentials")
        try require(sourceToken.handle == 0 && sourceToken.epoch == 0, "source failure token not cleared")
        let code = secret.withUnsafeBufferPointer { p in keyBytes.withUnsafeBufferPointer { k in
            kl_source_unlock(host, source, password == nil ? nil : p.baseAddress, p.count,
                             key == nil ? nil : k.baseAddress, k.count, flags, &sourceToken)
        } }
        try expect(code, Int(KL_OK), "source password/keyfile/combined unlock")
        try expect(kl_source_read_begin(host, source, &ticket), Int(KL_OK), "source pending read")
        try expect(kl_session_lock(host, sourceToken.handle, &status), Int(KL_OK), "source session lock")
        try expect(kl_source_read_publish(host, ticket, nil, 0, &version), Int(KL_STALE_EPOCH), "lock cancels read ticket")
        try expect(kl_source_revoke(host, source), Int(KL_OK), "revoke source")
        try expect(kl_session_status(host, sourceToken.handle, &status), Int(KL_INVALID_HANDLE), "source session revoked")
    }

    func snapshot() throws -> LifecycleSnapshot {
        try lifecycleJSON(LifecycleSnapshot.self) { kl_host_snapshot(host, $0, $1, $2) }
    }
    func events(_ cursor: LifecycleCursor, _ limit: UInt32 = 64) throws -> LifecycleBatch {
        try lifecycleJSON(LifecycleBatch.self) { kl_host_events(host, cursor.cValue, limit, $0, $1, $2) }
    }
    let boot = try events(LifecycleCursor(stream: 0, sequence: 0))
    try require(boot.resync_required && boot.events.isEmpty, "bootstrap requires authoritative snapshot")
    let baseline = try snapshot()
    try require(baseline.sessions.isEmpty && baseline.sources.isEmpty, "source cleanup visible in snapshot")
    let freshSession = unlock("fixture-only")
    try expect(freshSession.0, Int(KL_OK), "event session unlock")
    let opened = try snapshot()
    try require(opened.sessions.count == 1 && opened.sessions[0].unlocked && opened.sessions[0].handle == freshSession.1.handle,
                "snapshot recovers unlocked session")
    try expect(kl_session_lock(host, freshSession.1.handle, &status), Int(KL_OK), "event lock")
    let locked = try snapshot()
    try require(!locked.sessions[0].unlocked && locked.sessions[0].epoch > opened.sessions[0].epoch,
                "snapshot recovers revocation epoch")
    let firstConsumer = try events(baseline.cursor, 1)
    let independentConsumer = try events(baseline.cursor, 1)
    try require(firstConsumer.cursor == independentConsumer.cursor && firstConsumer.events.count == 1,
                "poll/probes do not drain another consumer")
    let secondPage = try events(firstConsumer.cursor, 1)
    try require(secondPage.cursor == secondPage.watermark && secondPage.events.count == 1,
                "paged cursor reaches watermark")
    var failedLength = 99
    try expect(kl_host_events(other, baseline.cursor.cValue, 1, nil, 0, &failedLength), Int(KL_INVALID_HANDLE), "foreign cursor")
    try require(failedLength == 0, "foreign cursor zero output")
    try expect(kl_host_events(host, baseline.cursor.cValue, 65, nil, 0, &failedLength), Int(KL_INVALID_ARGUMENT), "event batch bound")
    var sentinel: [UInt8] = [0xA5]
    try expect(sentinel.withUnsafeMutableBufferPointer {
        kl_host_snapshot(host, $0.baseAddress, $0.count, &failedLength)
    }, Int(KL_BUFFER_TOO_SMALL), "snapshot short buffer")
    try require(sentinel == [0xA5], "snapshot partial write")
    for _ in 0..<150 {
        var source: UInt64 = 0
        try expect(kl_source_create(host, &source), Int(KL_OK), "overflow fixture source")
        try expect(kl_source_revoke(host, source), Int(KL_OK), "overflow fixture revoke")
    }
    let missed = try events(baseline.cursor)
    try require(missed.resync_required && missed.events.isEmpty, "overflow refuses partial replay")
    try expect(kl_host_lock_all(host), Int(KL_OK), "event reset")
    let recovered = try snapshot()
    try require(recovered.sessions.isEmpty && recovered.sources.isEmpty && recovered.generation > baseline.generation,
                "missed lock recovered from atomic snapshot")
    let empty = try events(recovered.cursor)
    try require(!empty.resync_required && empty.events.isEmpty, "resume from recovered snapshot cursor")
    // Metadata is caller-owned and must be cleared independently of Rust lock.
    _ = buffer.withUnsafeMutableBytes { $0.initializeMemory(as: UInt8.self, repeating: 0) }
    print("PASS: ABI v10, passphrase and random generator entropy hints, authenticated vault name, composite unlock, bounded projection and lock/revoke")
}

do { try run() } catch {
    // Diagnostic messages contain operation labels/status codes only.
    fputs("Foundation harness failed: \(error)\n", stderr)
    exit(1)
}

