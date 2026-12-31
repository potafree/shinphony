import Foundation

/// The state behind "Other pairings on <computer>": which rows show, which start selected, the words on each row,
/// and the remove → confirm → retire flow. This phone's older pairings start selected; another or an unknown device
/// never does.
@MainActor
public final class HostPairingsSheetModel {
    public struct Row: Equatable, Sendable {
        public let profile: String
        public let title: String
        public let subtitle: String
    }

    public struct Confirmation: Equatable, Sendable {
        public let title: String
        public let message: String
        public let profiles: [String]
    }

    public enum RemoveStyle: Equatable, Sendable {
        case destructive
        case neutral
    }

    public let title: String
    public let message: String
    public let rows: [Row]
    public private(set) var selected: Set<String>
    public private(set) var confirmation: Confirmation?
    public private(set) var isBusy = false
    public private(set) var error: String?
    public private(set) var isClosed = false
    private let onRetire: @MainActor ([String]) async throws -> HostPairingsReport?

    /// `nil` when the computer lists no other pairing: no sheet.
    public init?(report: HostPairingsReport, hostName: String?, now: Date, timeZone: TimeZone = .current,
                 onRetire: @escaping @MainActor ([String]) async throws -> HostPairingsReport?) {
        let others = report.others
        guard !others.isEmpty else { return nil }
        let count = others.count
        title = hostName.map { "Other pairings on \($0)" } ?? "Other pairings"
        message = "\(hostName ?? "This computer") also sends notifications to "
            + (count == 1 ? "1 other pairing" : "\(count) other pairings") + ". Tap to choose which to remove."
        rows = others.map { Row(profile: $0.profile, title: Self.title($0), subtitle: Self.details($0, now: now, timeZone: timeZone)) }
        selected = Set(others.filter { $0.device == .thisPhone }.map(\.profile))
        self.onRetire = onRetire
    }

    public func isSelected(_ profile: String) -> Bool { selected.contains(profile) }

    public func toggle(_ profile: String) {
        guard !isBusy, rows.contains(where: { $0.profile == profile }) else { return }
        if selected.remove(profile) == nil { selected.insert(profile) }
    }

    public var selectedProfiles: [String] { rows.map(\.profile).filter(selected.contains) }
    public var removeEnabled: Bool { !selected.isEmpty && !isBusy }
    public var removeStyle: RemoveStyle { selected.isEmpty ? .neutral : .destructive }
    public var removeLabel: String { isBusy ? "Removing…" : "Remove selected" }

    public func requestRemove() {
        let profiles = selectedProfiles
        guard !profiles.isEmpty, !isBusy else { return }
        confirmation = Confirmation(
            title: profiles.count == 1 ? "Remove 1 pairing?" : "Remove \(profiles.count) pairings?",
            message: "This computer stops sending notifications to them. Nothing changes on the devices. "
                + "To get one back, set up notifications again on that device.",
            profiles: profiles
        )
    }

    public func cancelRemove() { confirmation = nil }

    public func confirmRemove() async {
        guard let confirmation, !isBusy else { return }
        self.confirmation = nil
        isBusy = true
        error = nil
        do {
            _ = try await onRetire(confirmation.profiles)
            isClosed = true
        } catch let PairingError.hook(code) {
            error = "Could not remove the pairings (\(code)). Nothing was removed if the computer did not answer. Try again later."
        } catch {
            self.error = "Could not reach the computer. Try again later."
        }
        isBusy = false
    }

    public func keepAll() { isClosed = true }

    static func title(_ row: HostPairing) -> String {
        let label: String
        switch row.device {
        case .thisPhone: label = "This phone (older pairing)"
        case .other: label = "Another device"
        case .unknown: label = "Unknown device"
        }
        return refused(row) ? "\(label) · no longer reachable" : label
    }

    static func refused(_ row: HostPairing) -> Bool {
        row.lastCode == "http_401" || row.lastCode == "unauthorized"
    }

    static func details(_ row: HostPairing, now: Date, timeZone: TimeZone) -> String {
        var parts = [row.isPrivate ? "Encrypted" : "Not encrypted"]
        switch row.lane {
        case "production": break
        case "testflight": parts.append("TestFlight")
        case "sandbox": parts.append("Development build")
        default: parts.append(row.lane)
        }
        parts.append(last(row, now: now, timeZone: timeZone))
        if let created = row.created, row.lastCode == nil {
            parts.append("added \(date(created, now: now, timeZone: timeZone))")
        }
        return parts.joined(separator: " · ")
    }

    static func last(_ row: HostPairing, now: Date, timeZone: TimeZone) -> String {
        guard let code = row.lastCode else { return "nothing sent yet" }
        let when = row.lastAt.map { " " + ago($0, now: now, timeZone: timeZone) } ?? ""
        switch code {
        case "accepted": return "delivered\(when)"
        case "http_401", "unauthorized": return "refused by the relay\(when)"
        case "pairing_retired": return "removed\(when)"
        default: return "failed\(when)"
        }
    }

    static func date(_ at: Date, now: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let sameYear = calendar.component(.year, from: at) == calendar.component(.year, from: now)
        return format(at, sameYear ? "d MMM" : "d MMM y", timeZone: timeZone)
    }

    static func ago(_ at: Date, now: Date, timeZone: TimeZone) -> String {
        let seconds = Int(now.timeIntervalSince(at))
        let minutes = seconds / 60, hours = seconds / 3600, days = seconds / 86400
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes) min ago" }
        if hours < 24 { return "\(hours) h ago" }
        if days < 30 { return days == 1 ? "yesterday" : "\(days) days ago" }
        return format(at, "d MMM", timeZone: timeZone)
    }

    private static func format(_ date: Date, _ pattern: String, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}
