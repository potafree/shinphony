import ShinKit

/// A local unlock category for the connect path. None of these is a remote refusal (M52).
public enum UnlockCause: String, Sendable, Hashable, CaseIterable {
    case needsUnlock = "needs_unlock"
    case unlockInterrupted = "unlock_interrupted"
    case faceIDCancelled = "face_id_cancelled"
    case unlockUnavailable = "unlock_unavailable"

    /// The `connect` trace cause.
    public var connectCause: String { rawValue }

    /// The failure code the connect state shows.
    public var failureCode: String {
        switch self {
        case .needsUnlock: "unlock_needed"
        case .unlockInterrupted: "unlock_interrupted"
        case .faceIDCancelled: "face_id_cancelled"
        case .unlockUnavailable: "unlock_unavailable"
        }
    }

    public var unlockOutcome: UnlockOutcome {
        switch self {
        case .needsUnlock, .unlockUnavailable: .unavailable
        case .unlockInterrupted: .interrupted
        case .faceIDCancelled: .cancelled
        }
    }

    /// The local category of a native auth code; nil for a code that is not a local unlock result.
    public static func of(nativeCode: String) -> UnlockCause? {
        switch nativeCode {
        case "foreground_required", "password_interrupted", "biometry_interrupted": .unlockInterrupted
        case "biometry_cancelled", "password_cancelled", "user_cancelled": .faceIDCancelled
        case "biometry_unavailable", "password_unavailable": .unlockUnavailable
        default: nil
        }
    }
}

/// A local unlock that stopped a connection, with the hop it belongs to.
public struct LocalUnlockStop: Sendable, Hashable {
    public let cause: UnlockCause
    public let hop: HopScope
    public let reason: String?

    public init(cause: UnlockCause, hop: HopScope, reason: String?) {
        self.cause = cause
        self.hop = hop
        self.reason = reason
    }
}

/// Whether a credential may be used now.
public enum CredentialAuthorization: Sendable, Hashable {
    case ready
    /// Using it needs the user and the intent did not allow a prompt. Nothing was shown.
    case needsUser
    case cancelled(reason: String)
    case interrupted(reason: String)
    case unavailable(reason: String)

    public var unlockOutcome: UnlockOutcome {
        stop(at: .target)?.cause.unlockOutcome ?? .unlocked
    }

    public func stop(at hop: HopScope) -> LocalUnlockStop? {
        switch self {
        case .ready: nil
        case .needsUser: LocalUnlockStop(cause: .needsUnlock, hop: hop, reason: nil)
        case let .cancelled(reason): LocalUnlockStop(cause: .faceIDCancelled, hop: hop, reason: reason)
        case let .interrupted(reason): LocalUnlockStop(cause: .unlockInterrupted, hop: hop, reason: reason)
        case let .unavailable(reason): LocalUnlockStop(cause: .unlockUnavailable, hop: hop, reason: reason)
        }
    }
}

/// A device key ready to sign, or why not.
public enum DeviceKeyUse: Sendable {
    case ready(DeviceSigningKey)
    case stopped(CredentialAuthorization)
    /// The Secure Enclave signer refused (`key_unusable`, a Face ID failure, …): `failure` keeps its fixed reason,
    /// system status and whether Face ID was shown, for the connect trace (#735).
    case unusable(AuthFailure)

    public var authorization: CredentialAuthorization {
        switch self {
        case .ready: .ready
        case let .stopped(authorization): authorization
        case let .unusable(failure): .unavailable(reason: failure.reason)
        }
    }

    public var isReady: Bool { authorization == .ready }
}

/// The app's `CredentialGate`: imported keys go through `BiometricGate`, device keys through the Secure Enclave
/// signer's window, protected passwords prompt on their own read. A silent intent never prompts (M28). An operation
/// that needs the app in front waits, bounded, for `active` at its start and at its end: a biometric success and the
/// return to active are two events (M43).
public struct PolicyCredentialGate: CredentialGate {
    private let gate: BiometricGate
    private let deviceKeys: any SilentDeviceKeySigning
    private let foreground: ForegroundCheck

    public init(gate: BiometricGate, deviceKeys: any SilentDeviceKeySigning, lifecycle: any LifecyclePhaseSource,
                clock: any AppClock, activeBound: Duration = .seconds(10)) {
        self.gate = gate
        self.deviceKeys = deviceKeys
        foreground = ForegroundCheck(lifecycle: lifecycle, clock: clock, bound: activeBound)
    }

    public func needsUser(_ request: UnlockRequest) async -> Tri {
        switch CredentialKind(request.credentialID) {
        case .deviceKey:
            // #723: a key made without Face ID asks only through the gate (nobody while Face ID is off).
            if let id = DeviceKeyID(request.credentialID), await deviceKeys.opensWithoutBiometry(id) {
                return await gate.wouldPrompt(request.credentialID) ? .yes : .no
            }
            return await deviceKeys.hasOpenWindow() ? .no : .yes
        case .protectedPassword:
            return .yes
        case .imported:
            return await gate.wouldPrompt(request.credentialID) ? .yes : .no
        }
    }

    public func unlock(_ request: UnlockRequest) async -> UnlockOutcome {
        await authorize(request, intent: .interactive).unlockOutcome
    }

    /// Whether the credential may be used now. A protected password answers `ready` for an interactive intent: its
    /// read is the prompt.
    public func authorize(_ request: UnlockRequest, intent: ConnectIntent) async -> CredentialAuthorization {
        switch CredentialKind(request.credentialID) {
        case .deviceKey:
            return await deviceSigningKey(request, intent: intent).authorization
        case .protectedPassword:
            guard intent == .interactive else { return .needsUser }
            if let stop = ForegroundCheck.failCode(await foreground.untilActive()) { return .interrupted(reason: stop) }
            return .ready
        case .imported:
            return await importedKey(request, intent: intent)
        }
    }

    /// A device key for the signer. Silent goes only through `signingKeyWithoutPrompt`: a closed window, even one that
    /// closes while the key is fetched, answers `needsUser` and shows nothing.
    public func deviceSigningKey(_ request: UnlockRequest, intent: ConnectIntent) async -> DeviceKeyUse {
        guard let id = DeviceKeyID(request.credentialID) else {
            return .stopped(.unavailable(reason: "not_a_device_key"))
        }
        if intent == .silent {
            return await UnlockScope.windowOnly { await signingKey(id, silent: true) }
        }
        return await signingKey(id, silent: false)
    }

    private func signingKey(_ id: DeviceKeyID, silent: Bool) async -> DeviceKeyUse {
        if let stop = await waitForeground() { return stop }
        let outcome = silent ? await deviceKeys.signingKeyWithoutPrompt(id) : await deviceKeys.signingKey(id)
        if silent, DeviceKeyWindow.isClosed(outcome) {
            await gate.recordDeviceKeyUse(prompted: false, confirmed: false, facts: nil)
            return .stopped(.needsUser)
        }
        switch outcome {
        case let .success(key) where !key.unlock.biometry:
            // #723: a key made without Face ID cannot gain the flag later; with Face ID on, the gate asks for it as
            // for an imported key (silent: open window or nothing).
            switch await gate.unlockForKey(id.rawValue, interactive: !silent) {
            case .notNeeded, .reused, .confirmed: break
            case .refused: return .stopped(.needsUser)
            case .cancelled: return .stopped(.cancelled(reason: "user_cancelled"))
            case .interrupted: return .stopped(.interrupted(reason: "interrupted"))
            case .unavailable: return .stopped(.unavailable(reason: "unavailable"))
            }
            if let stop = await waitForeground() { return stop }
            return .ready(key)
        case let .success(key):
            if let stop = await waitForeground() { return stop }
            await gate.recordDeviceKeyUse(prompted: !key.unlock.reused, confirmed: true, facts: key.unlock)
            return .ready(key)
        case let .cancelled(reason, unlock):
            await gate.recordDeviceKeyUse(prompted: true, confirmed: false, facts: unlock, failure: reason)
            return .stopped(.cancelled(reason: reason))
        case let .interrupted(reason, unlock):
            await gate.recordDeviceKeyUse(prompted: true, confirmed: false, facts: unlock, failure: reason)
            return .stopped(.interrupted(reason: reason))
        case let .failed(failure):
            await gate.recordDeviceKeyUse(prompted: failure.prompted ?? true, confirmed: false, facts: nil,
                                          failure: failure.reason)
            return .unusable(failure)
        }
    }

    private func waitForeground() async -> DeviceKeyUse? {
        let result = await foreground.untilActive()
        guard let code = ForegroundCheck.failCode(result) else { return nil }
        await gate.recordDeviceKeyUse(prompted: true, confirmed: false, facts: nil, failure: code)
        return .stopped(.interrupted(reason: code))
    }

    private func importedKey(_ request: UnlockRequest, intent: ConnectIntent) async -> CredentialAuthorization {
        if intent == .silent {
            return await UnlockScope.windowOnly {
                await gate.unlockForKey(request.credentialID, interactive: false) == .refused ? .needsUser : .ready
            }
        }
        if let stop = ForegroundCheck.failCode(await foreground.untilActive()) { return .interrupted(reason: stop) }
        let result = await gate.unlockForKey(request.credentialID, interactive: true)
        switch result {
        case .notNeeded, .reused: return .ready
        case .confirmed:
            if let stop = ForegroundCheck.failCode(await foreground.untilActive()) {
                return .interrupted(reason: stop)
            }
            return .ready
        case .refused: return .needsUser
        case .cancelled: return .cancelled(reason: "user_cancelled")
        case .interrupted: return .interrupted(reason: "interrupted")
        case .unavailable: return .unavailable(reason: "unavailable")
        }
    }
}

private enum CredentialKind {
    case deviceKey
    case protectedPassword
    case imported

    init(_ credentialID: String) {
        if DeviceKeyID(credentialID) != nil {
            self = .deviceKey
        } else if credentialID.hasPrefix("pw-bio:") {
            self = .protectedPassword
        } else {
            self = .imported
        }
    }
}
