// Internal ABI/lifecycle smoke only. Never linked into Keeplune.
import Foundation
import KeepluneNative
import KeepluneAcceptanceProbe
private enum Failed: Error { case invariant }
private func check(_ value: Bool) throws { if !value { throw Failed.invariant } }
@main struct Probe {
    static func main() throws {
        try check(kl_acceptance_probe_abi_version() == 1)
        var context: UInt32 = 0
        try withUnsafeMutablePointer(to: &context) { pointer in
            try check(kl_acceptance_probe_arm(8, { _, _ in }, pointer) == KL_INVALID_ARGUMENT)
            try check(kl_acceptance_probe_arm(0, nil, pointer) == KL_INVALID_ARGUMENT)
            try check(kl_acceptance_probe_arm(0, { _, _ in }, nil) == KL_INVALID_ARGUMENT)
            for stage in 0..<8 {
                try check(kl_acceptance_probe_arm(UInt32(stage), { _, _ in }, pointer) == KL_OK)
                try check(kl_acceptance_probe_arm(UInt32(stage), { _, _ in }, pointer) == KL_CONFLICT)
                try check(kl_acceptance_probe_disarm() == KL_OK)
                try check(kl_acceptance_probe_disarm() == KL_OK)
            }
        }
        print("PASS: acceptance ABI1 stage bounds, nested rejection and synchronous idempotent disarm")
    }
}
