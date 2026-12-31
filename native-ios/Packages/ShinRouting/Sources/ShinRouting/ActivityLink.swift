import Foundation

/// The Live Activity's tap link, `shinphony://activity?host=<id>[&answer=<n>]` (NR-66; the widget's
/// `TaskActivityAttributes.url(for:)`). Routing only parses it: the app resolves the host's running activity through
/// ActivityKit and builds the tap from that activity's own state, never from anything else the URL claims.
public struct ActivityLink: Equatable, Sendable {
    public var hostId: String
    /// A question's option, 1...4 (the Lock Screen shows at most 4). The app accepts it only when the activity's
    /// current state is a question with that many options and a verified answer route.
    public var answer: Int?

    public init(hostId: String, answer: Int?) {
        self.hostId = hostId
        self.answer = answer
    }

    public static func parse(_ url: URL) -> ActivityLink? {
        guard url.scheme == "shinphony", url.host == "activity", url.absoluteString.utf8.count <= 512,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        let hosts = items.filter { $0.name == "host" }
        guard hosts.count == 1, let host = hosts[0].value, RoutePattern.matches(host, "[A-Za-z0-9_-]{1,64}") else {
            return nil
        }
        let answer = items.first(where: { $0.name == "answer" })?.value
            .flatMap { RoutePattern.matches($0, "[1-4]") ? Int($0) : nil }
        return ActivityLink(hostId: host, answer: answer)
    }

    /// The tap the host's activity stands for: `payload` is the activity's state in the tap shape
    /// (`TaskActivityShared.payload`), bounded by `PushTap.parse`. Nil when it names another host or is malformed.
    public func tap(payload: [String: Any]) -> PushTap? {
        guard let tap = PushTap.parse(payload), tap.hostId == hostId else { return nil }
        return tap
    }
}
