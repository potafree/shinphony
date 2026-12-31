/// One running probe attempt. `start()` begins it, `onSignal` reports
/// observations, and `cancel()` releases every underlying object; a
/// session is used once and then discarded.
public protocol LocalNetworkProbeSession: AnyObject, Sendable {
    var onSignal: (@Sendable (ProbeSignal) -> Void)? { get set }
    func start()
    func cancel()
}

public typealias LocalNetworkProbeSessionFactory = @Sendable () -> any LocalNetworkProbeSession
