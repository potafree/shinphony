import Foundation

/// Why device key setup stopped. Fixed identifiers only: never a password, key material, host or user.
public enum DeviceKeySetupError: Error, Equatable, Sendable, CustomStringConvertible, LocalizedError {
    case duplicateHopIDs
    case hopMissing
    /// The connection changed while setup ran; its password was kept.
    case routeChanged
    case serverChangedDuringSetup
    case removalPending
    /// The key or the computer of a removal record no longer matches; nothing was run.
    case changedDuringRemoval
    /// No verified Hook is available for the remote step of a removal.
    case hookNotVerified
    case keyChanged
    case notPasswordRoute
    case noMatchingSetupRecord
    case deviceUnsupported
    case busy
    /// Startup recovery of jump credentials has not finished (or failed); credentials stay locked until it succeeds.
    case recoveryPending
    case targetNotProven
    case saveNotConfirmed
    case slotNotSaved
    case cleanupPending
    case invalidRecoveryRecord
    case invalidHelperHash
    case journalUnreadable
    case choiceRequired
    case loginNotSaved
    /// The person declined the exact public key change.
    case consentCancelled
    /// The device key step did not finish; `stage` is `create`, `sign` or `delete`, `reason` a ShinAuth identifier.
    case deviceKey(stage: String, outcome: DeviceKeyStepOutcome, reason: String)
    /// The Hook's `keys` command failed with this bounded code (`keys_…`, `hardware_key_helper_update_required`).
    case hook(code: String)

    public var description: String {
        switch self {
        case .duplicateHopIDs: "Jump host identifiers are not unique. Review connection settings before key setup."
        case .hopMissing: "This jump host is no longer in the connection."
        case .routeChanged: "This connection changed. Retry on the current route; its password was kept."
        case .serverChangedDuringSetup: "The server changed during SSH key setup. No password was removed."
        case .removalPending: "Finish the pending SSH key removal before setting up another key."
        case .changedDuringRemoval: "The key or computer changed during SSH key removal. Nothing was changed."
        case .hookNotVerified: "The computer's Hook could not be verified. The key was not removed."
        case .keyChanged: "The device key changed. No password was removed."
        case .notPasswordRoute: "Device key setup requires password authentication for the selected computer."
        case .noMatchingSetupRecord: "This device key has no matching setup record on this device."
        case .deviceUnsupported: "Set up Face ID or Touch ID on a supported iPhone or iPad first."
        case .busy: "Another saved-server operation is running. Try again."
        case .recoveryPending: "Saved credentials are being recovered. Retry when recovery has finished."
        case .targetNotProven: "The target did not prove use of this device key. Password cleanup did not start."
        case .saveNotConfirmed: "The new SSH login could not be saved. Its password was kept."
        case .slotNotSaved: "Could not save this jump host credential. Original credentials were kept."
        case .cleanupPending: "Jump credential cleanup is pending. Retry to finish local cleanup."
        case .invalidRecoveryRecord: "Invalid jump credential recovery record."
        case .invalidHelperHash: "Invalid verified helper hash."
        case .journalUnreadable: "The saved SSH key setup record could not be read."
        case .choiceRequired: "Choose whether to keep or remove this connection's saved password."
        case .loginNotSaved: "Key login was not saved."
        case .consentCancelled: "Setup cancelled. Nothing was changed on the computer."
        case let .deviceKey(stage, outcome, reason): "Device key \(stage) \(outcome.rawValue) (\(reason))."
        case let .hook(code): "The computer refused the key change (\(code))."
        }
    }

    public var errorDescription: String? { description }
}

/// How a device key step that did not succeed ended. Cancelled and interrupted are not failures.
public enum DeviceKeyStepOutcome: String, Equatable, Sendable {
    case cancelled
    case interrupted
    case failed
}
