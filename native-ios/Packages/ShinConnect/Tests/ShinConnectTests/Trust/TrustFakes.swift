import Foundation
import ShinConnect
import ShinConnectTesting
import ShinKit
import ShinKitTesting
import ShinStore

actor NotedPrompt: HostKeyTrustPrompt {
    private let answer: HostKeyDecision
    private let during: (@Sendable (HostKeyQuestion) async -> Void)?
    private(set) var questions: [HostKeyQuestion] = []
    private(set) var notes: [KnownHostsNote] = []

    init(_ answer: HostKeyDecision, during: (@Sendable (HostKeyQuestion) async -> Void)? = nil) {
        self.answer = answer
        self.during = during
    }

    func decide(_ question: HostKeyQuestion, note: KnownHostsNote) async -> HostKeyDecision {
        questions.append(question)
        notes.append(note)
        await during?(question)
        return answer
    }
}

final class PausingUserWaitClock: UserWaitClock, @unchecked Sendable {
    let clock: ManualClock
    private let lock = NSLock()
    private var paused: Duration = .zero
    private var depth = 0
    private var count = 0

    init(clock: ManualClock) {
        self.clock = clock
    }

    var isWaitingForUser: Bool { lock.withLock { depth > 0 } }
    var userWaits: Int { lock.withLock { count } }

    func run<T: Sendable>(within limit: Duration, _ body: @escaping @Sendable () async throws -> T) async throws -> T {
        let start = clock.uptime
        let pausedBefore = lock.withLock { paused }
        let value = try await body()
        let used = clock.uptime - start - (lock.withLock { paused } - pausedBefore)
        if used > limit { throw DeadlineExceeded(limit: limit) }
        return value
    }

    func userWait<T: Sendable>(_ prompt: @Sendable () async throws -> T) async rethrows -> T {
        let start = clock.uptime
        lock.withLock {
            depth += 1
            count += 1
        }
        defer {
            let waited = clock.uptime - start
            lock.withLock {
                paused += waited
                depth -= 1
            }
        }
        return try await prompt()
    }
}

struct InertHopSession: HopSession {
    let hop: Hop
    func authenticate(_ hop: Hop, with secret: HopSecret) async throws {}
    func openShell(_ request: ShellRequest) async throws -> any ByteChannel { throw failure }
    func exec(_ command: String, pty: ShellRequest?) async throws -> any ByteChannel { throw failure }
    func openTCPStream(host: String, port: Int) async throws -> any ByteChannel { throw failure }
    func openSFTPStream() async throws -> any ByteChannel { throw failure }
    func close() async {}
    private var failure: ConnectFailure { ConnectFailure(hop: hop.scope, stage: .channel, cause: .channelRefused) }
}

actor DialLog {
    private(set) var dials: [HopScope] = []
    private var drops: [HopScope: Int]

    init(dropAfterVerify: [HopScope: Int]) {
        drops = dropAfterVerify
    }

    func dial(_ scope: HopScope) -> Bool {
        dials.append(scope)
        let left = drops[scope, default: 0]
        guard left > 0 else { return false }
        drops[scope] = left - 1
        return true
    }
}

struct DroppingDialer: HopDialer {
    let log: DialLog

    static func key(_ scope: HopScope) -> PresentedHostKey {
        switch scope {
        case .target: PresentedHostKey(algorithm: "ssh-ed25519", fingerprint: "SHA256:target-key")
        case .jump(let index): PresentedHostKey(algorithm: "ssh-ed25519", fingerprint: "SHA256:jump-\(index)-key")
        }
    }

    func handshake(
        _ hop: Hop, via previous: (any HopSession)?, hostKeyAlgorithms: [String],
        verify: @escaping @Sendable (PresentedHostKey) async -> Bool
    ) async throws -> any HopSession {
        let drop = await log.dial(hop.scope)
        guard await verify(Self.key(hop.scope)) else {
            throw ConnectFailure(hop: hop.scope, stage: .session, cause: .kexFailed)
        }
        if drop { throw ConnectFailure(hop: hop.scope, stage: .session, cause: .closed) }
        return InertHopSession(hop: hop)
    }
}

enum TrustFixture {
    static let storedName = DefaultsKeys.knownHosts.storedName

    static func records(_ values: [String: DefaultsValue] = [:]) async -> (StoredKnownHosts, InMemoryDefaultsBackend) {
        let backend = InMemoryDefaultsBackend(values: values)
        let store = DefaultsStore(backend: backend)
        let receipt = await store.migrationRead().receipt
        return (StoredKnownHosts(store: store, receipt: receipt), backend)
    }

    static func book(_ records: StoredKnownHosts) async -> KnownHostBook? {
        guard case .readable(let book) = await records.load() else { return nil }
        return book
    }

    static let target = Hop(scope: .target, host: "target.example", port: 2222, username: "example",
                            credential: .password(credentialID: "target"))
    static let jump = Hop(scope: .jump(index: 0), host: "jump.example", port: 22, username: "alex",
                          credential: .password(credentialID: "jump"))

    static func secrets() -> ScriptedHopSecrets {
        ScriptedHopSecrets(lookups: [
            .password(credentialID: "target"): .ready(.password("example-target")),
            .password(credentialID: "jump"): .ready(.password("example-jump")),
            .jumpHostLogin: .ready(.password("unused")),
            .storedKey(keyID: "k"): .ready(.deviceKey(keyID: "k"))
        ])
    }
}
