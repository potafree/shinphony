import Foundation
import ShinL10n
import ShinPairing

/// The allowlisted support-summary name for a pairing failure (Dart [PairingDiagnostic]).
/// Names only: never a code, hash or path.
public enum PairingDiagnostic: String, CaseIterable, Equatable, Sendable {
    case untrustedHelper
    case unverifiedRelease
    case expiredRelease
    case unsupportedPlatform
    case noSecureEnclave

    public var summaryName: String { rawValue }
}

/// A platform refusal (the Dart `PlatformException`): a code, and the system's own message when it wrote one.
public struct PairingPlatformError: Error, Equatable, Sendable {
    public let code: String
    public let message: String?

    public init(code: String, message: String? = nil) {
        self.code = code
        self.message = message
    }
}

/// What the page shows for a pairing failure, and which allowlisted diagnostic it records.
/// Ported from `lib/src/pairing_errors.dart` (`describePairingFailure`): the raw code never
/// reaches the screen; a code becomes its mapped sentence, a sentence passes through.
public struct DescribedPairingFailure: Equatable, Sendable {
    public let message: String
    public let diagnostic: PairingDiagnostic?

    public init(message: String, diagnostic: PairingDiagnostic? = nil) {
        self.message = message
        self.diagnostic = diagnostic
    }
}

public enum PairingErrorMessage {
    /// Key creation found no Secure Enclave: the phone cannot hold a pairing key, so the way on is a password or an imported key.
    public static var noSecureEnclaveMessage: String { L10n.Onboarding.errNoSecureEnclave }

    static var unknownCodeMessage: String { L10n.Onboarding.errUnknown }

    private static func codeText(for code: String) -> String? {
        let device = OnboardingDeviceCopy.currentDeviceName
        switch code {
        case "untrusted_pairing_helper":
            return L10n.Onboarding.errUntrustedHelper(device)
        case "release_download_failed":
            return L10n.Onboarding.errDownload(device)
        case "invalid_release_origin":
            return L10n.Onboarding.errOrigin(device)
        case "invalid_release_target":
            return L10n.Onboarding.errTarget
        case "release_too_large":
            return L10n.Onboarding.errTooLarge(device)
        case "release_manifest_too_large":
            return L10n.Onboarding.errTooLarge(device)
        case "release_expired_or_downgraded":
            return L10n.Onboarding.errExpired(device)
        case "artifact_mismatch":
            return L10n.Onboarding.errMismatch
        case "unsupported_platform":
            return L10n.Onboarding.errPlatform(device)
        default:
            return nil
        }
    }

    static func isCode(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 64
            && value.range(of: "^[a-z0-9]+(_[a-z0-9]+)*$", options: .regularExpression) != nil
    }

    /// The allowlisted summary name for a failure code, or nil when the release check was not the cause.
    public static func diagnostic(forCode code: String?) -> PairingDiagnostic? {
        switch code {
        case "untrusted_pairing_helper": return .untrustedHelper
        case "release_download_failed", "invalid_release_origin", "invalid_release_target",
             "release_too_large", "release_manifest_too_large", "artifact_mismatch":
            return .unverifiedRelease
        case "release_expired_or_downgraded": return .expiredRelease
        case "unsupported_platform": return .unsupportedPlatform
        default: return nil
        }
    }

    /// A code or an already-written sentence, as the page shows it.
    public static func describe(_ raw: String) -> DescribedPairingFailure {
        var text = raw
        for prefix in ["Bad state: ", "FormatException: ", "Exception: "] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
            break
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = isCode(text) ? text : nil
        let mapped: String
        if let code {
            mapped = codeText(for: code) ?? unknownCodeMessage
        } else {
            mapped = text.isEmpty ? unknownCodeMessage : text
        }
        return DescribedPairingFailure(message: mapped, diagnostic: diagnostic(forCode: code))
    }

    private static func looksLikeDebugDump(_ text: String) -> Bool {
        text.contains("Error Domain=")
            || text.contains("ErrorDomain")
            || text.contains("kCFErrorDomain")
            || text.contains("UserInfo=")
            || text.contains("http://")
            || text.contains("https://")
            || text.range(of: "0x[0-9a-fA-F]{4,}", options: .regularExpression) != nil
    }

    public static func describe(error: any Error) -> DescribedPairingFailure {
        if let platform = error as? PairingPlatformError {
            if platform.code == "secure_enclave_unavailable" {
                return DescribedPairingFailure(message: noSecureEnclaveMessage, diagnostic: .noSecureEnclave)
            }
            return DescribedPairingFailure(message: platform.message ?? L10n.Onboarding.errUnlock)
        }
        if let failure = error as? PairingServiceFailure {
            switch failure {
            case let .reachability(message), let .failure(message):
                return DescribedPairingFailure(message: message)
            }
        }
        if case let .hook(code) = error as? PairingError {
            return describe(code)
        }
        if case let .deviceKey(_, reason) = error as? PairingError, reason == "secure_enclave_unavailable" {
            return DescribedPairingFailure(message: noSecureEnclaveMessage, diagnostic: .noSecureEnclave)
        }
        let nsError = error as NSError
        if error is URLError || nsError.domain == NSURLErrorDomain {
            let localized = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
            if !localized.isEmpty, !looksLikeDebugDump(localized) {
                return DescribedPairingFailure(message: localized)
            }
            return DescribedPairingFailure(message: unknownCodeMessage)
        }
        if let localized = (error as? LocalizedError)?.errorDescription?.trimmingCharacters(in: .whitespacesAndNewlines),
           !localized.isEmpty, !looksLikeDebugDump(localized) {
            return describe(localized)
        }
        return DescribedPairingFailure(message: unknownCodeMessage)
    }
}
