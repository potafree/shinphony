import Foundation

/// Why a pairing step failed. Every case carries fixed identifiers only: never a secret, payload or user input.
public enum PairingError: Error, Equatable, Sendable, CustomStringConvertible, LocalizedError {
    public enum InvitationProblem: String, Equatable, Sendable, CaseIterable {
        case tooLong
        case badLink
        case malformed
        case unknownField
        case unsupportedVersion
        case badField
        case badEncoding
        case missingHelloHash
        case expired
        case expiryTooFar
    }

    /// The scanned, pasted or linked invitation is not a valid v1 invitation.
    case invalidInvitation(InvitationProblem)
    /// The MAC does not verify: tampered, another secret, or a relay capability used as the secret.
    case authenticationFailed
    /// A message for another kind or another invitation (replay).
    case messageMismatch
    case messageTooLong
    /// The hello does not match the scanned QR code.
    case hostMismatch
    case invalidHostDetails
    case invalidResponse
    /// The invitation ran out during the flow. A key already installed on the computer must be removed there.
    case expired
    case reviewCancelled
    case hostChanged
    case receiptMismatch
    /// The Secure Enclave step failed; `stage` is `create` or `sign`, `reason` a ShinAuth identifier.
    case deviceKey(stage: String, reason: String)
    case secretNotSaved
    /// The Hook answered a pairing command with this error code.
    case hook(code: String)

    public var description: String {
        switch self {
        case let .invalidInvitation(problem):
            switch problem {
            case .tooLong: return "Pairing code is too long"
            case .badLink: return "Invalid pairing link"
            default: return "This pairing code is invalid or expired"
            }
        case .authenticationFailed: return "Pairing authentication failed"
        case .messageMismatch: return "Pairing message does not match this invitation"
        case .messageTooLong: return "Pairing message is too long"
        case .hostMismatch: return "The host does not match the scanned code"
        case .invalidHostDetails: return "Invalid host details"
        case .invalidResponse: return "Invalid pairing response"
        case .expired: return "Pairing expired. Start a new invitation. A key already installed on the computer must be removed there."
        case .reviewCancelled: return "Pairing cancelled"
        case .hostChanged: return "The host changed during pairing"
        case .receiptMismatch: return "The installation receipt does not match this device"
        case let .deviceKey(stage, reason): return "Device key \(stage) failed (\(reason))"
        case .secretNotSaved: return "Phone secret was not saved"
        case let .hook(code): return "The computer refused the pairing command (\(code))"
        }
    }

    public var errorDescription: String? { description }

    static var allExamples: [PairingError] {
        InvitationProblem.allCases.map { .invalidInvitation($0) } + [
            .authenticationFailed, .messageMismatch, .messageTooLong, .hostMismatch, .invalidHostDetails, .invalidResponse,
            .expired, .reviewCancelled, .hostChanged, .receiptMismatch, .deviceKey(stage: "sign", reason: "caller_cancelled"),
            .secretNotSaved, .hook(code: "unknown_profile"),
        ]
    }
}
