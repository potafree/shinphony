import Foundation
import ShinModels

/// Windows local accounts (TF 161): `COMPUTER\user` is paired as plain `user`. Only a domain part equal to one of the
/// computer's own names (case-insensitive) is dropped; a real domain or Microsoft account keeps `DOMAIN\user`.
public enum PairingUser {
    public enum Problem: Equatable, Sendable {
        case length
        case controlCharacters

        public var message: String {
            switch self {
            case .length: return "Use a user of 1–64 characters"
            case .controlCharacters: return "No control characters"
            }
        }
    }

    public static func plainUser(_ username: String, computerNames: [String]) -> String {
        guard let split = username.firstIndex(of: "\\"), split != username.startIndex,
              username.index(after: split) != username.endIndex
        else { return username }
        let domain = username[..<split]
        let name = username[username.index(after: split)...]
        guard !name.contains("\\") else { return username }
        for raw in computerNames {
            let computer = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !computer.isEmpty, computer.lowercased() == domain.lowercased() { return String(name) }
        }
        return username
    }

    /// The names a paired computer is known by: its name, its address, and the address's first label (never an IP).
    public static func computerNames(_ server: ServerProfile) -> [String] {
        let host = server.host.trimmingCharacters(in: .whitespacesAndNewlines)
        let isIPv4 = host.range(of: "^\\d+(\\.\\d+){3}$", options: .regularExpression) != nil
        let firstLabel = isIPv4 ? "" : String(host.split(separator: ".", omittingEmptySubsequences: false).first ?? "")
        return [server.name, host, firstLabel]
    }

    /// True for a profile the pairing flow created (`ssh-pair-<invitation>`).
    public static func isPairedProfile(_ server: ServerProfile) -> Bool {
        server.id.hasPrefix("ssh-pair-")
    }

    /// The user a pairing profile saved before TF 161 should carry, or `nil` when it already is right.
    public static func migratedUser(_ server: ServerProfile) -> String? {
        guard isPairedProfile(server) else { return nil }
        let plain = plainUser(server.username, computerNames: computerNames(server))
        return plain == server.username ? nil : plain
    }

    /// A user typed on the pairing review: 1–64 characters after trimming, no control characters.
    public static func problem(_ value: String) -> Problem? {
        let user = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if user.isEmpty || user.utf16.count > 64 { return .length }
        if user.range(of: "[\\x00-\\x1f\\x7f]", options: .regularExpression) != nil { return .controlCharacters }
        return nil
    }
}
