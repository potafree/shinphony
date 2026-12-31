import CryptoKit
import Foundation
import ShinModels

extension ServerProfile {
    /// The protected password slot this profile references, when its stored ref and binding form a valid key.
    public var protectedPassword: ProtectedPasswordKey? {
        get { ProtectedPasswordKey(stored: protectedPasswordRef, binding: protectedPasswordBinding) }
        set {
            protectedPasswordRef = newValue?.id
            protectedPasswordBinding = newValue?.binding
        }
    }

    /// Whether the profile references a protected password at all, valid or not.
    public var hasProtectedPassword: Bool { protectedPasswordRef != nil }

    /// Every protected password this profile references (its own and its jump hosts').
    public var protectedSlots: [ProtectedPasswordKey] {
        [protectedPassword].compactMap { $0 } + jumpChain.compactMap(\.protectedPassword)
    }

    var usesDeviceKey: Bool { identityKeyId.map { DeviceKeyID($0) != nil } ?? false }

    /// Whether any profile still needs `owner`'s ordinary stored secret: an ordinary password, or the passphrase of
    /// an imported key. A protected server password never makes an imported-key passphrase removable.
    public static func needsOrdinaryCredential(_ profiles: [ServerProfile], owner: String) -> Bool {
        func needs(_ method: AuthMethod, _ key: String?, _ file: String?, _ protected: Bool, _ removed: Bool) -> Bool {
            let device = key.map { DeviceKeyID($0) != nil } ?? false
            return (key != nil && !device) || file != nil || (method == .sshKey && !device)
                || (method == .password && !protected && !removed)
        }
        return profiles.contains { profile in
            (profile.id == owner
                && needs(profile.authMethod, profile.identityKeyId, profile.identityFile, profile.hasProtectedPassword,
                         profile.passwordRemoved))
                || profile.jumpChain.contains { hop in
                    needs(hop.authMethod ?? profile.authMethod, hop.effectiveIdentityKeyId(destination: profile),
                          hop.effectiveIdentityFile(destination: profile), hop.protectedPasswordRef != nil,
                          hop.passwordRemoved)
                        && (hop.credentialOwner == owner || (hop.allowSecretFallback && profile.id == owner))
                }
        }
    }
}

extension SshJumpHost {
    /// The protected password slot this jump host references, when its stored ref and binding form a valid key.
    public var protectedPassword: ProtectedPasswordKey? {
        get { ProtectedPasswordKey(stored: protectedPasswordRef, binding: protectedPasswordBinding) }
        set {
            protectedPasswordRef = newValue?.id
            protectedPasswordBinding = newValue?.binding
        }
    }
}

/// The binding of a protected password: it changes with the target's host, port and user, the owner (the slot id)
/// and the trusted host keys, so a changed target reads nothing.
public enum ProtectedPasswordBinding {
    public static func make(_ target: ServerProfile, owner: String, pins: [String]) throws -> String {
        let sorted = pins.sorted()
        guard !sorted.isEmpty else { throw PasswordTransactionError.hostKeyNotVerified }
        let array: [Any] = [owner, target.host, target.port, target.username, sorted]
        let json = try JSONSerialization.data(withJSONObject: array, options: [.withoutEscapingSlashes])
        return SHA256.hash(data: json).map { String(format: "%02x", $0) }.joined()
    }
}

extension ProtectedPasswordKey {
    init?(stored id: String?, binding: String?) {
        guard let id else { return nil }
        self.init(id: id, binding: binding ?? "")
    }
}
