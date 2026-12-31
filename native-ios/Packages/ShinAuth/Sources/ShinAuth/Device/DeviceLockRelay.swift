import Foundation
import ShinKit

/// Something that follows the device lock and the app lifecycle (AU-1).
public protocol DeviceLockFollower: Sendable {
    /// Protected data is about to become unavailable.
    func deviceLocked() async
    /// Protected data is available again.
    func deviceUnlocked() async
    /// The app's lifecycle phase changed. Followers that track the lifecycle themselves ignore it.
    func lifecyclePhaseChanged(_ phase: LifecyclePhase) async
}

extension DeviceLockFollower {
    public func lifecyclePhaseChanged(_ phase: LifecyclePhase) async {}
}

extension SecureEnclaveDeviceKeyStore: DeviceLockFollower {}
extension KeychainProtectedPasswordStore: DeviceLockFollower {}

extension BiometricGate: DeviceLockFollower {
    public func lifecyclePhaseChanged(_ phase: LifecyclePhase) async {
        apply(phase)
    }
}

/// Hands the protected-data notifications (`willLock`, `didUnlock`) and, when given, the lifecycle phases to every
/// follower, one event at a time and in arrival order, so an unlock never overtakes the lock before it (AU-1: before
/// this only the lock reached the key stores, and nothing reached the Face ID gate).
public final class DeviceLockRelay: @unchecked Sendable {
    public enum Event: Sendable, Hashable {
        case locked
        case unlocked
        case phase(LifecyclePhase)
    }

    private let center: NotificationCenter
    private var tokens: [NSObjectProtocol] = []
    private var worker: Task<Void, Never>?
    private var phases: Task<Void, Never>?

    /// `handled` is called after every follower has seen an event (tests wait on it).
    public init(center: NotificationCenter, willLock: Notification.Name, didUnlock: Notification.Name,
                lifecycle: (any LifecyclePhaseSource)?, followers: [any DeviceLockFollower],
                handled: (@Sendable (Event) -> Void)? = nil) {
        self.center = center
        let (events, sink) = AsyncStream.makeStream(of: Event.self)
        worker = Task {
            for await event in events {
                for follower in followers {
                    switch event {
                    case .locked: await follower.deviceLocked()
                    case .unlocked: await follower.deviceUnlocked()
                    case let .phase(phase): await follower.lifecyclePhaseChanged(phase)
                    }
                }
                handled?(event)
            }
        }
        tokens.append(center.addObserver(forName: willLock, object: nil, queue: nil) { _ in sink.yield(.locked) })
        tokens.append(center.addObserver(forName: didUnlock, object: nil, queue: nil) { _ in sink.yield(.unlocked) })
        if let lifecycle {
            phases = Task {
                for await phase in lifecycle.phases() { sink.yield(.phase(phase)) }
            }
        }
    }

    deinit {
        tokens.forEach(center.removeObserver)
        phases?.cancel()
        worker?.cancel()
    }
}
