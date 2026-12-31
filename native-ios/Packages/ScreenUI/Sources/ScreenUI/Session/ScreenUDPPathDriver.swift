import Foundation
import ShinphonyRemoteScreen

/// Why video went back to the SSH stream after UDP had carried it (#939, spec §3.5 / §5.1).
public enum ScreenUDPFallbackReason: String, Sendable, Equatable {
    /// No authenticated datagram for `max(600 ms, 4 × SSH RTT)` (firewall dropped UDP mid-session).
    case timeout
    /// More than 20 % of frames lost after FEC/NACK over 3 s while SSH stayed healthy (UDP policing).
    case lossThreshold
    /// The network path changed and the re-probe on the new route got no answer in 250 ms.
    case pathChange
    /// The host moved video back itself (`0x91`).
    case hostDeactivated
    /// The UDP socket failed (`ENETDOWN`, `EADDRNOTAVAIL`, …).
    case socketError
}

/// Which path carries the video of a connected Remote Screen session (OD-7: shown only in the status sheet).
public enum ScreenTransportMode: Sendable, Equatable {
    /// Video on the SSH stream; UDP was never tried, skipped by the pre-flight, or the probe got no answer.
    case sshOnly
    /// Video still on SSH while three paced probes look for the direct path.
    case probingUDP
    /// Video on the direct UDP path; `rttMs` is the probe round trip.
    case udpActive(rttMs: Int)
    /// The network path changed while UDP was active: a fresh socket re-probes the new route (video on SSH meanwhile
    /// only if the old socket goes silent).
    case roamingReprobe
    /// UDP stopped working mid-session; video is back on SSH, a re-probe may follow after a cooldown.
    case fallbackSSH(reason: ScreenUDPFallbackReason)

    /// Video currently arrives over UDP.
    public var isUDPActive: Bool {
        if case .udpActive = self { return true }
        return false
    }
}

/// Why the client did not even try UDP for this session (L1-7: zero datagrams in every case).
public enum ScreenUDPSkipReason: String, Sendable, Equatable {
    case userDisabled
    case proxyJump
    case noPeerAddress
    case loopback
    case unusableOffer
}

/// The pre-flight answer for one dialed session (`ShinConnectSSH.ScreenUDPPreFlight`, decided where the SSH
/// session is known): the exact peer the SSH socket is connected to, or why UDP must not be tried.
public struct ScreenUDPRoute: Sendable, Equatable {
    public var peer: ScreenUDPEndpoint?
    public var skipReason: ScreenUDPSkipReason?

    public init(peer: ScreenUDPEndpoint) {
        self.peer = peer
        self.skipReason = nil
    }

    /// The SSH peer as 4 (IPv4) or 16 (IPv6) address bytes; the port comes from the host's `UdpOffer`.
    public init(peerAddress: [UInt8], scopeID: UInt32 = 0) {
        self.init(peer: ScreenUDPEndpoint(address: peerAddress, port: 0, scopeID: scopeID))
    }

    public init(skip reason: ScreenUDPSkipReason) {
        self.peer = nil
        self.skipReason = reason
    }

    /// No pre-flight was run (1.3.1 dialers, tests): UDP is never tried.
    public static let unavailable = ScreenUDPRoute(skip: .noPeerAddress)
}

/// Timings and thresholds of the UDP ↔ SSH state machine (spec §3.5, §5.1, §5.2).
public struct ScreenUDPPolicy: Sendable, Equatable {
    /// When each `PROBE_REQ` of one round leaves, from the start of the round.
    public var probeOffsetsMs: [Int] = [0, 80, 160]
    /// A `PROBE_ACK` later than this ends the round.
    public var probeBudgetMs = 250
    /// UDP silence (no authenticated datagram) that triggers the fallback: `max(silenceMs, 4 × SSH RTT)`.
    public var silenceMs = 600
    /// Post-FEC frame loss above this fraction …
    public var lossThreshold = 0.20
    /// … over this window, while the SSH round trip stays under `healthySSHRttMs`, triggers the fallback.
    public var lossWindowMs = 3_000
    public var healthySSHRttMs = 250
    /// Waits before each re-probe after a fallback (at most `cooldownsMs.count` re-probes).
    public var cooldownsMs = [15_000, 30_000, 60_000]
    /// How long the cutover slot holds an early UDP frame for its SSH predecessor, and how many frames it holds.
    public var cutoverHoldMs = 40
    public var cutoverSlotFrames = 2
    /// `TcpMediaFeedback` period while SSH carries the video.
    public var tcpFeedbackIntervalMs = 250
    /// Driver tick (probe pacing, expiry, NACKs, 20 Hz feedback).
    public var tickMs = 10

    public init() {}

    public static let standard = ScreenUDPPolicy()
}

/// The SSH-side controls the driver needs from `ScreenHostClientSession` (a seam for tests).
public protocol ScreenUDPControlChannel: AnyObject {
    var lastDecodedFrameSeq: UInt32 { get }
    func receiveUDPFrame(_ frame: ScreenUDPCompletedFrame)
    func sendUDPActivate(sessionId: UInt64, generation: UInt16, probeNonce: UInt64, pathToken: UInt32)
    func sendUDPDeactivate(sessionId: UInt64, lastDecodedFrameSeq: UInt32, reason: ScreenUDPDeactivateReason)
    func sendTCPMediaFeedback(lastDecodedFrameSeq: UInt32, ackedVideoBytes: UInt64, receivedKbps: UInt32,
                              owdGradientUs: Int32)
}

extension ScreenHostClientSession: ScreenUDPControlChannel {}

/// Injection points for `ScreenUDPPathDriver`: real sockets and the system clock by default, a fake transport and
/// a manual clock in tests.
public struct ScreenUDPEnvironment: @unchecked Sendable {
    /// Monotonic microseconds.
    public var nowUs: @Sendable () -> Int64
    /// The probe nonce source (random in the app).
    public var makeNonce: @Sendable () -> UInt64
    /// Opens the datagram transport; nil = a real `ScreenUDPSocket` delivering on the driver's queue.
    public var makeTransport: ScreenUDPMediaClient.TransportFactory?
    /// Runs the driver tick on a timer (off in tests, which call `tickForTesting()`).
    public var runsTimer: Bool
    /// The queue the driver and its socket run on (nil = a fresh serial queue per session).
    public var queue: DispatchQueue?

    public init(
        nowUs: @escaping @Sendable () -> Int64 = { Int64(DispatchTime.now().uptimeNanoseconds / 1_000) },
        makeNonce: @escaping @Sendable () -> UInt64 = { UInt64.random(in: 1...UInt64.max) },
        makeTransport: ScreenUDPMediaClient.TransportFactory? = nil,
        runsTimer: Bool = true,
        queue: DispatchQueue? = nil
    ) {
        self.queue = queue
        self.nowUs = nowUs
        self.makeNonce = makeNonce
        self.makeTransport = makeTransport
        self.runsTimer = runsTimer
    }

    public static let system = ScreenUDPEnvironment()
}

/// Counters a test or the bench sheet can read (`ScreenUDPPathDriver.snapshot()`).
public struct ScreenUDPDriverSnapshot: Sendable, Equatable {
    public var mode: ScreenTransportMode = .sshOnly
    public var generation: UInt16 = 0
    public var socketsOpened = 0
    public var probesSent = 0
    public var activations = 0
    public var deactivationsSent = 0
    public var fallbacks = 0
    public var reprobes = 0
    public var tcpFeedbacksSent = 0
    public var udpFramesForwarded = 0
    public var cutoverHolds = 0
    public var cutoverGiveUps = 0
    public var keysHeld = false
    public var lastSkip: ScreenUDPSkipReason?
    public var lastActivationProbeNonce: UInt64 = 0
}

/// Moves a datagram socket that can be closed and reopened under one `ScreenUDPMediaClient`, so the keys survive a
/// fallback (re-probe after the cooldown) and a roam rebinds a fresh socket on the new route.
private final class ScreenRebindableUDPTransport: ScreenUDPTransport {
    private let endpoint: ScreenUDPEndpoint
    private let deliver: ([[UInt8]]) -> Void
    private let factory: ScreenUDPMediaClient.TransportFactory
    private let onOpen: () -> Void
    private var inner: ScreenUDPTransport?

    init(
        endpoint: ScreenUDPEndpoint,
        deliver: @escaping ([[UInt8]]) -> Void,
        factory: @escaping ScreenUDPMediaClient.TransportFactory,
        onOpen: @escaping () -> Void
    ) throws {
        self.endpoint = endpoint
        self.deliver = deliver
        self.factory = factory
        self.onOpen = onOpen
        try open()
    }

    var isOpen: Bool { inner != nil }

    func open() throws {
        guard inner == nil else { return }
        inner = try factory(endpoint, deliver)
        onOpen()
    }

    /// A fresh socket (new ephemeral port, the route the system picks now).
    func rebind() throws {
        inner?.close()
        inner = nil
        try open()
    }

    func suspend() {
        inner?.close()
        inner = nil
    }

    @discardableResult
    func send(_ datagram: [UInt8]) -> Bool {
        inner?.send(datagram) ?? false
    }

    func close() {
        suspend()
    }
}

/// Drives one session's UDP media fast path on top of the SSH stream (#939 PR-A3, spec §5.1–§5.2):
/// `sshOnly → probingUDP → udpActive → fallbackSSH` plus `roamingReprobe`. Video always starts on SSH (frame 1 is
/// never delayed); UDP takes over only after a validated `PROBE_ACK` and `UdpActivate`. Every switch is silent
/// (OD-7): the last picture stays up and only the status sheet tells.
///
/// Thread model: everything after `init` runs on `queue` (the UDP socket delivers there too). Public methods are
/// safe from any thread and hop onto it.
public final class ScreenUDPPathDriver: @unchecked Sendable {
    public let policy: ScreenUDPPolicy
    public let route: ScreenUDPRoute
    private let queue: DispatchQueue
    private let env: ScreenUDPEnvironment
    private let onModeChange: @Sendable (ScreenTransportMode) -> Void
    private let tcpBytesIn: @Sendable () -> Int

    // Everything below is confined to `queue`.
    private weak var channel: ScreenUDPControlChannel?
    private var client: ScreenUDPMediaClient?
    private var socket: ScreenRebindableUDPTransport?
    private var sessionId: UInt64 = 0
    private var stats = ScreenUDPDriverSnapshot()
    private var mode: ScreenTransportMode = .sshOnly { didSet { if mode != oldValue { publishMode() } } }
    private var userEnabled: Bool
    private var paused = false
    private var desktopActive = true
    private var closed = false
    private var hostSpeaksUDP = false
    private var sshRttMs = 0

    /// One probe round (initial, cooldown re-probe or roam).
    private struct ProbeRound {
        var startUs: Int64
        var sent = 0
        var nonces: [UInt64] = []
        /// What a round without an answer falls back to.
        var isRoam: Bool
        var isReprobe: Bool
    }
    private var round: ProbeRound?
    private var lastUDPRxUs: Int64 = 0
    private var lastReceivedDatagrams: UInt64 = 0
    private var activatedAtUs: Int64 = 0
    private var cooldownIndex = 0
    private var reprobeAtUs: Int64?

    /// Cutover slot (spec §5.2): from `UdpActivate` until the first UDP frame decodes.
    private var cutoverOpen = false
    private var cutoverDecodedBase: UInt64 = 0
    private var cutoverHoldSinceUs: Int64?

    /// Post-FEC loss buckets `(endUs, decoded, lost)` covering `lossWindowMs`.
    private var lossBuckets: [(Int64, UInt64, UInt64)] = []
    private var lossBucketStartUs: Int64 = 0
    private var lossDecodedBase: UInt64 = 0
    private var lossLostBase: UInt64 = 0

    private var nextTcpFeedbackUs: Int64 = 0
    private var lastTcpFeedbackBytes = 0
    private var timer: DispatchSourceTimer?

    public init(
        route: ScreenUDPRoute,
        userEnabled: Bool,
        policy: ScreenUDPPolicy = .standard,
        environment: ScreenUDPEnvironment = .system,
        queue: DispatchQueue? = nil,
        tcpBytesIn: @escaping @Sendable () -> Int = { 0 },
        onModeChange: @escaping @Sendable (ScreenTransportMode) -> Void
    ) {
        self.route = route
        self.userEnabled = userEnabled
        self.policy = policy
        self.env = environment
        self.queue = queue ?? environment.queue ?? DispatchQueue(label: "shinphony.screen.udp", qos: .userInteractive)
        self.tcpBytesIn = tcpBytesIn
        self.onModeChange = onModeChange
    }

    deinit {
        timer?.cancel()
        client?.close()
    }

    /// The SSH stream this driver activates and deactivates UDP on.
    public func attach(_ channel: ScreenUDPControlChannel) {
        queue.async { [self] in
            self.channel = channel
            rearmTimer()
        }
    }

    // MARK: Events in (any thread)

    /// `UdpOffer (0x90)` from the host: pre-flight, then probe. The secret goes straight into the client's keys.
    public func handleOffer(_ offer: ScreenUDPOffer) {
        queue.async { [self] in self.offerOnQueue(offer) }
    }

    /// `UdpDeactivate (0x91)`: the host moved video back to SSH.
    public func handleHostDeactivate(lastDecodedFrameSeq: UInt32) {
        queue.async { [self] in
            defer { rearmTimer() }
            guard client != nil, mode.isUDPActive || mode == .roamingReprobe else { return }
            fallBack(.hostDeactivated, notifyHost: false)
        }
    }

    /// A frame decoded (either path): an early UDP frame held in the cutover slot may follow it now.
    public func noteFrameDecoded(frameSeq: UInt32) {
        guard frameSeq != 0 else { return }
        queue.async { [self] in self.frameDecodedOnQueue(frameSeq) }
    }

    /// The SSH Ping/Pong round trip (ms).
    public func setSSHRtt(_ ms: Int) {
        queue.async { [self] in
            sshRttMs = max(0, ms)
        }
    }

    public func setDesktopActive(_ active: Bool) {
        queue.async { [self] in desktopActive = active }
    }

    /// U24 "UDP Acceleration". Off while UDP carries video: `UdpDeactivate(user_ssh_only)` and SSH at once.
    public func setUserEnabled(_ enabled: Bool) {
        queue.async { [self] in
            defer { rearmTimer() }
            guard userEnabled != enabled else { return }
            userEnabled = enabled
            guard !enabled else { return }
            if client != nil {
                if mode.isUDPActive || mode == .roamingReprobe { sendDeactivate(.userSSHOnly) }
                wipe()
            }
            stats.lastSkip = .userDisabled
            mode = .sshOnly
        }
    }

    /// The network path changed (Wi-Fi ↔ cellular, new gateway): re-probe on a fresh socket (spec §5.2 case A).
    public func handlePathChange() {
        queue.async { [self] in
            self.pathChangedOnQueue()
            rearmTimer()
        }
    }

    /// `Pause (0x23)`: the socket closes and the keys are zeroed at once.
    public func pause() {
        queue.async { [self] in
            paused = true
            wipe()
            mode = .sshOnly
            stopTimer()
        }
    }

    /// `Resume (0x24)`: video restarts on SSH; UDP waits for the host's fresh `UdpOffer`.
    public func resume() {
        queue.async { [self] in
            paused = false
            mode = .sshOnly
            if hostSpeaksUDP { startTimerIfNeeded() }
            rearmTimer()
        }
    }

    /// Teardown: socket closed, keys zeroed, timer stopped.
    public func close() {
        queue.async { [self] in
            closed = true
            wipe()
            stopTimer()
            channel = nil
        }
    }

    // MARK: Testing seams

    /// Runs one tick now (tests drive the driver with a manual clock and `runsTimer: false`).
    public func tickForTesting() { queue.sync { tick() } }

    /// When the driver next wants to run (monotonic µs), or nil when nothing is due (tests step virtual time here).
    public func nextDeadlineUsForTesting() -> Int64? {
        queue.sync { nextDeadlineUs() }
    }

    /// Waits until every event queued so far has run.
    public func flush() { queue.sync {} }

    public func snapshot() -> ScreenUDPDriverSnapshot {
        queue.sync {
            var copy = stats
            copy.mode = mode
            copy.keysHeld = client.map { !$0.isClosed } ?? false
            copy.generation = client?.media.generation ?? stats.generation
            return copy
        }
    }

    /// The reference tracker of the live UDP session (tests read its counters).
    public func withMediaForTesting<T>(_ body: (ScreenUDPMediaSession?) -> T) -> T {
        queue.sync { body(client?.media) }
    }

    // MARK: On the queue

    private func publishMode() {
        let current = mode
        onModeChange(current)
    }

    /// The earliest moment the driver has real work, or nil when it can sleep until an event arrives:
    /// the next probe / probe timeout, the 10 ms UDP health tick, the cooldown re-probe, the next 0x2A.
    private func nextDeadlineUs() -> Int64? {
        guard !closed else { return nil }
        let now = env.nowUs()
        var due: Int64?
        func lower(_ candidate: Int64) { due = min(due ?? candidate, candidate) }
        if let round, client != nil {
            if round.sent < policy.probeOffsetsMs.count {
                lower(round.startUs + Int64(policy.probeOffsetsMs[round.sent]) * 1_000)
            }
            lower(round.startUs + Int64(policy.probeBudgetMs) * 1_000 + 1)
        }
        if client != nil, mode.isUDPActive || mode == .roamingReprobe {
            lower(now + Int64(policy.tickMs) * 1_000)
        }
        if case .fallbackSSH = mode, let reprobeAtUs { lower(reprobeAtUs) }
        if let feedbackDue = tcpFeedbackDueUs() { lower(feedbackDue) }
        return due
    }

    private var timerArmedForUs: Int64?

    /// Arms the one-shot timer for the next deadline (or disarms it). Real-time work (probe pacing, UDP health)
    /// keeps a 2 ms leeway; sleeps for the 0x2A period and cooldown re-probes may drift by 10 % (≤ 1 s).
    private func rearmTimer() {
        guard let timer else { return }
        guard let due = nextDeadlineUs() else {
            if timerArmedForUs != nil { timer.schedule(deadline: .distantFuture, repeating: .never) }
            timerArmedForUs = nil
            return
        }
        guard timerArmedForUs != due else { return }
        timerArmedForUs = due
        let delayUs = max(0, due - env.nowUs())
        let realtime = round != nil || mode.isUDPActive || mode == .roamingReprobe
        let leewayUs = realtime ? 2_000 : min(1_000_000, max(2_000, delayUs / 10))
        timer.schedule(deadline: .now() + .microseconds(Int(delayUs)), repeating: .never,
                       leeway: .microseconds(Int(leewayUs)))
    }

    private func offerOnQueue(_ offer: ScreenUDPOffer) {
        guard !closed else { return }
        hostSpeaksUDP = true
        tcpFeedbackPhase = .first
        nextTcpFeedbackUs = 0
        defer { rearmTimer() }
        // A fresh offer replaces whatever path came before (new keys, generation 1).
        wipe()
        cooldownIndex = 0
        reprobeAtUs = nil
        if !paused { startTimerIfNeeded() }
        guard !paused else { return }
        if let skip = preflightSkip() {
            stats.lastSkip = skip
            mode = .sshOnly
            return
        }
        guard let peer = route.peer else { return }
        let factory = env.makeTransport ?? { [queue] endpoint, deliver in
            try ScreenUDPSocket(remote: endpoint, queue: queue, onDatagrams: deliver)
        }
        var opened: ScreenRebindableUDPTransport?
        let made = ScreenUDPMediaClient(
            offer: offer,
            peer: peer,
            nowUs: env.nowUs,
            makeTransport: { [weak self] endpoint, deliver in
                let box = try ScreenRebindableUDPTransport(
                    endpoint: endpoint,
                    deliver: { [weak self] batch in
                        deliver(batch)
                        self?.afterDatagrams()
                    },
                    factory: factory,
                    onOpen: { [weak self] in self?.stats.socketsOpened += 1 }
                )
                opened = box
                return box
            },
            onFrames: { [weak self] frames in self?.forwardFrames(frames) }
        )
        guard let made else {
            stats.lastSkip = .unusableOffer
            mode = .sshOnly
            return
        }
        sessionId = offer.sessionId
        do {
            try made.start()
        } catch {
            made.close()
            mode = .sshOnly
            return
        }
        client = made
        socket = opened
        stats.lastSkip = nil
        beginRound(isRoam: false, isReprobe: false)
    }

    private func preflightSkip() -> ScreenUDPSkipReason? {
        if !userEnabled { return .userDisabled }
        if let reason = route.skipReason { return reason }
        if route.peer == nil { return .noPeerAddress }
        return nil
    }

    private func beginRound(isRoam: Bool, isReprobe: Bool) {
        round = ProbeRound(startUs: env.nowUs(), isRoam: isRoam, isReprobe: isReprobe)
        mode = isRoam ? .roamingReprobe : .probingUDP
        tick()
    }

    private func pathChangedOnQueue() {
        guard !closed, !paused, userEnabled, let client, let socket else { return }
        switch mode {
        case .udpActive, .roamingReprobe, .probingUDP:
            let wasActive = mode.isUDPActive || mode == .roamingReprobe
            client.media.generation &+= 1
            do {
                try socket.rebind()
            } catch {
                if wasActive { fallBack(.socketError, notifyHost: true) } else { wipe(); mode = .sshOnly }
                return
            }
            stats.reprobes += 1
            beginRound(isRoam: wasActive, isReprobe: !wasActive && (round?.isReprobe ?? false))
        case .fallbackSSH:
            // A new network may let UDP through again: re-probe now instead of waiting for the cooldown.
            client.media.generation &+= 1
            reprobeAtUs = nil
            startReprobe()
        case .sshOnly:
            break
        }
    }

    private func startReprobe() {
        guard let client, let socket else { return }
        do {
            if socket.isOpen { try socket.rebind() } else { try socket.open() }
        } catch {
            _ = client
            scheduleNextReprobeOrWipe(reason: .socketError)
            return
        }
        stats.reprobes += 1
        beginRound(isRoam: false, isReprobe: true)
    }

    /// After every datagram batch the client handled.
    private func afterDatagrams() {
        defer { rearmTimer() }
        guard let client, !client.isClosed else { return }
        let now = env.nowUs()
        // Only authenticated datagrams count: forged ones neither keep a dead path alive nor force a fallback.
        let received = client.media.receivedDatagrams
        guard received != lastReceivedDatagrams else { return }
        lastReceivedDatagrams = received
        lastUDPRxUs = now
        if var current = round, let ack = client.probeAck, current.nonces.contains(ack.probeNonce) {
            let elapsedMs = Int((now - current.startUs) / 1_000)
            guard elapsedMs <= policy.probeBudgetMs else { return }
            current.nonces.removeAll()
            round = nil
            activate(ack: ack, now: now)
        }
        if cutoverOpen { serviceCutover(now: now) }
    }

    private func activate(ack: ScreenUDPProbeAck, now: Int64) {
        guard let client, let channel else { return }
        let rtt = max(1, Int((now - Int64(bitPattern: ack.clientMonoUs)) / 1_000))
        // UDP frame N must follow the last frame SSH decoded (no keyframe for the handoff).
        let last = channel.lastDecodedFrameSeq
        if last != 0 { client.seedDecoded(frameSeq: last) }
        channel.sendUDPActivate(sessionId: sessionId, generation: client.media.generation, probeNonce: ack.probeNonce,
                                pathToken: ack.pathToken)
        stats.activations += 1
        stats.lastActivationProbeNonce = ack.probeNonce
        activatedAtUs = now
        lastUDPRxUs = now
        cooldownIndex = 0
        reprobeAtUs = nil
        cutoverOpen = true
        cutoverDecodedBase = client.media.tracker.decoded
        cutoverHoldSinceUs = nil
        resetLossWindow(now: now)
        mode = .udpActive(rttMs: rtt)
    }

    private func forwardFrames(_ frames: [ScreenUDPCompletedFrame]) {
        guard let channel, mode.isUDPActive || mode == .roamingReprobe else { return }
        for frame in frames {
            channel.receiveUDPFrame(frame)
            stats.udpFramesForwarded += 1
        }
    }

    private func frameDecodedOnQueue(_ seq: UInt32) {
        defer { rearmTimer() }
        // Video bytes moving again wake a suppressed 0x2A.
        if tcpFeedbackPhase == .idle, tcpBytesIn() != lastTcpFeedbackBytes {
            tcpFeedbackPhase = .active
            nextTcpFeedbackUs = env.nowUs()
        }
        guard let client, cutoverOpen else { return }
        let tracker = client.media.tracker
        // Only move forward: a UDP frame reported late must not rewind the chain.
        guard Int32(bitPattern: seq &- tracker.lastDecoded) > 0 else { return }
        client.seedDecoded(frameSeq: seq)
        client.tick(sshRttMs: sshRttMs)
        serviceCutover(now: env.nowUs())
    }

    /// The 2-frame cutover slot: an early UDP frame waits ≤ `cutoverHoldMs` for its SSH predecessor; past that (or
    /// with more than `cutoverSlotFrames` waiting) the chain is given up and the tracker asks for a keyframe.
    private func serviceCutover(now: Int64) {
        guard let client, cutoverOpen else { return }
        let media = client.media
        let tracker = media.tracker
        if tracker.decoded > cutoverDecodedBase {
            cutoverOpen = false
            cutoverHoldSinceUs = nil
            return
        }
        let waiting = media.lastComplete != 0 && Int32(bitPattern: media.lastComplete &- tracker.lastDecoded) > 1
        guard waiting else { return }
        if cutoverHoldSinceUs == nil {
            cutoverHoldSinceUs = now
            stats.cutoverHolds += 1
        }
        let held = Int(media.lastComplete &- tracker.lastDecoded) - 1
        let expired = now - (cutoverHoldSinceUs ?? now) > Int64(policy.cutoverHoldMs) * 1_000
        if expired || held > policy.cutoverSlotFrames {
            tracker.markLost(tracker.lastDecoded &+ 1)
            stats.cutoverGiveUps += 1
            cutoverOpen = false
            cutoverHoldSinceUs = nil
            client.tick(sshRttMs: sshRttMs)
        }
    }

    private func tick() {
        guard !closed else { return }
        let now = env.nowUs()
        if let current = round, let client {
            var updated = current
            let elapsedUs = now - current.startUs
            while updated.sent < policy.probeOffsetsMs.count,
                  elapsedUs >= Int64(policy.probeOffsetsMs[updated.sent]) * 1_000 {
                let nonce = env.makeNonce()
                updated.nonces.append(nonce)
                updated.sent += 1
                if client.sendProbe(nonce: nonce) { stats.probesSent += 1 }
            }
            round = updated
            if elapsedUs > Int64(policy.probeBudgetMs) * 1_000 {
                round = nil
                probeRoundTimedOut(updated)
            }
        }
        if let client, mode.isUDPActive || mode == .roamingReprobe {
            client.tick(sshRttMs: sshRttMs)
            if cutoverOpen { serviceCutover(now: now) }
            if mode.isUDPActive { checkHealth(now: now) }
        }
        if case .fallbackSSH = mode, let due = reprobeAtUs, now >= due {
            reprobeAtUs = nil
            startReprobe()
        }
        sendTCPFeedbackIfDue(now: now)
        rearmTimer()
    }

    private func probeRoundTimedOut(_ finished: ProbeRound) {
        if finished.isRoam {
            fallBack(.pathChange, notifyHost: true)
        } else if finished.isReprobe, case .probingUDP = mode {
            socket?.suspend()
            mode = .fallbackSSH(reason: lastFallbackReason)
            scheduleNextReprobeOrWipe(reason: lastFallbackReason)
        } else {
            // First probe unanswered: UDP is blocked here. Socket closed, keys zeroed, SSH as if nothing happened.
            wipe()
            mode = .sshOnly
        }
    }

    private var lastFallbackReason: ScreenUDPFallbackReason = .timeout

    private func checkHealth(now: Int64) {
        guard !paused, desktopActive else {
            // Paused or locked hosts send nothing on purpose; silence is not a failure.
            lastUDPRxUs = now
            return
        }
        let silenceUs = Int64(max(policy.silenceMs, 4 * sshRttMs)) * 1_000
        if now - lastUDPRxUs >= silenceUs {
            fallBack(.timeout, notifyHost: true)
            return
        }
        if lossExceeded(now: now) {
            fallBack(.lossThreshold, notifyHost: true)
        }
    }

    private func resetLossWindow(now: Int64) {
        lossBuckets.removeAll()
        lossBucketStartUs = now
        lossDecodedBase = client?.media.tracker.decoded ?? 0
        lossLostBase = client?.media.lostFrames ?? 0
    }

    /// True when the last `lossWindowMs` lost more than `lossThreshold` of the frames after FEC/NACK while SSH is
    /// healthy (spec §3.5 rule 2). 2–8 % raw loss stays on UDP: FEC repairs it.
    private func lossExceeded(now: Int64) -> Bool {
        guard let media = client?.media else { return false }
        let bucketUs: Int64 = 250_000
        if now - lossBucketStartUs >= bucketUs {
            let decoded = media.tracker.decoded
            let lost = media.lostFrames
            lossBuckets.append((now, decoded &- lossDecodedBase, lost &- lossLostBase))
            lossDecodedBase = decoded
            lossLostBase = lost
            lossBucketStartUs = now
            let windowUs = Int64(policy.lossWindowMs) * 1_000
            lossBuckets.removeAll { now - $0.0 >= windowUs }
        }
        guard now - activatedAtUs >= Int64(policy.lossWindowMs) * 1_000,
              sshRttMs > 0, sshRttMs < policy.healthySSHRttMs else { return false }
        let neededBuckets = policy.lossWindowMs / 250 - 1
        guard lossBuckets.count >= neededBuckets else { return false }
        let decoded = lossBuckets.reduce(UInt64(0)) { $0 + $1.1 }
        let lost = lossBuckets.reduce(UInt64(0)) { $0 + $1.2 }
        let total = decoded + lost
        guard total >= 10 else { return false }
        // Every bucket of the window must be lossy ("continuously over 3 s").
        let continuous = lossBuckets.allSatisfy { bucket in
            let sum = bucket.1 + bucket.2
            return sum == 0 || Double(bucket.2) / Double(sum) > policy.lossThreshold
        }
        return continuous && Double(lost) / Double(total) > policy.lossThreshold
    }

    /// `udpActive → fallbackSSH`: socket closed, `UdpDeactivate` with the last decoded frame, the picture stays.
    private func fallBack(_ reason: ScreenUDPFallbackReason, notifyHost: Bool) {
        if notifyHost {
            let wire: ScreenUDPDeactivateReason = switch reason {
            case .timeout, .socketError, .hostDeactivated: .timeout
            case .lossThreshold: .lossThreshold
            case .pathChange: .pathChange
            }
            sendDeactivate(wire)
        }
        round = nil
        cutoverOpen = false
        socket?.suspend()
        stats.fallbacks += 1
        lastFallbackReason = reason
        mode = .fallbackSSH(reason: reason)
        nextTcpFeedbackUs = env.nowUs()
        tcpFeedbackPhase = .first
        scheduleNextReprobeOrWipe(reason: reason)
    }

    private func scheduleNextReprobeOrWipe(reason: ScreenUDPFallbackReason) {
        guard cooldownIndex < policy.cooldownsMs.count else {
            // Budget spent: nothing left to try on this offer, so the keys go.
            wipe()
            return
        }
        reprobeAtUs = env.nowUs() + Int64(policy.cooldownsMs[cooldownIndex]) * 1_000
        cooldownIndex += 1
    }

    private func sendDeactivate(_ reason: ScreenUDPDeactivateReason) {
        guard let channel else { return }
        channel.sendUDPDeactivate(sessionId: sessionId, lastDecodedFrameSeq: channel.lastDecodedFrameSeq,
                                  reason: reason)
        stats.deactivationsSent += 1
    }

    /// `0x2A` state: `active` polls every 250 ms; `idle` sends nothing until video bytes move again.
    private enum TCPFeedbackPhase { case first, active, idle }
    private var tcpFeedbackPhase = TCPFeedbackPhase.first

    private var tcpFeedbackAllowed: Bool { hostSpeaksUDP && !paused && !mode.isUDPActive && channel != nil }

    /// When the next `0x2A` is due; nil while suppressed (static screen: 0 Hz, nothing to wake for).
    private func tcpFeedbackDueUs() -> Int64? {
        guard tcpFeedbackAllowed, tcpFeedbackPhase != .idle else { return nil }
        return nextTcpFeedbackUs
    }

    /// App-level in-flight feedback while SSH carries the video (spec §5.1 `0x2A`): once on `UdpOffer`, every
    /// 250 ms while bytes arrive, one caught-up trailing `0x2A` when they stop, then none. The host only needs
    /// the first one to learn the client speaks UDP (`clientKnowsUdp_`, shinphony-hook `session.h:149`).
    private func sendTCPFeedbackIfDue(now: Int64) {
        guard tcpFeedbackAllowed, let channel else { return }
        let bytes = tcpBytesIn()
        if tcpFeedbackPhase == .idle {
            guard bytes != lastTcpFeedbackBytes else { return }
            tcpFeedbackPhase = .active
            nextTcpFeedbackUs = now
        }
        guard now >= nextTcpFeedbackUs else { return }
        let intervalUs = Int64(policy.tcpFeedbackIntervalMs) * 1_000
        let delta = max(0, bytes - lastTcpFeedbackBytes)
        let wasFirst = tcpFeedbackPhase == .first
        lastTcpFeedbackBytes = bytes
        let kbps = UInt32(clamping: Int64(delta) * 8 * 1_000 / max(1, intervalUs))
        channel.sendTCPMediaFeedback(lastDecodedFrameSeq: channel.lastDecodedFrameSeq,
                                     ackedVideoBytes: UInt64(max(0, bytes)), receivedKbps: kbps, owdGradientUs: 0)
        stats.tcpFeedbacksSent += 1
        nextTcpFeedbackUs = now + intervalUs
        // delta == 0 after a busy period was the caught-up trailing 0x2A; a static screen stays silent from here.
        tcpFeedbackPhase = delta > 0 || wasFirst ? .active : .idle
    }

    /// Closes the socket and zeroes the keys.
    private func wipe() {
        round = nil
        cutoverOpen = false
        reprobeAtUs = nil
        if let client {
            stats.generation = client.media.generation
            client.close()
        }
        client = nil
        socket = nil
        lastReceivedDatagrams = 0
    }

    private func startTimerIfNeeded() {
        guard env.runsTimer, timer == nil, !closed else { return }
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.setEventHandler { [weak self] in
            self?.timerArmedForUs = nil
            self?.tick()
        }
        source.schedule(deadline: .distantFuture, repeating: .never)
        source.resume()
        timer = source
        rearmTimer()
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
        timerArmedForUs = nil
    }
}
