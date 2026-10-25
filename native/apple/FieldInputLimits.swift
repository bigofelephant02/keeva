import Foundation
import KeepluneNative

enum NativeFieldInputFailure: Error {
    case nameTooLong, valueTooLong, invalidInput, displayTooLarge
}

// The interactive UI must not submit values which its field reader cannot
// return. This is a transport admission rule, not a limit on stored KDBX data.
enum NativeFieldInputLimits {
    static func validate(_ fields: Data) throws {
        guard let object = try? JSONSerialization.jsonObject(with: fields),
              let fields = object as? [[String: Any]] else {
            throw NativeFieldInputFailure.invalidInput
        }
        try validate(fields)
    }
    static func validateMutation(_ bytes: Data) throws {
        guard let object = try? JSONSerialization.jsonObject(with: bytes),
              let command = object as? [String: Any] else {
            throw NativeFieldInputFailure.invalidInput
        }
        if command["kind"] as? String == "create_entry" {
            guard let fields = command["fields"] as? [[String: Any]] else { throw NativeFieldInputFailure.invalidInput }
            try validate(fields)
        }
    }
    private static func validate(_ fields: [[String: Any]]) throws {
        guard fields.count <= 256 else { throw NativeFieldInputFailure.invalidInput }
        for field in fields {
            guard let name = field["name"] as? String, let value = field["value"] as? String else {
                throw NativeFieldInputFailure.invalidInput
            }
            guard name.utf8.count <= Int(KL_FIELD_NAME_MAX_UTF8_BYTES) else { throw NativeFieldInputFailure.nameTooLong }
            guard value.utf8.count <= Int(KL_FIELD_VALUE_MAX_UTF8_BYTES) else { throw NativeFieldInputFailure.valueTooLong }
        }
    }
}
