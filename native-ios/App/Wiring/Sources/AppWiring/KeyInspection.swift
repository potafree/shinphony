import Foundation
import ShinSSH

/// Why a pasted or picked private key cannot be imported; ServerUI's `PrivateKeyInspectionError` one to one.
public enum KeyInspectionClass: Error, Equatable, Sendable {
    case notAKey
    case truncated
    case wrongPassphrase
    case unsupportedFormat
}

public struct InspectedKeyInfo: Equatable, Sendable {
    public let algorithm: String?
    public let publicKeyBlob: Data?
    public let isEncrypted: Bool
}

/// The NR-56a inspector contract over ShinSSH `SSHPrivateKeyInfo`.
public enum KeyInspection {
    public static func inspect(_ text: String, passphrase: String?) throws -> InspectedKeyInfo {
        do {
            let info = try SSHPrivateKeyInfo(text, passphrase: passphrase)
            return InspectedKeyInfo(algorithm: info.algorithm, publicKeyBlob: info.publicKeyBlob, isEncrypted: info.isEncrypted)
        } catch let error as SSHError {
            throw classify(error)
        }
    }

    public static func classify(_ error: SSHError) -> KeyInspectionClass {
        switch error {
        case .passphraseIncorrect:
            return .wrongPassphrase
        case let .invalidPrivateKey(_, message):
            if message == "no PEM block" { return .notAKey }
            if message.hasPrefix("truncated") || message.hasPrefix("bad ") { return .truncated }
            return .unsupportedFormat
        default:
            return .unsupportedFormat
        }
    }
}
