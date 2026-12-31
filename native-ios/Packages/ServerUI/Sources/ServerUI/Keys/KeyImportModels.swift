import CryptoKit
import Foundation
import ShinL10n

public struct InspectedPrivateKey: Sendable, Equatable {
    public let algorithm: String?
    public let publicKeyBlob: Data?
    public let isEncrypted: Bool

    public init(algorithm: String?, publicKeyBlob: Data?, isEncrypted: Bool) {
        self.algorithm = algorithm
        self.publicKeyBlob = publicKeyBlob
        self.isEncrypted = isEncrypted
    }
}

public enum PrivateKeyInspectionError: Error, Sendable, Equatable {
    case notAKey
    case truncated
    case wrongPassphrase
    case unsupportedFormat
}

public typealias PrivateKeyInspector = (_ text: String, _ passphrase: String?) throws -> InspectedPrivateKey

public struct KeyImportFailure: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case notAKey
        case truncated
        case wrongPassphrase
        case passphraseRequired
        case unsupported
    }

    public let kind: Kind
    public let message: String

    public init(kind: Kind, message: String) {
        self.kind = kind
        self.message = message
    }

    public static let notAKey = KeyImportFailure(
        kind: .notAKey,
        message: L10n.Server.keyErrNotAKey)
    public static let truncated = KeyImportFailure(
        kind: .truncated,
        message: L10n.Server.keyErrTruncated)
    public static let wrongPassphrase = KeyImportFailure(
        kind: .wrongPassphrase,
        message: L10n.Server.keyErrWrongPassphrase)
    public static let passphraseRequired = KeyImportFailure(
        kind: .passphraseRequired,
        message: L10n.Server.keyErrNeedsPassphrase)
    public static let unsupportedFormat = KeyImportFailure(
        kind: .unsupported,
        message: L10n.Server.keyErrUnsupported)
    public static let encryptedPKCS8Refused = KeyImportFailure(
        kind: .unsupported,
        message: L10n.Server.keyErrEncryptedPkcs8)

    public init(inspectionError: PrivateKeyInspectionError) {
        switch inspectionError {
        case .notAKey:
            self = .notAKey
        case .truncated:
            self = .truncated
        case .wrongPassphrase:
            self = .wrongPassphrase
        case .unsupportedFormat:
            self = .unsupportedFormat
        }
    }
}

public struct ImportedKey: Sendable, Equatable {
    public let text: String
    public let passphrase: String?
    public let algorithm: String
    public let fingerprint: String
    public let publicKeyLine: String

    public init(text: String, passphrase: String?, algorithm: String, fingerprint: String, publicKeyLine: String) {
        self.text = text
        self.passphrase = passphrase
        self.algorithm = algorithm
        self.fingerprint = fingerprint
        self.publicKeyLine = publicKeyLine
    }
}

public enum KeyImportOutcome: Sendable, Equatable {
    case imported(ImportedKey)
    case failure(KeyImportFailure)
}

public struct PublicKeyDetails: Sendable, Equatable {
    public let algorithm: String
    public let fingerprint: String
    public let publicKeyLine: String

    public init(imported: ImportedKey) {
        algorithm = imported.algorithm
        fingerprint = imported.fingerprint
        publicKeyLine = imported.publicKeyLine
    }

    public init(algorithm: String, fingerprint: String, publicKeyLine: String) {
        self.algorithm = algorithm
        self.fingerprint = fingerprint
        self.publicKeyLine = publicKeyLine
    }

    public var wrappedFingerprint: String {
        HostKeyFingerprintText.wrapped(fingerprint)
    }
}

public struct KeyImportModel {
    public let inspector: PrivateKeyInspector

    public init(inspector: @escaping PrivateKeyInspector) {
        self.inspector = inspector
    }

    public func attempt(fileData: Data, passphrase: String?) -> KeyImportOutcome {
        guard let text = String(data: fileData, encoding: .utf8) else { return .failure(.notAKey) }
        return attempt(text: text, passphrase: passphrase)
    }

    public func attempt(text: String, passphrase: String?) -> KeyImportOutcome {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.notAKey) }
        let lines = trimmed.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let begin = lines.firstIndex(where: { $0.hasPrefix("-----BEGIN ") && $0.hasSuffix("-----") }) else {
            return .failure(.notAKey)
        }
        let label = String(lines[begin].dropFirst(11).dropLast(5))
        guard lines[(begin + 1)...].contains("-----END \(label)-----") else {
            return .failure(.truncated)
        }
        switch label {
        case "ENCRYPTED PRIVATE KEY":
            return .failure(.encryptedPKCS8Refused)
        case "OPENSSH PRIVATE KEY", "RSA PRIVATE KEY", "EC PRIVATE KEY", "PRIVATE KEY":
            break
        default:
            return .failure(.unsupportedFormat)
        }
        let given = (passphrase?.isEmpty ?? true) ? nil : passphrase
        let inspected: InspectedPrivateKey
        do {
            inspected = try inspector(trimmed, given)
        } catch let error as PrivateKeyInspectionError {
            return .failure(KeyImportFailure(inspectionError: error))
        } catch {
            return .failure(.unsupportedFormat)
        }
        guard let blob = inspected.publicKeyBlob else {
            if inspected.isEncrypted {
                return .failure(given == nil ? .passphraseRequired : .wrongPassphrase)
            }
            return .failure(.truncated)
        }
        let algorithm = inspected.algorithm ?? Self.algorithm(fromBlob: blob) ?? Self.labelFallback(label)
        return .imported(ImportedKey(
            text: trimmed,
            passphrase: given,
            algorithm: algorithm,
            fingerprint: Self.fingerprint(of: blob),
            publicKeyLine: "\(algorithm) \(blob.base64EncodedString())"))
    }

    static func fingerprint(of blob: Data) -> String {
        let digest = Data(SHA256.hash(data: blob))
        return "SHA256:" + digest.base64EncodedString().replacingOccurrences(of: "=", with: "")
    }

    static func algorithm(fromBlob blob: Data) -> String? {
        guard blob.count >= 4 else { return nil }
        let length = blob.withUnsafeBytes { raw -> Int in
            let bytes = raw.bindMemory(to: UInt8.self)
            return Int(bytes[0]) << 24 | Int(bytes[1]) << 16 | Int(bytes[2]) << 8 | Int(bytes[3])
        }
        guard length > 0, 4 + length <= blob.count else { return nil }
        return String(data: blob.subdata(in: 4..<(4 + length)), encoding: .utf8)
    }

    static func labelFallback(_ label: String) -> String {
        switch label {
        case "RSA PRIVATE KEY": return "ssh-rsa"
        case "OPENSSH PRIVATE KEY": return "ssh-ed25519"
        default: return "unknown"
        }
    }
}
