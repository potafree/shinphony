import Foundation
import ShinL10n
import ShinPairing

/// A pairing failure the service refuses to classify further. `reachability` is the one failure where the
/// confirm page offers "Save and verify later"; everything else keeps "Try again".
public enum PairingServiceFailure: Error, Equatable, Sendable {
    case reachability(String)
    case failure(String)
}

/// The pairing service the pages talk to. NR-99 wires this to `SshPairingClient` + `ComputerPairingHook`
/// (begin the invitation, poll the hello, authorise the device key after review, prove the login, persist);
/// the pages never touch the relay, the journal or a connection themselves.
public protocol PairingServicing: Sendable {
    /// Begins the invitation and returns the verified host under review.
    func begin(_ invitation: SshPairInvitation) async throws -> PairingCandidate
    /// Authorises this phone with the reviewed values, proves the key login, and saves the computer.
    func confirm(_ candidate: PairingCandidate, review: PairingReviewValues) async throws -> ConnectedComputer
    /// Same as `confirm(_:review:)`, delivering the six-digit SAS code before waiting for the receipt.
    func confirm(_ candidate: PairingCandidate, review: PairingReviewValues,
                 onSasCode: @escaping @Sendable (String) async -> Void) async throws -> ConnectedComputer
    /// Saves the reviewed computer without proving the login (pins from the hello keep it safe).
    /// Only offered after a reachability failure.
    func saveForLater(_ candidate: PairingCandidate, review: PairingReviewValues) async throws -> ConnectedComputer
}

extension PairingServicing {
    public func confirm(_ candidate: PairingCandidate, review: PairingReviewValues,
                        onSasCode: @escaping @Sendable (String) async -> Void) async throws -> ConnectedComputer {
        try await confirm(candidate, review: review)
    }

    public func saveForLater(_ candidate: PairingCandidate, review: PairingReviewValues) async throws -> ConnectedComputer {
        throw PairingServiceFailure.failure(L10n.Onboarding.cannotSaveYet)
    }
}
