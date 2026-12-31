import CryptoKit
import Foundation
import ShinModels

/// The signed Hook release: origin, trust root and the oldest sequence any build accepts (same as the Flutter app).
public enum HookRelease {
    public static let origin = "https://downloads.potafree.net"
    public static let publicKey = "1opwV+ZbnbcZ6LTmaj57iBLWjdYbWhFMbbsKwSD+it4="
    public static let minimumSequence = 2_026_102_307
    public static let manifestPath = "/agent/stable/manifest.json"
    public static var manifestURL: URL { URL(string: origin + manifestPath)! }
    static let manifestLimit = 1024 * 1024
    static let artifactLimit = 64 * 1024 * 1024

    /// The platforms the computer setup command installs: the shell bootstrap knows exactly these flags.
    public static let installPlatforms = ["darwin-arm64", "darwin-amd64", "linux-arm64", "linux-amd64"]

    /// Every platform the signed release ships. A Windows computer reports a Windows helper hash, so trusting a
    /// pairing looks at every signed target (TF 159).
    public static let helperPlatforms = installPlatforms + ["windows-amd64", "windows-arm64"]

    static func isHash(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    /// An origin-only URL check: https, the release host, no user, query or fragment, a path under `/agent/`.
    static func isReleaseURL(_ url: URL, pathPrefix: String = "/agent/") -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        return "\(parts.scheme ?? "")://\(parts.host ?? "")" == origin && parts.port == nil && parts.user == nil
            && parts.password == nil && parts.query == nil && parts.fragment == nil
            && parts.path.hasPrefix(pathPrefix)
    }
}

/// Why a release step failed. `isTransport` marks the only failures that keep an observed capability (M36): the
/// network, the HTTP status, a timeout. Every signature, expiry, rollback, shape, size or trust-write failure is not
/// transport and always blocks.
public enum HookReleaseError: Error, Equatable, Sendable {
    case transport(String)
    case invalid(String)
    case trustWriteFailed
    case sshPairingUnsupported

    public var code: String {
        switch self {
        case let .transport(code), let .invalid(code): return code
        case .trustWriteFailed: return "release_trust_write_failed"
        case .sshPairingUnsupported: return "ssh_pairing_unsupported"
        }
    }

    public var isTransport: Bool {
        if case .transport = self { return true }
        return false
    }
}

/// One signed target of the release.
public struct HookReleaseTarget: Equatable, Sendable {
    public let platform: String
    public let sha256: String
    public let length: Int
    public let url: URL
}

/// A verified manifest (`schema` 1).
public struct HookManifest: Equatable, Sendable {
    public let sequence: Int
    public let expires: Date
    public let targets: [String: JSONValue]
    public let updatePolicy: JSONValue?
    public let bootstrapHash: String?
    public let sshPairing: Bool

    /// Verifies the Ed25519 envelope `{payload, signature}`, then schema, sequence (U31: never below `minimumSequence`)
    /// and expiry. Nothing here touches storage.
    public static func verify(_ raw: Data, publicKey: String = HookRelease.publicKey, now: Date = Date(),
                              minimumSequence: Int = HookRelease.minimumSequence) throws -> HookManifest {
        guard raw.count <= HookRelease.manifestLimit else { throw HookReleaseError.invalid("release_manifest_too_large") }
        guard let text = String(data: raw, encoding: .utf8),
              case let .object(envelope)? = try? JSONValue(parsingJSON: text),
              case let .string(payloadText)? = envelope["payload"], case let .string(signatureText)? = envelope["signature"],
              let payload = Data(base64Encoded: payloadText), let signature = Data(base64Encoded: signatureText)
        else { throw HookReleaseError.invalid("release_manifest_malformed") }
        guard let keyBytes = Data(base64Encoded: publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyBytes),
              key.isValidSignature(signature, for: payload)
        else { throw HookReleaseError.invalid("release_signature_invalid") }
        guard let payloadString = String(data: payload, encoding: .utf8),
              case let .object(manifest)? = try? JSONValue(parsingJSON: payloadString)
        else { throw HookReleaseError.invalid("release_manifest_malformed") }
        guard manifest["schema"] == .int(1), case let .int(sequence)? = manifest["sequence"], sequence >= minimumSequence,
              case let .string(expiresText)? = manifest["expires"], let expires = parseISO8601(expiresText), expires > now
        else { throw HookReleaseError.invalid("release_expired_or_downgraded") }
        var bootstrap: String?
        if case let .string(value)? = manifest["bootstrapHash"] { bootstrap = value }
        return HookManifest(sequence: sequence, expires: expires, targets: manifest["targets"]?.objectValue ?? [:],
                            updatePolicy: manifest["updatePolicy"].flatMap { $0 == .null ? nil : $0 },
                            bootstrapHash: bootstrap, sshPairing: manifest["sshPairing"] == .int(1))
    }

    /// The signed metadata for `platform`, with its length, hash and URL checked.
    public func target(_ platform: String) throws -> HookReleaseTarget {
        guard case let .object(target)? = targets[platform] else { throw HookReleaseError.invalid("unsupported_platform") }
        guard case let .int(length)? = target["length"], length > 0, length <= HookRelease.artifactLimit,
              case let .string(hash)? = target["sha256"], HookRelease.isHash(hash),
              case let .string(urlText)? = target["url"], let url = URL(string: urlText)
        else { throw HookReleaseError.invalid("invalid_release_target") }
        guard URLComponents(url: url, resolvingAgainstBaseURL: false)?.path == "/agent/targets/agent/\(hash).\(platform)" else {
            throw HookReleaseError.invalid("invalid_release_target")
        }
        guard HookRelease.isReleaseURL(url) else { throw HookReleaseError.invalid("invalid_release_origin") }
        return HookReleaseTarget(platform: platform, sha256: hash, length: length, url: url)
    }

    /// RFC 3339 with `Z` or an offset, optional fraction of any length. No zone reads as UTC.
    static func parseISO8601(_ text: String) -> Date? {
        let pattern = #"^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2}):(\d{2})(\.\d+)?(Z|[+-]\d{2}:?\d{2})?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        else { return nil }
        func group(_ index: Int) -> String? {
            guard let range = Range(match.range(at: index), in: text) else { return nil }
            return String(text[range])
        }
        var parts = DateComponents()
        parts.year = Int(group(1)!)
        parts.month = Int(group(2)!)
        parts.day = Int(group(3)!)
        parts.hour = Int(group(4)!)
        parts.minute = Int(group(5)!)
        parts.second = Int(group(6)!)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        guard let base = calendar.date(from: parts) else { return nil }
        var offset = 0
        if let zone = group(8), zone != "Z" {
            let digits = zone.dropFirst().replacingOccurrences(of: ":", with: "")
            guard let hours = Int(digits.prefix(2)), let minutes = Int(digits.suffix(2)) else { return nil }
            offset = (hours * 3600 + minutes * 60) * (zone.hasPrefix("-") ? -1 : 1)
        }
        let fraction = group(7).flatMap { Double("0" + $0) } ?? 0
        return base.addingTimeInterval(fraction - Double(offset))
    }
}
