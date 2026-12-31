import Foundation
import ShinModels

/// Whose pairing a row is, as the Hook answers `thisPhone` from the phone tag.
public enum PairingDevice: Equatable, Sendable {
    case thisPhone
    case other
    case unknown
}

/// One active pairing on a computer (`shinphony-hook pairings`). The Hook never sends a token, host id or tag, and
/// nothing else in a row is kept.
public struct HostPairing: Equatable, Sendable {
    public let profile: String
    public let lane: String
    public let isPrivate: Bool
    public let device: PairingDevice
    public let created: Date?
    /// `accepted`, `http_401`, `pairing_retired` or another delivery code; `nil` when nothing was sent yet.
    public let lastCode: String?
    public let lastAt: Date?

    public static func isValidProfile(_ profile: String) -> Bool {
        profile.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression) != nil
    }

    /// `nil` for a row outside pairings-v1; unknown fields are ignored.
    public static func parse(_ raw: JSONValue) -> HostPairing? {
        guard case let .object(fields) = raw,
              case let .string(profile)? = fields["profile"], isValidProfile(profile),
              case let .string(lane)? = fields["lane"],
              case let .bool(isPrivate)? = fields["private"]
        else { return nil }
        let device: PairingDevice
        switch fields["thisPhone"] {
        case .bool(true)?: device = .thisPhone
        case .bool(false)?: device = .other
        case .string("unknown")?: device = .unknown
        default: return nil
        }
        var lastCode: String?
        var lastAt: Date?
        if case let .object(last)? = fields["last"] {
            if case let .string(code)? = last["code"], code.range(of: "^[a-z][a-z0-9_]{0,79}$", options: .regularExpression) != nil {
                lastCode = code
            }
            lastAt = time(last["at"])
        }
        return HostPairing(profile: profile, lane: lane, isPrivate: isPrivate, device: device,
                           created: time(fields["created"]), lastCode: lastCode, lastAt: lastAt)
    }

    static func time(_ value: JSONValue?) -> Date? {
        guard case let .string(text)? = value else { return nil }
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }
}

/// One computer's pairing list, read on a reach of that computer.
public struct HostPairingsReport: Equatable, Sendable {
    public let hostId: String
    /// This phone's current pairing for the computer; never offered for removal.
    public let ownProfile: String
    public let pairings: [HostPairing]
    /// Read right after this phone made a new pairing: the moment to ask.
    public let afterNewPairing: Bool

    public init(hostId: String, ownProfile: String, pairings: [HostPairing], afterNewPairing: Bool) {
        self.hostId = hostId
        self.ownProfile = ownProfile
        self.pairings = pairings
        self.afterNewPairing = afterNewPairing
    }

    public var others: [HostPairing] { pairings.filter { $0.profile != ownProfile } }

    /// `nil` when the answer is not a pairing list; rows that do not parse are dropped.
    public static func parse(_ json: [String: JSONValue], hostId: String, ownProfile: String, afterNewPairing: Bool) -> HostPairingsReport? {
        guard case let .array(rows)? = json["pairings"] else { return nil }
        return HostPairingsReport(hostId: hostId, ownProfile: ownProfile, pairings: rows.compactMap(HostPairing.parse),
                                  afterNewPairing: afterNewPairing)
    }
}

/// The last pairing list per computer, in memory only. "Other pairings" rows read from here; a reach refreshes it.
@MainActor
public final class HostPairingsBoard {
    private var reports: [String: HostPairingsReport] = [:]
    public var onChange: (() -> Void)?

    public init() {}

    public func report(_ hostId: String) -> HostPairingsReport? { reports[hostId] }

    /// The report behind an "Other pairings" row, or `nil` when there is nothing else to show.
    public func otherPairingsRow(hostId: String) -> HostPairingsReport? {
        guard let report = reports[hostId], !report.others.isEmpty else { return nil }
        return report
    }

    public func put(_ report: HostPairingsReport) {
        reports[report.hostId] = report
        onChange?()
    }

    public func clear(_ hostId: String) {
        if reports.removeValue(forKey: hostId) != nil { onChange?() }
    }
}
