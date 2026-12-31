import Foundation
#if canImport(Network)
import Network

func probeSignal(forWaitingError error: NWError) -> ProbeSignal {
    switch error {
    case .dns(let code):
        return .waiting(errorCode: code)
    default:
        return .waitingOther
    }
}

/// Real probe: an `NWBrowser` for the declared Bonjour service plus an
/// `NWListener` advertising the same type on a peer-to-peer-capable
/// interface, which is what makes iOS show the Local Network prompt.
final class NWLocalNetworkProbeSession: LocalNetworkProbeSession, @unchecked Sendable {
    private let lock = NSLock()
    private var storedOnSignal: (@Sendable (ProbeSignal) -> Void)?

    var onSignal: (@Sendable (ProbeSignal) -> Void)? {
        get { lock.withLock { storedOnSignal } }
        set { lock.withLock { storedOnSignal = newValue } }
    }
    private var cancelled = false
    private var browser: NWBrowser?
    private var listener: NWListener?

    func start() {
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true

        var listener: NWListener?
        do {
            let created = try NWListener(using: parameters, on: .any)
            created.service = NWListener.Service(name: "Shinphony", type: LocalNetworkProber.bonjourServiceType)
            created.newConnectionHandler = { connection in connection.cancel() }
            listener = created
        } catch {
            listener = nil
        }

        let browser = NWBrowser(
            for: .bonjour(type: LocalNetworkProber.bonjourServiceType, domain: nil),
            using: parameters
        )
        browser.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.emit(.ready)
            case .waiting(let error):
                self.emit(probeSignal(forWaitingError: error))
            case .failed:
                self.emit(.failed)
            default:
                break
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            self?.emit(.resultsFound(count: results.count))
        }

        lock.lock()
        self.browser = browser
        self.listener = listener
        let alreadyCancelled = cancelled
        lock.unlock()
        guard !alreadyCancelled else {
            browser.cancel()
            listener?.cancel()
            return
        }
        listener?.start(queue: .main)
        browser.start(queue: .main)
    }

    func cancel() {
        lock.lock()
        guard !cancelled else {
            lock.unlock()
            return
        }
        cancelled = true
        let browser = self.browser
        let listener = self.listener
        self.browser = nil
        self.listener = nil
        lock.unlock()
        browser?.cancel()
        listener?.cancel()
    }

    private func emit(_ signal: ProbeSignal) {
        lock.withLock { storedOnSignal }?(signal)
    }

}
#else
final class NWLocalNetworkProbeSession: LocalNetworkProbeSession, @unchecked Sendable {
    var onSignal: (@Sendable (ProbeSignal) -> Void)?
    func start() { onSignal?(.failed) }
    func cancel() {}
}
#endif
