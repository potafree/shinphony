import Foundation
import ShinL10n

/// How this computer currently signs in. The current profile is the only
/// authority: a stale captured route (e.g. an imported-key snapshot taken
/// before the user switched to a password) never wins over it.
public enum HostLoginMethod: String, Equatable, Sendable {
    case password
    case deviceKey
    case importedSSHKey

    public var label: String {
        switch self {
        case .password: return L10n.Server.methodPassword
        case .deviceKey: return L10n.Server.setupDeviceKey
        case .importedSSHKey: return L10n.Server.importedSshKey
        }
    }
}

/// One hop of the connection route (the computer itself and any jump hosts),
/// shown as a name + status row.
public struct HostKeyRouteNode: Equatable, Sendable {
    public let id: String
    public let name: String
    public let statusText: String

    public init(id: String, name: String, statusText: String) {
        self.id = id
        self.name = name
        self.statusText = statusText
    }
}

/// A snapshot of one computer's device-key eligibility, rebuilt from the
/// *current* profile every time the page appears or returns from
/// connection settings. Building it never changes the auth method: the
/// password login stays available until enrollment actually succeeds
/// through the NR-99 wiring.
public struct HostKeySetupSnapshot: Equatable, Sendable {
    public let id: String
    public let name: String
    public let loginMethod: HostLoginMethod
    public let usesDeviceKey: Bool
    public let supported: Bool
    public let biometricName: String
    public let deviceKeyName: String?
    public let routes: [HostKeyRouteNode]
    /// Why setup is unavailable when the device says more than "no Face ID" (e.g. no Secure Enclave).
    public let unavailableReason: String?
    /// Where the "Ask for Face ID" switch starts: the Security setting (#723, off by default).
    public let requiresFaceID: Bool
    /// Why the switch cannot be on here (no Face ID or Touch ID enrolled); nil when it can (#723 round 2).
    public let faceIDUnavailableReason: String?
    /// What leaving Face ID off means. Nil: the page offers no switch.
    public let faceIDRiskText: String?

    public init(
        id: String,
        name: String,
        loginMethod: HostLoginMethod,
        usesDeviceKey: Bool,
        supported: Bool,
        biometricName: String,
        deviceKeyName: String?,
        routes: [HostKeyRouteNode] = [],
        unavailableReason: String? = nil,
        requiresFaceID: Bool = false,
        faceIDRiskText: String? = nil,
        faceIDUnavailableReason: String? = nil
    ) {
        self.id = id
        self.name = name
        self.loginMethod = loginMethod
        self.usesDeviceKey = usesDeviceKey
        self.supported = supported
        self.biometricName = biometricName
        self.deviceKeyName = deviceKeyName
        self.routes = routes
        self.unavailableReason = unavailableReason
        self.requiresFaceID = requiresFaceID
        self.faceIDRiskText = faceIDRiskText
        self.faceIDUnavailableReason = faceIDUnavailableReason
    }

    public var enrollmentEnabled: Bool { enrollmentEnabled(requiresFaceID: requiresFaceID) }

    /// Off needs a supported device (Secure Enclave and passcode); on also needs Face ID or Touch ID.
    public func enrollmentEnabled(requiresFaceID: Bool) -> Bool {
        supported && !(requiresFaceID && faceIDUnavailableReason != nil)
    }

    /// The switch shows only where setup can run and the page was given the risk text.
    public var showsFaceIDSwitch: Bool { supported && faceIDRiskText != nil }

    /// The setup section's footer: why setup is unavailable, else the risk while the switch is off.
    public func setupFooter(requiresFaceID: Bool) -> String? {
        if let unsupportedReason { return unsupportedReason }
        guard showsFaceIDSwitch else { return nil }
        return requiresFaceID ? faceIDUnavailableReason : faceIDRiskText
    }

    /// A current password profile supersedes any stale imported-key route.
    public var methodText: String {
        if loginMethod == .password { return L10n.Server.methodPassword }
        if usesDeviceKey { return L10n.Server.setupDeviceKey }
        return loginMethod.label
    }

    public var enrollTitle: String {
        usesDeviceKey && loginMethod != .password ? L10n.Server.setupContinue : L10n.Server.setupStart
    }

    /// Which key this computer would use (or is using).
    public var deviceKeyText: String {
        if let deviceKeyName, !deviceKeyName.isEmpty { return deviceKeyName }
        return supported ? L10n.Server.setupNotSetUp : L10n.Server.setupNotAvailable
    }

    public var unsupportedReason: String? {
        guard !supported else { return nil }
        if let unavailableReason { return unavailableReason }
        return L10n.Server.setupUnsupported(biometricName)
    }

    public func withDeviceKeyInUse() -> HostKeySetupSnapshot {
        HostKeySetupSnapshot(
            id: id,
            name: name,
            loginMethod: .deviceKey,
            usesDeviceKey: true,
            supported: supported,
            biometricName: biometricName,
            deviceKeyName: deviceKeyName,
            routes: routes,
            unavailableReason: unavailableReason,
            requiresFaceID: requiresFaceID,
            faceIDRiskText: faceIDRiskText,
            faceIDUnavailableReason: faceIDUnavailableReason)
    }
}

/// Enrollment outcomes the page must keep distinct: cancelling the native
/// biometric consent is not cancelling the public-key consent on the
/// computer, and neither is a failure.
public enum HostKeySetupError: Error, Equatable {
    case nativeConsentCancelled(message: String)
    case publicKeyConsentCancelled
    case other(String)

    public var message: String {
        switch self {
        case .nativeConsentCancelled(let message): return message
        case .publicKeyConsentCancelled: return L10n.Server.setupCancelled
        case .other(let message): return message
        }
    }

    public var isNativeConsentCancellation: Bool {
        if case .nativeConsentCancelled = self { return true }
        return false
    }

    public var isPublicKeyConsentCancellation: Bool {
        if case .publicKeyConsentCancelled = self { return true }
        return false
    }
}
