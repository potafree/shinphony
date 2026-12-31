import Foundation
import Security

/// Identifier of one device key, `se-p256:<UUID>`. A new enrolment uses a new identifier (M23).
public struct DeviceKeyID: Sendable, Hashable, CustomStringConvertible {
    public let rawValue: String

    public init?(_ rawValue: String) {
        guard rawValue.range(of: "^se-p256:[a-fA-F0-9-]{36}$", options: .regularExpression) != nil else { return nil }
        self.rawValue = rawValue
    }

    public static func generate() -> DeviceKeyID {
        DeviceKeyID("se-p256:" + UUID().uuidString.lowercased())!
    }

    public var description: String { rawValue }
}

/// What a sign decided about the user's confirmation, for the trace. Fixed identifiers and numbers only (TR4).
public struct UnlockFacts: Sendable, Hashable {
    /// False for a key created without biometry: nothing was asked and nothing is recorded.
    public let biometry: Bool
    /// The confirmation already given inside the window was reused.
    public let reused: Bool
    /// Why a prompt was needed (`cold_start`, `expired`, `closed_lock`, `closed_away`, `closed_settings`,
    /// `policy_every`, `always_ask_key`); nil on reuse.
    public let why: String?
    /// Age of the confirmation used (reuse) or of the last one in this process (prompt).
    public let ageSeconds: Double?
    /// Time the Secure Enclave call took.
    public let signMilliseconds: Int?
    /// Time spent waiting for the app to be active again after the call.
    public let waitMilliseconds: Int?
    /// The app went inactive during the call: with `reused`, iOS most likely showed its own prompt.
    public let wentInactive: Bool

    public init(biometry: Bool, reused: Bool, why: String?, ageSeconds: Double?,
                signMilliseconds: Int?, waitMilliseconds: Int?, wentInactive: Bool) {
        self.biometry = biometry
        self.reused = reused
        self.why = why
        self.ageSeconds = ageSeconds
        self.signMilliseconds = signMilliseconds
        self.waitMilliseconds = waitMilliseconds
        self.wentInactive = wentInactive
    }

    public static let withoutBiometry = UnlockFacts(biometry: false, reused: false, why: nil, ageSeconds: nil,
                                                    signMilliseconds: nil, waitMilliseconds: nil, wentInactive: false)
}

/// A raw P-256 signature (`r || s`, 64 bytes) and how the confirmation was obtained.
public struct DeviceKeySignature: Sendable, Hashable {
    public let raw: Data
    public let unlock: UnlockFacts

    public init(raw: Data, unlock: UnlockFacts) {
        self.raw = raw
        self.unlock = unlock
    }
}

/// A private key reference that is already authorised for use. `SecKey` is immutable and thread-safe; the box only
/// makes that visible to the compiler.
public final class DeviceSigningKey: @unchecked Sendable {
    public let secKey: SecKey
    public let unlock: UnlockFacts

    public init(secKey: SecKey, unlock: UnlockFacts) {
        self.secKey = secKey
        self.unlock = unlock
    }
}

/// How long one Face ID confirmation covers key use (Settings › Security).
public struct UnlockWindow: Sendable, Hashable {
    /// 0 asks on every use.
    public let seconds: Double
    /// 0 means no cap.
    public let maxAgeSeconds: Double
    /// Keep the window across trips away and device locks (requires a cap).
    public let keepOpen: Bool
    /// Keys that ask every time, even inside the window.
    public let alwaysAsk: Set<DeviceKeyID>

    public init(seconds: Double, maxAgeSeconds: Double = 0, keepOpen: Bool = false, alwaysAsk: Set<DeviceKeyID> = []) {
        self.seconds = seconds
        self.maxAgeSeconds = maxAgeSeconds
        self.keepOpen = keepOpen
        self.alwaysAsk = alwaysAsk
    }

    public static let standard = UnlockWindow(seconds: 900)
}

/// Secure Enclave P-256 device keys. The private key never leaves the enclave; callers receive an identifier, the
/// OpenSSH public key, a raw signature or an authorised `SecKey`.
public protocol DeviceKeyStore: Sendable {
    /// The OpenSSH public key line (`ecdsa-sha2-nistp256 …`) from the separately stored public record. Never prompts
    /// and never touches the biometric-gated private key (M23).
    func publicKey(_ id: DeviceKeyID) async -> AuthOutcome<String>

    /// Creates the key, or returns the existing one's public key (a retried enrolment is safe). Prompts for Face ID
    /// unless the window is open. With `biometry` every later use needs the current biometric set.
    func create(_ id: DeviceKeyID, biometry: Bool) async -> AuthOutcome<String>

    /// Signs `data` (at most 64 KiB) with ECDSA P-256 SHA-256. May prompt for Face ID unless the window is open; a key
    /// created without biometry never prompts.
    func sign(_ id: DeviceKeyID, data: Data) async -> AuthOutcome<DeviceKeySignature>

    /// An authorised private key reference for a signer that signs later. May prompt like `sign`.
    func signingKey(_ id: DeviceKeyID) async -> AuthOutcome<DeviceSigningKey>

    /// Removes the private key, the public record and the no-biometry marker. Never prompts.
    func delete(_ id: DeviceKeyID) async -> AuthOutcome<Bool>

    /// Whether a sign now would reuse a confirmation without prompting. Never prompts.
    func hasOpenWindow() async -> Bool

    /// Applies Settings › Security. Never prompts.
    func configure(_ window: UnlockWindow) async

    /// Ends the window at once ("Lock now"). Never prompts.
    func lockNow() async
}
