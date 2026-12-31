/// The sessions in the order they were last focused, newest first; ⌘[ goes to the newest open one before the current.
public struct FocusHistory: Sendable {
    private var order: [String] = []

    public init() {}

    public var current: String? { order.first }

    public mutating func focused(_ id: String) {
        order.removeAll { $0 == id }
        order.insert(id, at: 0)
    }

    public func previous(open: Set<String>) -> String? {
        order.dropFirst().first { open.contains($0) }
    }
}
