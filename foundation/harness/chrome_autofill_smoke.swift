// Internal C ABI check. The caller supplies a generated synthetic KDBX only.
import Foundation
import KeepluneNative

private struct Witness {
    let status: String
    let reason: String?
    let request: String?
    let expectedFields: Bool
}

@main
enum ChromeAutofillSmoke {
    static func main() throws {
        let arguments = CommandLine.arguments
        precondition(arguments.count == 3 && URL(fileURLWithPath: arguments[1]).lastPathComponent == "Synthetic Chrome Login.kdbx")
        let encrypted = try Data(contentsOf: URL(fileURLWithPath: arguments[1]))
        let origin = arguments[2]
        var owner: UInt64 = 0
        precondition(kl_host_create(&owner) == UInt32(KL_OK))
        defer { _ = kl_host_destroy(owner) }
        var session = KlSessionToken()
        let unlock = encrypted.withUnsafeBytes { input in
            Array("synthetic-only".utf8).withUnsafeBufferPointer { key in
                kl_vault_unlock(owner, input.bindMemory(to: UInt8.self).baseAddress, input.count,
                                key.baseAddress, key.count, &session)
            }
        }
        precondition(unlock == UInt32(KL_OK))
        let connection = kl_chrome_fill_connection()!
        defer { kl_chrome_fill_close(connection) }

        func exchange(_ action: String, document: String = "one", revision: UInt64 = 0,
                      witness: String = "synthetic-document", ticket: String? = nil,
                      applied: Bool? = nil, token: KlSessionToken? = nil,
                      on peer: UnsafeMutableRawPointer? = nil) throws -> Witness {
            var arguments: [String: Any] = ["action": action, "origin": origin,
                                            "document": document, "revision": revision, "witness": witness,
                                            "forms": [["actionOrigin": origin, "hasActionOverride": false,
                                                       "identifiers": [["name": "", "autocomplete": "username", "empty": true]],
                                                       "passwords": [["name": "", "autocomplete": "current-password", "empty": true]]]]]
            if let ticket { arguments["request"] = ticket; arguments["choice"] = 0 }
            if let applied, let ticket { arguments = ["action": action, "request": ticket, "applied": applied] }
            let input = try JSONSerialization.data(withJSONObject: arguments)
            var witness: Witness?
            let result = input.withUnsafeBytes { request in
                kl_chrome_fill_request(peer ?? connection, owner, token ?? session,
                    request.bindMemory(to: UInt8.self).baseAddress, request.count, { context, bytes, count in
                        guard let context, let bytes else { return false }
                        let borrowed = Data(bytes: bytes, count: count)
                        guard let decoded = try? JSONSerialization.jsonObject(with: borrowed) as? [String: Any],
                              let status = decoded["status"] as? String else { return false }
                        let username = decoded["username"] as? String
                        let matches = ["synthetic-first", "synthetic-second"].contains(username ?? "") &&
                            decoded["password"] as? String == username.map { $0 + "-fixture-password" }
                        context.assumingMemoryBound(to: Optional<Witness>.self).pointee =
                            Witness(status: status, reason: decoded["reason"] as? String,
                                    request: decoded["request"] as? String, expectedFields: matches)
                        return true
                    }, &witness)
            }
            precondition(result == UInt32(KL_OK))
            return witness!
        }

        let offer = try exchange("prepare", document: "one")
        precondition(offer.status == "offer" && offer.request != nil && !offer.expectedFields)
        let reply = try exchange("consume", document: "one", ticket: offer.request)
        precondition(reply.status == "credential" && reply.expectedFields)
        let replay = try exchange("consume", document: "one", ticket: offer.request)
        precondition(replay.reason == "noRequest" && !replay.expectedFields)
        let filled = try exchange("finish", ticket: offer.request, applied: true)
        precondition(filled.status == "filled" && !filled.expectedFields)
        let repeatedReceipt = try exchange("finish", ticket: offer.request, applied: true)
        precondition(repeatedReceipt.reason == "noRequest" && !repeatedReceipt.expectedFields)
        let beforeNavigation = try exchange("prepare", document: "one")
        let navigation = try exchange("consume", document: "two", ticket: beforeNavigation.request)
        precondition(navigation.reason == "changed" && !navigation.expectedFields)
        let beforeTabChange = try exchange("prepare", document: "two")
        let tabChange = try exchange("consume", document: "two", revision: 1, ticket: beforeTabChange.request)
        precondition(tabChange.reason == "changed" && !tabChange.expectedFields)
        let beforeDocumentChange = try exchange("prepare", document: "two")
        let documentChange = try exchange("consume", document: "two", witness: "synthetic-returned-document",
                                          ticket: beforeDocumentChange.request)
        precondition(documentChange.reason == "changed" && !documentChange.expectedFields)
        let beforeLock = try exchange("prepare", document: "two")
        let receiptConnection = kl_chrome_fill_connection()!
        defer { kl_chrome_fill_close(receiptConnection) }
        let beforeReceipt = try exchange("prepare", on: receiptConnection)
        let delivered = try exchange("consume", ticket: beforeReceipt.request, on: receiptConnection)
        precondition(delivered.status == "credential" && delivered.expectedFields)
        precondition(kl_host_lock_sessions(owner) == UInt32(KL_OK))
        let lock = try exchange("consume", document: "two", ticket: beforeLock.request)
        precondition(lock.reason == "revoked" && !lock.expectedFields)
        let lateReceipt = try exchange("finish", ticket: beforeReceipt.request, applied: true, on: receiptConnection)
        precondition(lateReceipt.reason == "revoked" && !lateReceipt.expectedFields)
        print("PASS native Chrome ABI rejected replay, navigation, tab changes and late lock receipts")
    }
}
