import ShinKit

/// `CredentialGate` for device keys: `needsUser` asks only whether the Face ID window is open, `unlock` confirms once
/// and leaves the window open for the signature that follows. Credentials that are not device keys answer `unknown`
/// and `unavailable`; protected passwords prompt on every read, so the read itself is their unlock.
public struct DeviceKeyCredentialGate: CredentialGate {
    private let keys: any DeviceKeyStore

    public init(keys: any DeviceKeyStore) {
        self.keys = keys
    }

    public func needsUser(_ request: UnlockRequest) async -> Tri {
        guard DeviceKeyID(request.credentialID) != nil else { return .unknown }
        return await keys.hasOpenWindow() ? .no : .yes
    }

    public func unlock(_ request: UnlockRequest) async -> UnlockOutcome {
        guard let id = DeviceKeyID(request.credentialID) else { return .unavailable }
        return await keys.signingKey(id).unlockOutcome
    }
}
