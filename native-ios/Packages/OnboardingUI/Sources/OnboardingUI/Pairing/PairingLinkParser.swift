import Foundation
import ShinL10n
import ShinPairing

/// Parses and validates what the user scanned, pasted, picked or opened as a link:
/// a raw v1 invitation JSON, or a `shinphony://ssh-pair#<base64url JSON>` link (the fourth entry, NR-62).
/// Delegates the wire rules to `SshPairInvitation` (NR-57); errors never carry the input.
public enum PairingLinkParser {
    public static func parse(_ text: String, nowMilliseconds: Int64) -> Result<SshPairInvitation, PairingError> {
        do {
            return .success(try SshPairInvitation.parse(text.trimmingCharacters(in: .whitespacesAndNewlines),
                                                        nowMilliseconds: nowMilliseconds))
        } catch let error as PairingError {
            return .failure(error)
        } catch {
            return .failure(.invalidInvitation(.malformed))
        }
    }

    /// Whether the text is a `shinphony://ssh-pair` link (as opposed to raw invitation JSON).
    public static func isPairLink(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("shinphony://ssh-pair")
    }

    /// The page's message for an invalid invitation: one plain sentence and the way on.
    public static func message(for error: PairingError) -> String {
        switch error {
        case let .invalidInvitation(problem):
            switch problem {
            case .badLink:
                return L10n.Onboarding.linkInvalid
            case .expired, .expiryTooFar:
                return L10n.Onboarding.linkExpired
            default:
                return L10n.Onboarding.codeInvalid
            }
        default:
            return PairingErrorMessage.describe(error: error).message
        }
    }
}
