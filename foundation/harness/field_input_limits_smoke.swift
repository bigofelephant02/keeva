import Foundation
import KeepluneNative
import Darwin

private enum Failed: Error { case invariant }
private func check(_ value: Bool) throws { if !value { throw Failed.invariant } }
private func refuses(_ action: () throws -> Void) throws {
    do { try action() } catch is NativeFieldInputFailure { return }
    throw Failed.invariant
}

@main
struct FieldInputLimitsSmoke {
    static func main() {
        do {
            let maximum = Int(KL_FIELD_VALUE_MAX_UTF8_BYTES)
            for value in [String(repeating:"x",count:maximum), String(repeating:"😀",count:maximum/4), ""] {
                let field: [String: Any] = ["name":"Notes","value":value,"protected":true]
                let fields = try JSONSerialization.data(withJSONObject:[field])
                let original = fields
                try NativeFieldInputLimits.validate(fields)
                try NativeFieldInputLimits.validateMutation(JSONSerialization.data(withJSONObject:["kind":"create_entry","fields":[field]]))
                try check(fields == original)
            }
            for value in [String(repeating:"x",count:maximum+1),String(repeating:"界",count:maximum/3+1)] {
                let field: [String: Any] = ["name":"Notes","value":value]
                try refuses { try NativeFieldInputLimits.validate(JSONSerialization.data(withJSONObject:[field])) }
                try refuses { try NativeFieldInputLimits.validateMutation(JSONSerialization.data(withJSONObject:["kind":"create_entry","fields":[field]])) }
            }
            let longName = String(repeating:"x",count:Int(KL_FIELD_NAME_MAX_UTF8_BYTES)+1)
            try refuses { try NativeFieldInputLimits.validate(JSONSerialization.data(withJSONObject:[["name":longName,"value":""]])) }
            for data in [Data("not json".utf8),Data("{}".utf8),Data("[{\"name\":\"Notes\",\"value\":true}]".utf8)] {
                try refuses { try NativeFieldInputLimits.validate(data) }
            }
            // Existing stored data is never screened or rewritten by this rule.
            try NativeFieldInputLimits.validateMutation(JSONSerialization.data(withJSONObject:["kind":"restore_history","id":"synthetic-id","index":0,"revision":1]))
            print("PASS: exact UTF8 field boundaries, no truncation, entry creation and malformed input")
        } catch {
            FileHandle.standardError.write(Data("FIELD_INPUT_LIMIT_INVARIANT\n".utf8)); exit(1)
        }
    }
}
