import Foundation

/// What a scene restores after the system ends it: the open list entry, if any.
public struct ShellRestorationState: Codable, Sendable, Hashable {
    public static let activityType = "net.potafree.shinphony.scene"
    public static let currentVersion = 1
    public static let initial = ShellRestorationState(selectedEntry: nil, showsContent: false)

    public var version: Int
    public var selectedEntry: String?
    public var showsContent: Bool

    public init(selectedEntry: String?, showsContent: Bool) {
        version = Self.currentVersion
        self.selectedEntry = selectedEntry
        self.showsContent = showsContent
    }

    public init(data: Data?) {
        guard let data,
              let decoded = try? JSONDecoder().decode(ShellRestorationState.self, from: data),
              decoded.version == Self.currentVersion
        else {
            self = .initial
            return
        }
        self = decoded
    }

    public func encoded() -> Data? {
        try? JSONEncoder().encode(self)
    }
}
