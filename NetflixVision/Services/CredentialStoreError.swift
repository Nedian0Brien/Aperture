import Foundation
import Security

struct CredentialStoreError: LocalizedError {
    let operation: String
    let status: OSStatus

    var errorDescription: String? {
        let systemMessage = SecCopyErrorMessageString(status, nil) as String?
        return systemMessage.map { "Keychain \(operation) failed: \($0)" }
            ?? "Keychain \(operation) failed with status \(status)."
    }
}
