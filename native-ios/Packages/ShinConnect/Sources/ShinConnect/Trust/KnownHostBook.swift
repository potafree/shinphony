import Foundation
import ShinStore

/// How a presented key compares with the trusted keys.
public enum KnownHostCheck: Sendable, Hashable {
    case trusted
    /// No key of the presented key type (and fingerprint scheme) is stored for this host and port.
    case unknown
    /// A different key of the same type is stored for this host and port. Never trusted without its own confirmation.
    case changed(previousFingerprint: String)
}

/// The trusted host keys (U3), one per host, port and key type (#728), like OpenSSH's known_hosts. A server with
/// several host keys may show another type than the one trusted; that is a first-seen key, not a changed one.
/// Dart reads the first entry of a host and port, so a new type is appended after the existing ones (rollback).
public struct KnownHostBook: Sendable, Equatable {
    public let entries: [KnownHostEntry]

    public init(_ entries: [KnownHostEntry] = []) {
        self.entries = entries
    }

    /// The key types trusted for `host:port`, in stored order: the dial asks the server for them first.
    public func hostKeyAlgorithms(host: String, port: Int) -> [String] {
        var types: [String] = []
        for entry in entries where entry.host == host && entry.port == port && !entry.keyType.isEmpty {
            if !types.contains(entry.keyType) { types.append(entry.keyType) }
        }
        return types
    }

    /// `algorithm` is the presented key's type (`ssh-ed25519`, `ecdsa-sha2-nistp256`, `ssh-rsa`, ...). An entry
    /// without a recorded type counts as every type, so a different key still reads as a change (fail closed).
    public func check(host: String, port: Int, algorithm: String, fingerprint: String) -> KnownHostCheck {
        let stored = entries.filter { $0.host == host && $0.port == port }
        if stored.contains(where: { $0.fingerprint == fingerprint }) { return .trusted }
        let kind = Self.keyKind(algorithm)
        let sameType = stored.filter { $0.keyType.isEmpty || Self.keyKind($0.keyType) == kind }
        let scheme = Self.scheme(of: fingerprint)
        guard let previous = sameType.first(where: { Self.scheme(of: $0.fingerprint) == scheme }) else { return .unknown }
        return .changed(previousFingerprint: previous.fingerprint)
    }

    /// The trusted key of a different type for `host:port`, if any: the presented `algorithm` is a new type for a
    /// host already in the book (#733). An untyped entry counts as the presented type, so it is never "another type".
    public func previouslyTrustedOtherType(host: String, port: Int, algorithm: String) -> KnownHostEntry? {
        let kind = Self.keyKind(algorithm)
        return entries.first { entry in
            entry.host == host && entry.port == port && !entry.keyType.isEmpty
                && Self.keyKind(entry.keyType) != kind
        }
    }

    /// This book with `fingerprint` as the only trusted key of its type for `host:port`. Keys of other types and
    /// other hosts stay as they were read; a replaced type keeps its place, a new type goes last (Dart reads first).
    public func trusting(host: String, port: Int, algorithm: String, fingerprint: String, trustedAt: Date) -> KnownHostBook {
        let entry = KnownHostEntry(host: host, port: port, keyType: algorithm, fingerprint: fingerprint,
                                   trustedAt: Self.timestamp(trustedAt))
        let kind = Self.keyKind(algorithm)
        let replaces = { (old: KnownHostEntry) in
            old.host == host && old.port == port && (old.keyType.isEmpty || Self.keyKind(old.keyType) == kind)
        }
        var next: [KnownHostEntry] = []
        var placed = false
        for old in entries {
            if replaces(old) {
                if !placed { next.append(entry) }
                placed = true
            } else {
                next.append(old)
            }
        }
        if !placed { next.append(entry) }
        return KnownHostBook(next)
    }

    /// One key type per key: RSA signature methods (`rsa-sha2-256/512`, which dartssh2 may have stored) are `ssh-rsa`.
    private static func keyKind(_ type: String) -> String {
        switch type {
        case "ssh-rsa", "rsa-sha2-256", "rsa-sha2-512": "ssh-rsa"
        default: type
        }
    }

    private static func scheme(of fingerprint: String) -> String {
        guard let separator = fingerprint.firstIndex(of: ":"), separator > fingerprint.startIndex else { return "" }
        return fingerprint[..<separator].uppercased()
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }
}
