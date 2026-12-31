import Foundation
import ServerUI
import SettingsUI
import ShinAuth
import ShinL10n
import ShinModels
import ShinPairing

/// NR-99b: the per-computer device-key page (`HostKeySetupViewController`, NR-56c) over `DeviceKeySetup`.
public enum HostKeySetupWiring {
    /// The page's snapshot of the *current* saved profile. Building it never changes anything.
    public static func snapshot(_ server: ServerProfile, keys: [StoredSshKey], availability: DeviceKeyAvailability,
                                biometricName: String = "Face ID", requiresFaceID: Bool = false) -> HostKeySetupSnapshot {
        snapshot(server, keys: keys, supported: availability.supported, biometricName: biometricName,
                 unavailableReason: availability.unavailableReason, requiresFaceID: requiresFaceID,
                 faceIDUnavailableReason: availability.biometrics()
                     ? nil : DeviceKeyAvailability.faceIDUnavailableReason(biometricName: biometricName))
    }

    /// `requiresFaceID` is the Security setting: where the page's "Ask for Face ID" switch starts (#723).
    public static func snapshot(_ server: ServerProfile, keys: [StoredSshKey], supported: Bool,
                                biometricName: String = "Face ID", unavailableReason: String? = nil,
                                requiresFaceID: Bool = false, faceIDUnavailableReason: String? = nil)
        -> HostKeySetupSnapshot {
        let usesDeviceKey = server.identityKeyId.flatMap(DeviceKeyID.init) != nil
        let method: HostLoginMethod = server.authMethod == .password ? .password
            : usesDeviceKey ? .deviceKey : .importedSSHKey
        let name = server.identityKeyId.flatMap { id in keys.first { $0.id == id }?.name }
        var routes: [HostKeyRouteNode] = []
        if !server.jumpChain.isEmpty {
            routes = server.jumpChain.map { hop in
                HostKeyRouteNode(id: hop.id, name: hop.name ?? hop.host,
                                 statusText: status(hop.authMethod ?? server.authMethod,
                                                    key: hop.effectiveIdentityKeyId(destination: server)))
            } + [HostKeyRouteNode(id: server.id, name: server.name,
                                  statusText: status(server.authMethod, key: server.identityKeyId))]
        }
        return HostKeySetupSnapshot(
            id: server.id, name: server.name, loginMethod: method, usesDeviceKey: usesDeviceKey && method != .password,
            supported: supported, biometricName: biometricName, deviceKeyName: usesDeviceKey ? name : nil,
            routes: routes, unavailableReason: unavailableReason, requiresFaceID: requiresFaceID,
            faceIDRiskText: BiometricTexts.riskNote(kindName: biometricName),
            faceIDUnavailableReason: faceIDUnavailableReason)
    }

    static func status(_ method: AuthMethod, key: String?) -> String {
        guard method == .sshKey else { return L10n.Wiring.loginPassword }
        return key.flatMap(DeviceKeyID.init) != nil ? L10n.Wiring.loginDeviceKey : L10n.Wiring.loginSshKey
    }

    /// Sets up a device key for `server`'s target: the saved password signs in (or the one the person types), the
    /// person reviews the exact public-key change (`consent`), and the new key asks for Face ID only when
    /// `requiresFaceID` (#723: off by default). Throws a `HostKeySetupError` the page shows as it is.
    public static func enroll(
        setup: DeviceKeySetup, serverID: String, requiresFaceID: Bool,
        password: @escaping @Sendable (ServerProfile) async -> String?,
        consent: @escaping @Sendable (PublicDeviceKey, DeviceKeyInstallPreview) async -> DeviceKeyInstallConsent
    ) async throws {
        await setup.load()
        guard let server = await setup.servers.first(where: { $0.id == serverID }) else {
            throw HostKeySetupError.other(L10n.Wiring.computerNoLongerSaved)
        }
        let saved = (try? await setup.savedPassword(server.id)) ?? ""
        let typed = saved.isEmpty ? await password(server) : saved
        guard let secret = typed, !secret.isEmpty else {
            throw HostKeySetupError.other(L10n.Wiring.setupCancelledPasswordStays)
        }
        do {
            try await setup.setUp(server, secret: secret, biometry: requiresFaceID, consent: consent)
        } catch {
            throw hostKeySetupError(error)
        }
    }

    /// Fixed sentences only: never a host, user, key or secret.
    public static func hostKeySetupError(_ error: any Error) -> HostKeySetupError {
        switch error {
        case DeviceKeySetupError.consentCancelled:
            return .publicKeyConsentCancelled
        case let DeviceKeySetupError.deviceKey(stage, outcome, _) where stage == "create" && outcome != .failed:
            return .nativeConsentCancelled(message: L10n.Wiring.faceIdCancelledPasswordStays)
        case let DeviceKeySetupError.deviceKey(stage, _, _):
            return .other(deviceKeyFailure(stage))
        case let setupError as DeviceKeySetupError:
            return .other(setupError.description)
        case let network as DeviceKeyRouteNetworkError:
            return .other(network.description)
        case let page as HostKeySetupError:
            return page
        default:
            return .other(L10n.Wiring.keySetupNotFinished)
        }
    }

    /// A device-key step that failed, as a sentence (M118: no reason codes on screen; the code is in the trace/log).
    public static func deviceKeyFailure(_ stage: String) -> String {
        stage == "create"
            ? L10n.Wiring.keyCreateFailed
            : L10n.Wiring.keyUseFailed
    }

    /// The consent sheet's words for the exact change (`addition` goes to `file` on the computer).
    public static func consentMessage(_ preview: DeviceKeyInstallPreview) -> String {
        var text = L10n.Wiring.consentAddKey(preview.file ?? L10n.Wiring.consentDefaultFile) + "\n\n"
            + preview.fingerprint
        if preview.savedPasswordChoiceRequired {
            text += "\n\n" + L10n.Wiring.consentPasswordChoice
        }
        return text
    }
}
