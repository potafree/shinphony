import Foundation

public protocol LocalNetworkProbing: Sendable {
    /// Probes once. Timeout and failure yield `.unknown`; cancelling the
    /// calling task yields `.notDetermined`. Always finishes and always
    /// cancels the probe session.
    func probe() async -> LocalNetworkPermission

    /// Probes only when `host` is a local-network host; other hosts
    /// return `.granted` (no permission needed) without probing.
    func probeIfNeeded(host: String) async -> LocalNetworkPermission
}

/// The production prober. The first decisive browser signal wins; a
/// non-decisive wait keeps the probe running until the timeout.
public final class LocalNetworkProber: LocalNetworkProbing, Sendable {
    public static let defaultTimeout: Duration = .seconds(3)
    public static let bonjourServiceType = "_shinphony._tcp"

    private let timeout: Duration
    private let sessionFactory: LocalNetworkProbeSessionFactory

    public init(
        timeout: Duration = LocalNetworkProber.defaultTimeout,
        sessionFactory: LocalNetworkProbeSessionFactory? = nil
    ) {
        self.timeout = timeout
        self.sessionFactory = sessionFactory ?? { NWLocalNetworkProbeSession() }
    }

    public func probe() async -> LocalNetworkPermission {
        let deadline = ContinuousClock.now + timeout
        let session = sessionFactory()
        let run = ProbeRun(session: session)
        session.onSignal = { signal in run.deliver(signal) }
        session.start()

        let timeoutTask = Task { [weak run] in
            try? await Task.sleep(until: deadline)
            run?.finish(.unknown)
        }
        defer { timeoutTask.cancel() }

        return await withTaskCancellationHandler {
            await run.wait()
        } onCancel: {
            run.finish(.notDetermined)
        }
    }

    public func probeIfNeeded(host: String) async -> LocalNetworkPermission {
        guard isLocalNetworkHost(host) else { return .granted }
        return await probe()
    }
}

final class ProbeRun: @unchecked Sendable {
    private let lock = NSLock()
    private let session: any LocalNetworkProbeSession
    private var continuation: CheckedContinuation<LocalNetworkPermission, Never>?
    private var pendingResult: LocalNetworkPermission?
    private var finished = false

    init(session: any LocalNetworkProbeSession) {
        self.session = session
    }

    func deliver(_ signal: ProbeSignal) {
        guard let permission = signal.permission else { return }
        finish(permission)
    }

    func wait() async -> LocalNetworkPermission {
        if Task.isCancelled {
            finish(.notDetermined)
        }
        return await withCheckedContinuation { (continuation: CheckedContinuation<LocalNetworkPermission, Never>) in
            lock.lock()
            if let pendingResult {
                lock.unlock()
                continuation.resume(returning: pendingResult)
            } else if finished {
                lock.unlock()
                continuation.resume(returning: .unknown)
            } else {
                self.continuation = continuation
                lock.unlock()
            }
        }
    }

    func finish(_ permission: LocalNetworkPermission) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let continuation = self.continuation
        self.continuation = nil
        if continuation == nil { pendingResult = permission }
        lock.unlock()
        session.cancel()
        continuation?.resume(returning: permission)
    }
}
