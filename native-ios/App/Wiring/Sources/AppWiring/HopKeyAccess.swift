import ShinAuth
import ShinConnect
import ShinKit
import ShinSSH

/// How the connect path's secrets (`StoredHopSecrets`) may use a stored key, with the ensure's intent (#735): a device
/// key is authorised through the credential gate (Face ID or the open window; silent never prompts, M28) and handed
/// over as an authorised signer, so the SSH layer never asks the store a second time; an imported key asks the gate
/// first (only while Face ID is on, #723).
public struct HopKeyAccess: Sendable {
    public let deviceKey: @Sendable (DeviceKeyID, HopScope, ConnectIntent) async -> DeviceKeyUse
    public let importedKey: @Sendable (String, HopScope, ConnectIntent) async -> CredentialAuthorization

    public init(deviceKey: @escaping @Sendable (DeviceKeyID, HopScope, ConnectIntent) async -> DeviceKeyUse,
                importedKey: @escaping @Sendable (String, HopScope, ConnectIntent) async -> CredentialAuthorization) {
        self.deviceKey = deviceKey
        self.importedKey = importedKey
    }

    /// The app's gate: `PolicyCredentialGate.deviceSigningKey` and `authorize`.
    public static func gate(_ gate: PolicyCredentialGate) -> HopKeyAccess {
        HopKeyAccess(
            deviceKey: { id, hop, intent in
                await gate.deviceSigningKey(UnlockRequest(credentialID: id.rawValue, hop: hop), intent: intent)
            },
            importedKey: { keyID, hop, intent in
                await gate.authorize(UnlockRequest(credentialID: keyID, hop: hop), intent: intent)
            })
    }

    static let deviceSource = "device_key"
    static let importedSource = "imported_key"

    /// The lookup answer for one device-key use. The signer lives only in this answer (one sign-in).
    static func lookup(_ use: DeviceKeyUse, keyID: String) -> SecretLookup {
        switch use {
        case let .ready(key):
            guard let signer = try? SecKeyP256Signer(privateKey: key.secKey) else {
                return .unusable(.signerFailed, CredentialFailureDetail(source: deviceSource, reason: "signer_init"))
            }
            return .ready(.signer(keyID: keyID, signer: signer))
        case let .unusable(failure):
            return .unusable(.keyUnavailable, CredentialFailureDetail(
                source: deviceSource, reason: failure.reason, status: failure.systemCode, prompted: failure.prompted))
        case let .stopped(authorization):
            return stopped(authorization, source: deviceSource) ?? .failed(.local)
        }
    }

    /// A gate answer that stops the hop, or nil for `ready`.
    static func stopped(_ authorization: CredentialAuthorization, source: String) -> SecretLookup? {
        switch authorization {
        case .ready: nil
        case .needsUser: .needsUser
        case .cancelled: .cancelled
        case let .interrupted(reason):
            .unusable(.unlockInterrupted, CredentialFailureDetail(source: source, reason: reason))
        case let .unavailable(reason):
            .unusable(.unlockUnavailable, CredentialFailureDetail(source: source, reason: reason))
        }
    }
}
