import Foundation
import ShinModels

/// A saved server whose credentials cannot work as configured. Found before anything is dialled.
public enum IdentityProblem: Error, Sendable, Hashable {
    /// The target signs in with a key and none is selected. `viaJump`: the server has jump hosts, which forward the
    /// connection and never lend their own keys to the target.
    case targetKeyMissing(viaJump: Bool)
    /// The jump host at `index` signs in with a key and none is selected for it.
    case jumpKeyMissing(index: Int)
}

extension ConnectionPlan {
    /// The plan for a saved server. Each hop gets only its own credential: a jump host's password is looked up by the
    /// jump's owner and the target's password never becomes a jump's credential. When the jump host's `ssh` signs in to
    /// the target, jump hosts do not inherit the target's key either.
    public init(profile: ServerProfile) throws(IdentityProblem) {
        let profile = profile.normalized()
        let route: LastHopRoute = profile.usesJumpHostSsh ? .jumpHostSSH : .directTCPIP
        var identitySource = profile
        if route == .jumpHostSSH {
            identitySource.identityKeyId = nil
            identitySource.identityFile = nil
        }
        var jumps: [Hop] = []
        for (index, jump) in profile.jumpChain.enumerated() {
            let credential: HopCredential
            switch jump.authMethod ?? profile.authMethod {
            case .password:
                credential = .password(credentialID: jump.protectedPasswordRef ?? jump.credentialOwner)
            case .sshKey:
                guard let key = Self.keyCredential(
                    keyID: jump.effectiveIdentityKeyId(destination: identitySource),
                    file: jump.effectiveIdentityFile(destination: identitySource)
                ) else { throw .jumpKeyMissing(index: index) }
                credential = key
            }
            jumps.append(Hop(
                scope: .jump(index: index), host: jump.host, port: jump.port,
                username: jump.username ?? profile.username, credential: credential
            ))
        }
        let targetCredential: HopCredential
        if route == .jumpHostSSH {
            targetCredential = .jumpHostLogin
        } else {
            switch profile.authMethod {
            case .password:
                targetCredential = .password(credentialID: profile.protectedPasswordRef ?? profile.id)
            case .sshKey:
                guard let key = Self.keyCredential(keyID: profile.identityKeyId, file: profile.identityFile) else {
                    throw .targetKeyMissing(viaJump: !jumps.isEmpty)
                }
                targetCredential = key
            }
        }
        self.init(
            jumps: jumps,
            target: Hop(scope: .target, host: profile.host, port: profile.port, username: profile.username,
                        credential: targetCredential),
            route: route
        )
    }

    private static func keyCredential(keyID: String?, file: String?) -> HopCredential? {
        if let keyID = nonBlank(keyID) { return .storedKey(keyID: keyID) }
        if let file = nonBlank(file) { return .identityFile(path: file) }
        return nil
    }

    private static func nonBlank(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
