#if canImport(UIKit)
import ShinKit
import UIKit

/// Feeds `ShellLifecyclePhaseSource` from the `UIApplication` notifications; the only reader of application state.
@MainActor
public final class ShellLifecycleObserver {
    private let center: NotificationCenter
    private var tokens: [NSObjectProtocol] = []

    public init(source: ShellLifecyclePhaseSource, center: NotificationCenter = .default) {
        self.center = center
        let changes: [(Notification.Name, LifecyclePhase)] = [
            (UIApplication.didBecomeActiveNotification, .active),
            (UIApplication.willResignActiveNotification, .inactive),
            (UIApplication.didEnterBackgroundNotification, .background),
            (UIApplication.willEnterForegroundNotification, .inactive),
        ]
        tokens = changes.map { name, phase in
            center.addObserver(forName: name, object: nil, queue: nil) { _ in source.set(phase) }
        }
    }

    isolated deinit {
        tokens.forEach(center.removeObserver)
    }

    public static func phase(for state: UIApplication.State) -> LifecyclePhase {
        switch state {
        case .active: .active
        case .background: .background
        default: .inactive
        }
    }
}
#endif
