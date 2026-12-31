import Foundation
import ShinL10n
import ShinModels

/// What one OpenSSH config import does to the saved computers (port of
/// `AppController.importOpenSshConfig`): every concrete Host alias becomes a profile; one that
/// matches a saved profile (same name, host, user and port, case-insensitive) updates it in place
/// and keeps its id and colour. Pure: Home (NR-99) checks capacity and saves `profiles`.
public struct OpenSshImportPlan: Equatable, Sendable {
    public var parsed: Int
    public var added: Int
    public var updated: Int
    /// Every saved computer after the import, in order (new ones at the end).
    public var profiles: [ServerProfile]
    /// The imported profiles, in config order (the first is selected after the import).
    public var imported: [ServerProfile]

    public var hasChanges: Bool { added > 0 || updated > 0 }

    /// The confirmation line ("Imported 4 profiles", "Updated 4 profiles", …).
    public var message: String {
        func count(_ n: Int) -> String { n == 1 ? L10n.Onboarding.oneProfile : L10n.Onboarding.profiles(n) }
        if !hasChanges { return L10n.Onboarding.noValidProfiles }
        if added == 0 { return L10n.Onboarding.importUpdated(count(updated)) }
        if updated == 0 { return L10n.Onboarding.importImported(count(added)) }
        return L10n.Onboarding.importBoth(count(added), count(updated))
    }
}

public enum OpenSshImport {
    /// The sample the sheet opens with: a documentation-only address (RFC 5737), a jump host and a
    /// working directory, so the format explains itself.
    public static let sampleConfig = """
    Host prod
      HostName 192.0.2.10
      User deploy
      Port 22
      IdentityFile ~/.ssh/id_ed25519
      ProxyJump bastion.example.com
      RemoteCommand cd /srv/app

    """

    /// A parsed Host entry as a saved computer.
    public static func profile(from config: OpenSshHostConfig) -> ServerProfile {
        ServerProfile(
            name: config.name, host: config.host, port: config.port, username: config.username,
            authMethod: config.usesIdentityFile ? .sshKey : .password,
            identityFile: config.identityFile, workspacePath: config.workspacePath,
            jumpChain: config.jumpChain.map { SshJumpHost(host: $0.host, port: $0.port, username: $0.username) })
    }

    public static func plan(_ text: String, existing: [ServerProfile], defaultUsername: String? = nil) -> OpenSshImportPlan {
        let parsed = OpenSshConfigParser.parse(text, defaultUsername: defaultUsername).map(profile(from:))
        var planned = existing
        var imported: [ServerProfile] = []
        var added = 0, updated = 0
        for var profile in parsed {
            if let index = planned.firstIndex(where: { same($0, profile) }) {
                profile.id = planned[index].id
                profile.colorTag = planned[index].colorTag
                planned[index] = profile
                updated += 1
            } else {
                planned.append(profile)
                added += 1
            }
            imported.append(profile)
        }
        return OpenSshImportPlan(parsed: parsed.count, added: added, updated: updated,
                                 profiles: planned, imported: imported)
    }

    private static func same(_ a: ServerProfile, _ b: ServerProfile) -> Bool {
        func key(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return key(a.name) == key(b.name) && key(a.host) == key(b.host)
            && key(a.username) == key(b.username) && a.port == b.port
    }
}
