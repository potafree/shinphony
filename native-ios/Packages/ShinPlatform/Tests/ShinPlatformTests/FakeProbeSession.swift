import Foundation
import ShinPlatform

final class FakeProbeSession: LocalNetworkProbeSession, @unchecked Sendable {
    private let lock = NSLock()
    private var storedHandler: (@Sendable (ProbeSignal) -> Void)?
    private var storedStartCount = 0
    private var storedCancelCount = 0
    private let signalsOnStart: [ProbeSignal]

    init(signalsOnStart: [ProbeSignal] = []) {
        self.signalsOnStart = signalsOnStart
    }

    var onSignal: (@Sendable (ProbeSignal) -> Void)? {
        get { lock.withLock { storedHandler } }
        set { lock.withLock { storedHandler = newValue } }
    }

    var startCount: Int { lock.withLock { storedStartCount } }
    var cancelCount: Int { lock.withLock { storedCancelCount } }

    func start() {
        let handler: (@Sendable (ProbeSignal) -> Void)?
        lock.lock()
        storedStartCount += 1
        handler = storedHandler
        lock.unlock()
        for signal in signalsOnStart { handler?(signal) }
    }

    func cancel() {
        lock.lock()
        storedCancelCount += 1
        lock.unlock()
    }

    func emit(_ signal: ProbeSignal) {
        lock.withLock { storedHandler }?(signal)
    }
}

final class FakeProbeFactory: @unchecked Sendable {
    private let lock = NSLock()
    private var storedSessions: [FakeProbeSession] = []
    private let signalsOnStart: [ProbeSignal]

    init(signalsOnStart: [ProbeSignal] = []) {
        self.signalsOnStart = signalsOnStart
    }

    var sessions: [FakeProbeSession] { lock.withLock { storedSessions } }
    var makeCount: Int { lock.withLock { storedSessions.count } }

    func makeSession() -> any LocalNetworkProbeSession {
        let session = FakeProbeSession(signalsOnStart: signalsOnStart)
        lock.withLock { storedSessions.append(session) }
        return session
    }
}
