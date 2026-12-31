import Foundation
import LocalAuthentication
import ShinAuthShared
import ShinL10n

/// NR-99b r3 → #723 round 2: whether this device can make a device key. With Face ID off a key needs the Secure
/// Enclave and a device passcode (`WhenPasscodeSetThisDeviceOnly`); a key that asks for Face ID also needs Face ID or
/// Touch ID enrolled. Injected so tests decide each part.
public struct DeviceKeyAvailability: Sendable {
    public static var noSecureEnclaveReason: String { L10n.Wiring.noSecureEnclave }
    public static var noPasscodeReason: String { L10n.Wiring.noPasscode }

    public static func faceIDUnavailableReason(biometricName: String) -> String {
        L10n.Wiring.biometricNotSetUp(biometricName)
    }

    public let secureEnclave: @Sendable () -> Bool
    public let passcode: @Sendable () -> Bool
    public let biometrics: @Sendable () -> Bool

    public init(secureEnclave: @escaping @Sendable () -> Bool, passcode: @escaping @Sendable () -> Bool,
                biometrics: @escaping @Sendable () -> Bool) {
        self.secureEnclave = secureEnclave
        self.passcode = passcode
        self.biometrics = biometrics
    }

    public static let system = DeviceKeyAvailability(
        secureEnclave: { HardwareSshKeychain.isSecureEnclaveAvailable },
        passcode: { LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) },
        biometrics: { LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) })

    /// A key without Face ID can be made.
    public var supported: Bool { secureEnclave() && passcode() }

    /// A key that asks for Face ID can be made.
    public func supported(requiresFaceID: Bool) -> Bool { supported && (!requiresFaceID || biometrics()) }

    /// The page's reason when setup is unavailable.
    public var unavailableReason: String? {
        if !secureEnclave() { return Self.noSecureEnclaveReason }
        return passcode() ? nil : Self.noPasscodeReason
    }
}
