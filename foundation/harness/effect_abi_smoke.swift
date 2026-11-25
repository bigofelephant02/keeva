import Foundation
import KeepluneNative

// Phase 1 ABI contract for effect instructions: version, buffer precondition,
// structured errors. No flow is registered yet, so intents fail explicitly.
@main
struct EffectABISmoke {
    static func check(_ condition: Bool, _ message: String) throws {
        if !condition { throw NSError(domain: "effect-abi", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    }

    static func call(_ entry: (UnsafePointer<UInt8>?, Int, UnsafeMutablePointer<UInt8>?, Int, UnsafeMutablePointer<Int>?) -> UInt32,
                     _ json: String, capacity: Int) -> (UInt32, Int) {
        var input = Array(json.utf8)
        var output = [UInt8](repeating: 0, count: max(capacity, 1))
        var length = 0
        let status = input.withUnsafeMutableBufferPointer { inp in
            output.withUnsafeMutableBufferPointer { out in
                entry(inp.baseAddress, inp.count, out.baseAddress, capacity, &length)
            }
        }
        return (status, length)
    }

    static func main() throws {
        try check(kl_abi_version() == 32, "ABI version mismatch")
        let full = Int(KL_EFFECT_STEP_MAX)
        // Undersized buffer is rejected before any state change.
        try check(call(kl_submit_intent, #"{"flow":"probe"}"#, capacity: 16) == (8, 0), "small buffer must fail with BufferTooSmall")
        // Unknown flow is an explicit NotFound, not a silent success.
        try check(call(kl_submit_intent, #"{"flow":"probe"}"#, capacity: full).0 == 11, "unknown flow must fail")
        try check(call(kl_submit_intent, "not json", capacity: full).0 == 1, "malformed intent must fail")
        // A forged result is rejected; the platform never decides staleness.
        let forged = #"{"id":1,"token":"AAAA","outcome":{"kind":"cancelled"}}"#
        try check(call(kl_complete_effect, forged, capacity: full).0 == 1, "forged token must fail")
        print("effect ABI smoke passed")
    }
}
