import Foundation
import ShinAuth
import ShinModels

/// The route of one device key: the target itself, or one jump host of a saved connection with the hops before it.
/// A jump host's key is bound to its parent connection and its stable hop id (M41).
public enum DeviceKeyRoute {
    /// The migration journal id: the parent's id for the target, `hop:<base64url(["parent","hop"])>` for a jump host.
    public static func journalID(_ parent: ServerProfile, jumpID: String?) -> String {
        guard let jumpID else { return parent.id }
        let text = PairJSON.encode(.array([.string(parent.id), .string(jumpID)]))
        let encoded = Data(text.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        return "hop:" + encoded
    }

    public static func validate(_ parent: ServerProfile) throws {
        let ids = Set(parent.jumpChain.map(\.id))
        guard ids.count == parent.jumpChain.count, !ids.contains("") else { throw DeviceKeySetupError.duplicateHopIDs }
    }

    /// The hop with every inherited setting written out, so a later change of the target cannot change it.
    public static func explicitHop(_ hop: SshJumpHost, parent: ServerProfile) -> SshJumpHost {
        hop.copying(
            username: .some(hop.username ?? parent.username),
            identityFile: .some(hop.effectiveIdentityFile(destination: parent)),
            identityKeyId: .some(hop.effectiveIdentityKeyId(destination: parent)),
            authMethod: .some(hop.authMethod ?? parent.authMethod),
            inheritIdentity: false
        )
    }

    /// The profile one setup signs in to: the parent, or the jump host as a target behind the hops before it.
    public static func target(_ parent: ServerProfile, jumpID: String? = nil) throws -> ServerProfile {
        try validate(parent)
        guard let jumpID else { return parent }
        guard let index = parent.jumpChain.firstIndex(where: { $0.id == jumpID }) else {
            throw DeviceKeySetupError.hopMissing
        }
        let hop = explicitHop(parent.jumpChain[index], parent: parent)
        return ServerProfile(
            id: journalID(parent, jumpID: jumpID),
            name: hop.name ?? hop.host,
            host: hop.host,
            port: hop.port,
            username: hop.username ?? parent.username,
            authMethod: hop.authMethod ?? parent.authMethod,
            identityFile: hop.identityFile,
            identityKeyId: hop.identityKeyId,
            protectedPasswordRef: hop.protectedPasswordRef,
            protectedPasswordBinding: hop.protectedPasswordBinding,
            passwordRemoved: hop.passwordRemoved,
            jumpChain: parent.jumpChain.prefix(index).map { explicitHop($0, parent: parent) }
        )
    }

    /// Who owns the ordinary saved password of the selected node.
    public static func credentialOwner(_ parent: ServerProfile, jumpID: String?) -> String {
        guard let jumpID else { return parent.id }
        return parent.jumpChain.first { $0.id == jumpID }?.credentialOwner ?? parent.id
    }

    /// The parent with the selected node moved to `method`/`keyID`. Only this connection's copy of a hop changes.
    public static func replacingTarget(_ parent: ServerProfile, jumpID: String?, method: AuthMethod,
                                       keyID: String?) -> ServerProfile {
        var updated = parent
        guard let jumpID else {
            updated.authMethod = method
            updated.identityKeyId = keyID
            updated.identityFile = nil
            return updated
        }
        updated.jumpChain = parent.jumpChain.map { hop in
            guard hop.id == jumpID else { return hop }
            return hop.copying(identityFile: .some(nil), identityKeyId: .some(keyID), authMethod: .some(method),
                               inheritIdentity: false, allowSecretFallback: false)
        }
        return updated
    }

    /// The journal's `target`: `["host",port,"user"]` as Dart writes it.
    public static func targetText(_ profile: ServerProfile) -> String {
        PairJSON.encode(.array([.string(profile.host), .int(profile.port), .string(profile.username)]))
    }

    /// The journal's `route`: the frozen hops before the target.
    static func routeText(_ profile: ServerProfile) -> String {
        let hops = profile.jumpChain.map { hop -> JSONValue in
            (try? JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(hop))) ?? .null
        }
        return PairJSON.encode(.array(hops))
    }

    /// Whether this route may start device key setup: a password target, or a target that already has a device key.
    public static func canSetUp(_ profile: ServerProfile) -> Bool {
        profile.authMethod == .password || (profile.identityKeyId.map { DeviceKeyID($0) != nil } ?? false)
    }

    static func canonical(_ profile: ServerProfile) -> String {
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(profile)) else { return "" }
        return PairJSON.encode(value)
    }
}
