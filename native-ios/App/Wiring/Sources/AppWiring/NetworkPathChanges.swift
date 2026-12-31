import Foundation
import Network

/// PW-D2 (#979, #860): tells the connection pool when the network path changes (Wi-Fi to cellular, a new Wi-Fi, VPN
/// up or down). The first update is the current path, not a change, and is skipped; so is an update that leaves the
/// interfaces and status as they were. Event driven: `NWPathMonitor` calls back, nothing polls.
public final class NetworkPathChanges: @unchecked Sendable {
    /// What identifies a path for change detection: its status and the interfaces it uses, in order.
    public struct Signature: Equatable, Sendable {
        public let satisfied: Bool
        public let interfaces: [String]

        public init(satisfied: Bool, interfaces: [String]) {
            self.satisfied = satisfied
            self.interfaces = interfaces
        }
    }

    private let lock = NSLock()
    private var last: Signature?
    private let changed: @Sendable () -> Void
    private let monitor: NWPathMonitor?

    /// `start` false keeps the monitor off (tests feed `update(_:)` directly).
    public init(start: Bool = true, changed: @escaping @Sendable () -> Void) {
        self.changed = changed
        guard start else {
            monitor = nil
            return
        }
        let monitor = NWPathMonitor()
        self.monitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            self?.update(Signature(
                satisfied: path.status == .satisfied, interfaces: path.availableInterfaces.map(\.name)))
        }
        monitor.start(queue: DispatchQueue(label: "app.shinphony.path-changes", qos: .utility))
    }

    deinit {
        monitor?.cancel()
    }

    public func update(_ signature: Signature) {
        let isChange = lock.withLock { () -> Bool in
            defer { last = signature }
            guard let last else { return false }
            return last != signature
        }
        if isChange { changed() }
    }
}
