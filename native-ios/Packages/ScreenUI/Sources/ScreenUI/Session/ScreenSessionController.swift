import CoreGraphics
import Foundation
import ShinKit
import ShinL10n
import ShinModels
import ShinphonyRemoteScreen

/// Sub-stages while opening a remote screen session.
public enum ScreenConnectStage: String, Sendable, Equatable {
    case dialing
    case welcome
    case firstFrame

    public var stallMessage: String {
        switch self {
        case .dialing: L10n.Screen.stallDialing
        case .welcome: L10n.Screen.stallWelcome
        case .firstFrame: L10n.Screen.stallFrame
        }
    }

    public var progressDescription: String {
        switch self {
        case .dialing: L10n.Screen.progressDialing
        case .welcome: L10n.Screen.progressWelcome
        case .firstFrame: L10n.Screen.progressFrame
        }
    }
}

/// Categorized failure reasons for a remote screen session.
public enum ScreenFailureReason: String, Sendable, Equatable {
    case transportError
    case disconnected
    case stalled
}

/// User-facing failure details for a failed remote screen session.
public struct ScreenFailure: Sendable, Equatable {
    public let reason: ScreenFailureReason
    public let message: String
    /// The host setup gap behind this failure, when the phone can fix it (inline setup card instead of Reconnect).
    public let setup: ScreenSetupRequirement?

    public init(reason: ScreenFailureReason, message: String, setup: ScreenSetupRequirement? = nil) {
        self.reason = reason
        self.message = message
        self.setup = setup
    }
}

/// Remote computer desktop lock / secure prompt state (Engine C `0x8E`).
public enum ScreenDesktopState: String, Sendable, Equatable {
    case active
    case locked
    case secure
}

/// High-level lifecycle state of `ScreenSessionController`.
public enum ScreenSessionState: Sendable, Equatable {
    case connecting(stage: ScreenConnectStage)
    case connected
    case reconnecting(attempt: Int, stage: ScreenConnectStage)
    case paused
    case failed(ScreenFailure)
    case closed
}

/// Automatic reconnect after a transient link loss (EOF, half-open socket, stalled resume). A host Bye is
/// never retried. `backoff[i]` is the wait before retry `i + 1`.
public struct ScreenAutoReconnectPolicy: Sendable, Equatable {
    public var maxAttempts: Int
    public var backoff: [Duration]

    public init(maxAttempts: Int, backoff: [Duration]) {
        self.maxAttempts = max(0, maxAttempts)
        self.backoff = backoff
    }

    /// Two retries, after 0.5 s and 1.5 s.
    public static let standard = ScreenAutoReconnectPolicy(maxAttempts: 2, backoff: [.milliseconds(500), .milliseconds(1500)])
    public static let disabled = ScreenAutoReconnectPolicy(maxAttempts: 0, backoff: [])

    public func delay(beforeRetry retry: Int) -> Duration {
        guard !backoff.isEmpty else { return .zero }
        return backoff[min(max(0, retry - 1), backoff.count - 1)]
    }
}

/// Bidirectional byte stream (e.g. an SSH local/direct-tcpip channel) carrying Engine C frames.
public protocol ScreenByteTransport: AnyObject, Sendable {
    func start(
        onReceive: @escaping @Sendable (Data) -> Void,
        onClose: @escaping @Sendable (String?) -> Void
    )
    func send(_ data: Data)
    func close()
}

/// Dialed transport and Engine C handshake parameters for one session attempt.
public struct ScreenDialEndpoint: Sendable {
    public let transport: any ScreenByteTransport
    public let token: String
    public let helloSent: Bool
    public let maxWidth: Int
    public let maxHeight: Int
    /// The UDP pre-flight for this session (#939): the SSH socket's peer, or why UDP must not be tried.
    public let udpRoute: ScreenUDPRoute

    public init(
        transport: any ScreenByteTransport,
        token: String,
        helloSent: Bool = false,
        maxWidth: Int = 0,
        maxHeight: Int = 0,
        udpRoute: ScreenUDPRoute = .unavailable
    ) {
        self.transport = transport
        self.token = token
        self.helloSent = helloSent
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
        self.udpRoute = udpRoute
    }
}

/// Subscription token returned by `ScreenSessionController.addObserver`.
public final class ScreenObservationToken: @unchecked Sendable {
    private let lock = NSLock()
    private let cancelClosure: @Sendable () -> Void
    private var cancelled = false

    init(_ cancelClosure: @escaping @Sendable () -> Void) {
        self.cancelClosure = cancelClosure
    }

    public func cancel() {
        let shouldCancel = lock.withLock { () -> Bool in
            if cancelled { return false }
            cancelled = true
            return true
        }
        if shouldCancel {
            cancelClosure()
        }
    }

    deinit {
        cancel()
    }
}

/// Default `AppClock` backed by `ContinuousClock` when tests do not inject a `ManualClock`.
private struct SystemContinuousAppClock: AppClock {
    private let origin = ContinuousClock.now

    var uptime: Duration {
        origin.duration(to: ContinuousClock.now)
    }

    var wallTime: Date {
        Date()
    }

    func sleep(for duration: Duration) async throws {
        try await Task.sleep(for: duration)
    }
}

/// Nonisolated thread-safe holder for active tasks, transport, and Engine C client so `deinit` tears down cleanly.
private final class ScreenActiveAttemptResources: @unchecked Sendable {
    private let lock = NSLock()
    private var dialTask: Task<Void, Never>?
    private var stallTask: Task<Void, Never>?
    private var activeAttemptID: UInt64 = 0
    private var transport: (any ScreenByteTransport)?
    private var client: ScreenHostClientSession?
    private var delegateProxy: ScreenClientDelegateProxy?
    private var udpDriver: ScreenUDPPathDriver?

    func replaceDialTask(_ task: Task<Void, Never>?) {
        let old: Task<Void, Never>? = lock.withLock {
            let previous = dialTask
            dialTask = task
            return previous
        }
        old?.cancel()
    }

    func replaceStallTask(_ task: Task<Void, Never>?) {
        let old: Task<Void, Never>? = lock.withLock {
            let previous = stallTask
            stallTask = task
            return previous
        }
        old?.cancel()
    }

    func cancelStallTask() {
        replaceStallTask(nil)
    }

    func installSession(
        attemptID: UInt64,
        transport newTransport: any ScreenByteTransport,
        client newClient: ScreenHostClientSession,
        delegateProxy newProxy: ScreenClientDelegateProxy,
        udpDriver newDriver: ScreenUDPPathDriver
    ) {
        let (oldTransport, oldClient, oldDriver): ((any ScreenByteTransport)?, ScreenHostClientSession?, ScreenUDPPathDriver?) = lock.withLock {
            let prevT = transport
            let prevC = client
            let prevD = udpDriver
            activeAttemptID = attemptID
            transport = newTransport
            client = newClient
            delegateProxy = newProxy
            udpDriver = newDriver
            return (prevT, prevC, prevD)
        }
        oldDriver?.close()
        oldClient?.delegate = nil
        oldClient?.close()
        oldTransport?.close()
    }

    func feedInput(_ data: Data, attemptID: UInt64) {
        let target: ScreenHostClientSession? = lock.withLock {
            activeAttemptID == attemptID ? client : nil
        }
        target?.input(data)
    }

    func closeInput(attemptID: UInt64) {
        let target: ScreenHostClientSession? = lock.withLock {
            activeAttemptID == attemptID ? client : nil
        }
        target?.inputClosed()
    }

    var currentClient: ScreenHostClientSession? {
        lock.withLock { client }
    }

    var currentTransport: (any ScreenByteTransport)? {
        lock.withLock { transport }
    }

    var currentUDPDriver: ScreenUDPPathDriver? {
        lock.withLock { udpDriver }
    }

    func tearDownAttempt() {
        let (dTask, sTask, activeTransport, activeClient, proxy, driver) = lock.withLock {
            let d = dialTask; dialTask = nil
            let s = stallTask; stallTask = nil
            let t = transport; transport = nil
            let c = client; client = nil
            let p = delegateProxy; delegateProxy = nil
            let u = udpDriver; udpDriver = nil
            return (d, s, t, c, p, u)
        }
        _ = proxy
        driver?.close()
        dTask?.cancel()
        sTask?.cancel()
        activeClient?.delegate = nil
        activeClient?.close()
        activeTransport?.close()
    }
}

/// Lock-protected traffic counters (`bytesIn` / `bytesOut`) updated directly on the transport and decode
/// threads, plus a benchmark tally of traffic-counter updates that still bounce through the main queue (`#855` P1-1).
final class ScreenTrafficCounters: @unchecked Sendable {
    private let lock = NSLock()
    private var inBytes = 0
    private var outBytes = 0
    private var mainThreadDispatchCount = 0
    private var frameArrivalCount = 0

    var bytesIn: Int { lock.withLock { inBytes } }
    var bytesOut: Int { lock.withLock { outBytes } }
    var mainThreadDispatchCountValue: Int { lock.withLock { mainThreadDispatchCount } }
    var frameArrivals: Int { lock.withLock { frameArrivalCount } }

    func addIn(_ count: Int) { lock.withLock { inBytes &+= count } }
    func addOut(_ count: Int) { lock.withLock { outBytes &+= count } }
    func noteMainThreadDispatch() { lock.withLock { mainThreadDispatchCount += 1 } }
    func noteFrameArrival() { lock.withLock { frameArrivalCount += 1 } }
}

/// Separate delegate object (never `delegate = self`) forwarding `ScreenHostClientSession` events in strict FIFO order
/// onto `MainActor` while pairing decoded `CVPixelBuffer` and backdrop buffers atomically on the decode queue.
private final class ScreenClientDelegateProxy: ScreenHostClientDelegate, @unchecked Sendable {
    let attemptID: UInt64
    private let transport: any ScreenByteTransport
    private let traffic: ScreenTrafficCounters
    private weak var controller: ScreenSessionController?
    /// The UDP fast path of this attempt (#939); offers, host deactivations and decoded frame numbers go to it.
    let udpDriver: ScreenUDPPathDriver

    // Latest-value mailbox (`#855` P0-3): at most one main-queue wakeup is scheduled per channel, and a newer
    // frame/cursor simply overwrites the slot (releasing the stale CVPixelBuffer back to VideoToolbox).
    private let mailboxLock = NSLock()
    private var pendingFrame: (frame: ScreenPixelFrame, backdrop: ScreenPixelFrame?)?
    private var pendingCursor: (x: Int, y: Int, visible: Bool)?
    private var frameWakeupScheduled = false
    private var cursorWakeupScheduled = false
    private var coalescedFrameCount = 0

    init(
        attemptID: UInt64,
        transport: any ScreenByteTransport,
        controller: ScreenSessionController,
        traffic: ScreenTrafficCounters,
        udpDriver: ScreenUDPPathDriver
    ) {
        self.attemptID = attemptID
        self.transport = transport
        self.controller = controller
        self.traffic = traffic
        self.udpDriver = udpDriver
    }

    private func hop(_ action: @escaping @MainActor (ScreenSessionController) -> Void) {
        let id = attemptID
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let controller = self.controller, controller.isCurrentAttempt(id) else { return }
                action(controller)
            }
        }
    }

    func screenHostClient(_ client: ScreenHostClientSession, output data: Data) {
        transport.send(data)
        traffic.addOut(data.count)
    }

    private func enqueueFrame(_ frame: ScreenPixelFrame, backdrop: ScreenPixelFrame?) {
        let shouldSchedule: Bool = mailboxLock.withLock {
            if pendingFrame != nil { coalescedFrameCount += 1 }
            pendingFrame = (frame, backdrop)
            if frameWakeupScheduled { return false }
            frameWakeupScheduled = true
            return true
        }
        guard shouldSchedule else { return }
        let id = attemptID
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let pending = self.mailboxLock.withLock { () -> (frame: ScreenPixelFrame, backdrop: ScreenPixelFrame?)? in
                    self.frameWakeupScheduled = false
                    let value = self.pendingFrame
                    self.pendingFrame = nil
                    return value
                }
                guard let controller = self.controller, controller.isCurrentAttempt(id), let pending else { return }
                controller.handleClientFrame(pending.frame, backdrop: pending.backdrop)
            }
        }
    }

    private func enqueueCursor(x: Int, y: Int, visible: Bool) {
        let shouldSchedule: Bool = mailboxLock.withLock {
            pendingCursor = (x, y, visible)
            if cursorWakeupScheduled { return false }
            cursorWakeupScheduled = true
            return true
        }
        guard shouldSchedule else { return }
        let id = attemptID
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let pending = self.mailboxLock.withLock { () -> (x: Int, y: Int, visible: Bool)? in
                    self.cursorWakeupScheduled = false
                    let value = self.pendingCursor
                    self.pendingCursor = nil
                    return value
                }
                guard let controller = self.controller, controller.isCurrentAttempt(id), let pending else { return }
                controller.handleClientCursorPosition(x: pending.x, y: pending.y, visible: pending.visible)
            }
        }
    }

    func screenHostClient(_ client: ScreenHostClientSession, status: String, message: String?) {
        let cause = status == "disconnected" ? client.disconnectCause : nil
        hop { $0.handleClientStatus(status: status, message: message, cause: cause) }
    }

    func screenHostClient(_ client: ScreenHostClientSession, stage: String) {
        hop { $0.handleClientStage(stage) }
    }

    func screenHostClient(_ client: ScreenHostClientSession, resizedTo width: Int, height: Int) {
        hop { $0.handleClientResized(width: width, height: height) }
    }

    func screenHostClient(_ client: ScreenHostClientSession, regionX x: Int, y: Int, width: Int, height: Int) {
        let backdrop = client.copyBackdropBuffer().map { ScreenPixelFrame(pixelBuffer: $0) }
        hop { $0.handleClientRegion(x: x, y: y, width: width, height: height, backdrop: backdrop) }
    }

    func screenHostClient(_ client: ScreenHostClientSession, frameAtMicros: Int64) {
        guard let buffer = client.copyPixelBuffer() else { return }
        let frame = ScreenPixelFrame(pixelBuffer: buffer, timestampMicros: frameAtMicros)
        let backdrop = client.copyBackdropBuffer().map {
            ScreenPixelFrame(pixelBuffer: $0, timestampMicros: frameAtMicros)
        }
        traffic.noteFrameArrival()
        // The cutover slot (spec §5.2): an early UDP frame may follow the SSH frame that just decoded.
        udpDriver.noteFrameDecoded(frameSeq: client.lastDecodedFrameSeq)
        enqueueFrame(frame, backdrop: backdrop)
    }

    func screenHostClient(_ client: ScreenHostClientSession, cursorX x: Int, y: Int, visible: Bool) {
        enqueueCursor(x: x, y: y, visible: visible)
    }

    func screenHostClient(
        _ client: ScreenHostClientSession,
        cursorImage png: Data,
        hotX: Int,
        hotY: Int,
        width: Int,
        height: Int
    ) {
        let shape = ScreenCursorShape(pngData: png, hotX: hotX, hotY: hotY, width: width, height: height)
        hop { $0.handleClientCursorShape(shape) }
    }

    func screenHostClient(
        _ client: ScreenHostClientSession,
        caretX x: Int,
        y: Int,
        width: Int,
        height: Int,
        source: Int
    ) {
        let caret = (width > 0 && height > 0)
            ? ScreenCaretState(rect: CGRect(x: x, y: y, width: width, height: height), source: source)
            : nil
        hop { $0.handleClientCaret(caret) }
    }

    func screenHostClient(_ client: ScreenHostClientSession, desktop state: String) {
        let mapped: ScreenDesktopState = switch state {
        case "active": .active
        case "locked": .locked
        default: .secure
        }
        udpDriver.setDesktopActive(mapped == .active)
        hop { $0.handleClientDesktop(mapped) }
    }

    func screenHostClient(_ client: ScreenHostClientSession, inputBlocked: Bool) {
        hop { $0.handleClientInputBlocked(inputBlocked) }
    }

    func screenHostClient(_ client: ScreenHostClientSession, stats: ScreenHostStats) {
        hop { $0.handleClientStats(stats) }
    }

    func screenHostClient(_ client: ScreenHostClientSession, timing: ScreenHostTiming) {
        if timing.rttMillis > 0 { udpDriver.setSSHRtt(timing.rttMillis) }
        hop { $0.handleClientTiming(timing) }
    }

    func screenHostClient(_ client: ScreenHostClientSession, udpOffer: ScreenUDPOffer) {
        udpDriver.handleOffer(udpOffer)
    }

    func screenHostClient(_ client: ScreenHostClientSession, udpDeactivatedBy reason: UInt8, lastDecodedFrameSeq: UInt32) {
        udpDriver.handleHostDeactivate(lastDecodedFrameSeq: lastDecodedFrameSeq)
    }

    func screenHostClient(_ client: ScreenHostClientSession, clipboard text: String) {
        hop { $0.handleClientClipboard(text) }
    }

    func screenHostClient(_ client: ScreenHostClientSession, probe argb: UInt32, atMicros: Int64) {}
}

/// Main-actor session controller bridging `ShinphonyRemoteScreen.ScreenHostClientSession`, `NWPathMonitor` quality
/// adaptation, stall deadlines, lifecycle pause/resume, and video frame delivery.
@MainActor
public final class ScreenSessionController {
    public typealias Dialer = @Sendable () async throws -> ScreenDialEndpoint

    public let serverName: String
    public private(set) var hostPlatform: String?

    public func updateHostPlatform(_ uname: String?) {
        guard hostPlatform != uname else { return }
        hostPlatform = uname
        notifyObservers()
    }
    /// `hostPlatform` classified; drives platform-accurate copy (a Linux host is never told about the Mac).
    public var platform: ScreenHostPlatform { ScreenHostPlatform(uname: hostPlatform) }
    public let connectDeadline: Duration
    /// After `resume()`, the host must send something (a frame, a Pong) within this time or the link is
    /// treated as lost and reconnected.
    public let resumeDeadline: Duration
    public let autoReconnect: ScreenAutoReconnectPolicy

    private let clock: any AppClock
    private nonisolated let networkMonitor: any ScreenNetworkMonitoring
    private let udpEnvironment: ScreenUDPEnvironment
    private let udpPolicy: ScreenUDPPolicy
    private let dialer: Dialer
    private nonisolated let resources = ScreenActiveAttemptResources()
    nonisolated let traffic = ScreenTrafficCounters()

    private var currentAttemptID: UInt64 = 0
    private var reconnectAttemptCount = 0
    private var isMonitoringNetwork = false
    private var currentConnectStage: ScreenConnectStage = .dialing
    private var hasReceivedFirstFrame = false
    /// A session reached `.connected` since the user last asked to connect: only then is a lost link worth an
    /// automatic reconnect (a first connect that fails shows its error instead).
    private var hasEstablishedSession = false
    /// Automatic retries spent since the last attempt that showed a picture.
    private var autoRetriesUsed = 0
    /// The link dropped while paused (backgrounded): reconnect when the viewer comes back, not in the background.
    private var reconnectOnResume = false

    private var lastLifecyclePhase: LifecyclePhase = .active
    private var isViewerVisible = true
    private var lastPointerX = 0
    private var lastPointerY = 0
    private var heldButtons = 0

    private var nextObserverID: UInt64 = 0
    private var observers: [UInt64: @MainActor () -> Void] = [:]

    /// Dedicated high-frequency channels (P0-1 / P0-3), kept off the general `notifyObservers()` path so
    /// decoded frames and cursor moves never trigger Auto Layout or a toolbar reconfigure storm.
    public var onVideoFrame: (@MainActor (ScreenPixelFrame, ScreenPixelFrame?) -> Void)?
    public var onCursorMoved: (@MainActor () -> Void)?

    /// Benchmark seam (`#855`) — number of decoded frames delivered into the high-frequency channel.
    public private(set) var frameDeliveryCount = 0
    /// Benchmark seam (`#855`) — main-thread microseconds spent delivering decoded frames.
    public private(set) var frameHandlingMicros = 0
    /// Benchmark seam (`#855` P1-1) — count of traffic-counter updates bounced through the main queue.
    public var mainThreadTrafficDispatchCount: Int { traffic.mainThreadDispatchCountValue }
    /// Benchmark seam (`#855` P0-3) — decoded frames handed to the mailbox (pre-coalescing), safe off the main actor.
    public nonisolated var decodedFrameArrivals: Int { traffic.frameArrivals }

    public private(set) var state: ScreenSessionState = .closed
    /// Which path carries the video (#939). Shown only in the status sheet: switching paths never changes `state`,
    /// never clears the picture and never shows a banner (OD-7).
    public private(set) var transportMode: ScreenTransportMode = .sshOnly
    /// U24 per-server "UDP Acceleration" (default on). Off: UDP is never probed; turning it off while UDP carries
    /// video sends `UdpDeactivate(user_ssh_only)` and goes back to SSH at once.
    public private(set) var udpAccelerationEnabled = true
    /// The current attempt is an automatic retry of a session that showed a picture (not the user's Reconnect).
    public private(set) var isAutomaticRetry = false
    public private(set) var frameSize: CGSize = .zero
    public private(set) var currentFrame: ScreenPixelFrame?
    public private(set) var backdropFrame: ScreenPixelFrame?
    public private(set) var activeRegion: CGRect?
    public private(set) var cursor = ScreenCursorState()
    public private(set) var caret: ScreenCaretState?
    public private(set) var desktopState: ScreenDesktopState = .active
    public private(set) var isInputBlocked = false
    public private(set) var latestTiming: ScreenHostTiming?
    public private(set) var latestHostStats: ScreenHostStats?
    public private(set) var latestRemoteClipboard: String?
    public private(set) var lastRequestedRegion: CGRect?
    public private(set) var qualityChoice: ScreenQualityChoice = .auto
    public var onRemoteClipboard: (@MainActor (String) -> Void)?

    public private(set) var qualityPreset: ScreenQualityPreset = .auto
    public private(set) var resolutionPreset: ScreenResolutionPreset = .auto
    public private(set) var maxMbps: Int?
    public private(set) var networkPath: ScreenNetworkPath
    public private(set) var appliedQualityLimits: ScreenQualityLimits?
    public private(set) var maxScreenSidePixels: Int

    public var bytesIn: Int { traffic.bytesIn }
    public var bytesOut: Int { traffic.bytesOut }
    public private(set) var framesDecoded = 0

    public init(
        serverName: String,
        hostPlatform: String? = "Darwin",
        maxScreenSidePixels: Int = 1704,
        connectDeadline: Duration = .seconds(30),
        resumeDeadline: Duration = .seconds(5),
        autoReconnect: ScreenAutoReconnectPolicy = .standard,
        clock: (any AppClock)? = nil,
        networkMonitor: any ScreenNetworkMonitoring = NWPathScreenNetworkMonitor(),
        udpEnvironment: ScreenUDPEnvironment = .system,
        udpPolicy: ScreenUDPPolicy = .standard,
        dialer: @escaping Dialer
    ) {
        self.udpEnvironment = udpEnvironment
        self.udpPolicy = udpPolicy
        self.serverName = serverName
        self.hostPlatform = hostPlatform
        self.maxScreenSidePixels = max(1, maxScreenSidePixels)
        self.connectDeadline = connectDeadline
        self.resumeDeadline = resumeDeadline
        self.autoReconnect = autoReconnect
        self.clock = clock ?? SystemContinuousAppClock()
        self.networkMonitor = networkMonitor
        self.networkPath = networkMonitor.currentPath
        self.dialer = dialer
    }

    deinit {
        resources.tearDownAttempt()
        networkMonitor.stop()
    }

    public func addObserver(_ handler: @escaping @MainActor () -> Void) -> ScreenObservationToken {
        nextObserverID &+= 1
        let id = nextObserverID
        observers[id] = handler
        return ScreenObservationToken { [weak self] in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    _ = self?.observers.removeValue(forKey: id)
                }
            } else {
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        _ = self?.observers.removeValue(forKey: id)
                    }
                }
            }
        }
    }

    public func connect() {
        isAutomaticRetry = false
        reconnectAttemptCount = 0
        resetAutoReconnect()
        startAttempt(isReconnect: false)
    }

    public func reconnect() {
        isAutomaticRetry = false
        reconnectAttemptCount += 1
        resetAutoReconnect()
        startAttempt(isReconnect: true)
    }

    public func pause() {
        guard state == .connected else { return }
        releaseHeldButtonsIfNeeded()
        resources.cancelStallTask()
        resources.currentUDPDriver?.pause()
        resources.currentClient?.pause()
        state = .paused
        notifyObservers()
    }

    public func resume() {
        guard state == .paused else { return }
        if reconnectOnResume {
            reconnectOnResume = false
            scheduleAutoReconnect()
            return
        }
        resources.currentUDPDriver?.resume()
        resources.currentClient?.resume()
        state = .connected
        if !hasReceivedFirstFrame {
            if desktopState == .active {
                armStallDeadline(for: currentAttemptID)
            }
        } else {
            // After a long lock or a Wi-Fi → cellular switch the SSH socket can be half-open: no FIN ever
            // arrives and the last picture stays frozen. The host answers Resume (and our Pings) at once, so
            // silence for `resumeDeadline` means the link is gone.
            armResumeWatchdog(for: currentAttemptID)
        }
        notifyObservers()
    }

    public func close() {
        currentAttemptID &+= 1
        resources.tearDownAttempt()
        if isMonitoringNetwork {
            isMonitoringNetwork = false
            networkMonitor.stop()
        }
        heldButtons = 0
        lastRequestedRegion = nil
        transportMode = .sshOnly
        resetAutoReconnect()
        guard state != .closed else { return }
        state = .closed
        notifyObservers()
    }

    public func applyLifecyclePhase(_ phase: LifecyclePhase, isVisible: Bool = true) {
        lastLifecyclePhase = phase
        isViewerVisible = isVisible
        if !isVisible || phase == .background {
            if state == .connected {
                pause()
            }
        } else if isVisible && phase == .active {
            if state == .paused {
                resume()
            }
        }
    }

    public func setQuality(
        preset: ScreenQualityPreset,
        resolution: ScreenResolutionPreset? = nil,
        maxMbps: Int? = nil
    ) {
        qualityPreset = preset
        if let resolution {
            resolutionPreset = resolution
        }
        self.maxMbps = maxMbps
        syncQualityLimitsIfConnected(force: false)
        notifyObservers()
    }

    public func setQualityChoice(_ choice: ScreenQualityChoice) {
        qualityChoice = choice
        switch choice {
        case .auto:
            setQuality(preset: .auto, resolution: .auto, maxMbps: nil)
        case .sharp:
            setQuality(preset: .best, resolution: .native, maxMbps: nil)
        case .balanced:
            setQuality(preset: .best, resolution: .p1080, maxMbps: 6)
        case .dataSaver:
            setQuality(preset: .dataSaver, resolution: .p720, maxMbps: nil)
        }
    }

    public func setMaxScreenSidePixels(_ pixels: Int) {
        let clamped = max(1, pixels)
        guard clamped != maxScreenSidePixels else { return }
        maxScreenSidePixels = clamped
        syncQualityLimitsIfConnected(force: false)
    }

    /// U24 "UDP Acceleration" for this computer. Applied at once; turning it back on takes effect with the host's
    /// next `UdpOffer` (the keys of the previous one are gone).
    public func setUDPAccelerationEnabled(_ enabled: Bool) {
        guard udpAccelerationEnabled != enabled else { return }
        udpAccelerationEnabled = enabled
        resources.currentUDPDriver?.setUserEnabled(enabled)
        if !enabled, transportMode != .sshOnly {
            transportMode = .sshOnly
        }
        notifyObservers()
    }

    /// The SSH round trip the host last reported (ms), 0 before the first report.
    public var sshRttMs: Int { latestTiming?.rttMillis ?? 0 }

    /// Benchmark / test seam: the UDP path driver of the live attempt.
    public var udpDriverForTesting: ScreenUDPPathDriver? { resources.currentUDPDriver }

    public func requestRegion(_ region: CGRect?) {
        guard state == .connected || state == .paused else { return }
        let normalized: CGRect?
        if let region, region.width > 0, region.height > 0 {
            normalized = CGRect(
                x: region.origin.x.rounded(),
                y: region.origin.y.rounded(),
                width: region.size.width.rounded(),
                height: region.size.height.rounded()
            )
        } else {
            normalized = nil
        }
        guard normalized != lastRequestedRegion else { return }
        lastRequestedRegion = normalized
        if let normalized {
            resources.currentClient?.requestRegion(
                x: Int(normalized.origin.x),
                y: Int(normalized.origin.y),
                width: Int(normalized.size.width),
                height: Int(normalized.size.height)
            )
        } else {
            resources.currentClient?.requestRegion(x: 0, y: 0, width: 0, height: 0)
        }
    }

    public func sendPointer(x: Int, y: Int, buttons: Int) {
        guard state == .connected, desktopState == .active else { return }
        lastPointerX = x
        lastPointerY = y
        heldButtons = buttons
        resources.currentClient?.pointer(x: x, y: y, buttons: buttons)
    }

    public func sendScroll(x: Int, y: Int, dx: Int, dy: Int) {
        guard state == .connected, desktopState == .active else { return }
        resources.currentClient?.scroll(x: x, y: y, dx: dx, dy: dy)
    }

    public func sendKey(keysym: UInt32, down: Bool) {
        guard state == .connected, desktopState == .active else { return }
        resources.currentClient?.key(keysym, down: down)
    }

    public func sendText(_ text: String) {
        guard state == .connected, desktopState == .active, !text.isEmpty else { return }
        resources.currentClient?.sendText(text)
    }

    public func sendClipboard(_ text: String) {
        guard state == .connected else { return }
        resources.currentClient?.sendClipboard(text)
    }

    public func setCaretWatch(_ on: Bool) {
        guard state == .connected || state == .paused else { return }
        resources.currentClient?.setCaretWatch(on)
        if !on {
            caret = nil
        }
    }

    public func snapshotPNG() -> Data? {
        resources.currentClient?.snapshotPNG()
    }

    public func presentSyntheticFrame(
        _ frame: ScreenPixelFrame,
        backdrop: ScreenPixelFrame? = nil,
        region: CGRect? = nil,
        cursor: ScreenCursorState? = nil
    ) {
        hasReceivedFirstFrame = true
        resources.cancelStallTask()
        if frameSize == .zero && region == nil {
            frameSize = CGSize(width: frame.width, height: frame.height)
        } else if frameSize == .zero, let backdrop {
            frameSize = CGSize(width: backdrop.width, height: backdrop.height)
        }
        let previousRegion = activeRegion
        let previousFrameSize = frameSize
        currentFrame = frame
        backdropFrame = backdrop
        activeRegion = region
        if let cursor {
            self.cursor = cursor
        }
        framesDecoded += 1
        frameDeliveryCount += 1
        onVideoFrame?(frame, backdropFrame)
        onCursorMoved?()
        if frameSize != previousFrameSize || activeRegion != previousRegion {
            notifyObservers()
        }
    }

    /// MARK: - Internal Attempt & Callback Handling

    func isCurrentAttempt(_ id: UInt64) -> Bool {
        currentAttemptID == id && state != .closed
    }

    private func startAttempt(isReconnect: Bool, after delay: Duration = .zero) {
        resources.tearDownAttempt()
        currentAttemptID &+= 1
        let attemptID = currentAttemptID

        startNetworkMonitoringIfNeeded()

        currentConnectStage = .dialing
        hasReceivedFirstFrame = false
        desktopState = .active
        isInputBlocked = false
        activeRegion = nil
        backdropFrame = nil
        lastRequestedRegion = nil
        caret = nil
        appliedQualityLimits = nil
        heldButtons = 0
        transportMode = .sshOnly

        if isReconnect {
            state = .reconnecting(attempt: reconnectAttemptCount, stage: .dialing)
        } else {
            state = .connecting(stage: .dialing)
        }
        notifyObservers()

        armStallDeadline(for: attemptID)

        let dialFn = dialer
        let delayClock = clock
        let task = Task { [weak self] in
            do {
                if delay > .zero {
                    try await delayClock.sleep(for: delay)
                }
                let endpoint = try await dialFn()
                await MainActor.run {
                    guard let self, self.isCurrentAttempt(attemptID) else {
                        endpoint.transport.close()
                        return
                    }
                    self.attachEndpoint(endpoint, attemptID: attemptID)
                }
            } catch is CancellationError {
                return
            } catch {
                let description = error.localizedDescription.isEmpty
                    ? L10n.Screen.couldNotConnect(self?.serverName ?? L10n.Screen.computer)
                    : error.localizedDescription
                let setup = (error as? ScreenHostHandoffError)?.setup
                await MainActor.run {
                    guard let self, self.isCurrentAttempt(attemptID) else { return }
                    self.attemptEnded(reason: .transportError, message: description, retryable: setup == nil, setup: setup)
                }
            }
        }
        resources.replaceDialTask(task)
    }

    private func attachEndpoint(_ endpoint: ScreenDialEndpoint, attemptID: UInt64) {
        let client = ScreenHostClientSession(
            token: endpoint.token,
            maxWidth: endpoint.maxWidth,
            maxHeight: endpoint.maxHeight,
            helloSent: endpoint.helloSent
        )
        let traffic = self.traffic
        let driver = ScreenUDPPathDriver(
            route: endpoint.udpRoute,
            userEnabled: udpAccelerationEnabled,
            policy: udpPolicy,
            environment: udpEnvironment,
            tcpBytesIn: { traffic.bytesIn },
            onModeChange: { [weak self] mode in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, self.isCurrentAttempt(attemptID) else { return }
                        self.handleTransportMode(mode)
                    }
                }
            }
        )
        driver.attach(client)
        transportMode = .sshOnly
        let proxy = ScreenClientDelegateProxy(
            attemptID: attemptID,
            transport: endpoint.transport,
            controller: self,
            traffic: traffic,
            udpDriver: driver
        )
        client.delegate = proxy
        let attemptResources = resources
        attemptResources.installSession(
            attemptID: attemptID,
            transport: endpoint.transport,
            client: client,
            delegateProxy: proxy,
            udpDriver: driver
        )

        endpoint.transport.start(
            onReceive: { [weak self] data in
                guard !data.isEmpty else { return }
                attemptResources.feedInput(data, attemptID: attemptID)
                self?.traffic.addIn(data.count)
            },
            onClose: { _ in
                attemptResources.closeInput(attemptID: attemptID)
            }
        )
        client.start()
    }

    private func armStallDeadline(for attemptID: UInt64) {
        let limit = connectDeadline
        let timerClock = clock
        let task = Task { [weak self] in
            do {
                try await timerClock.sleep(for: limit)
            } catch {
                return
            }
            await MainActor.run {
                guard let self,
                      self.isCurrentAttempt(attemptID),
                      !self.hasReceivedFirstFrame,
                      self.desktopState == .active,
                      self.state != .paused else { return }
                let msg = self.currentConnectStage.stallMessage
                self.attemptEnded(reason: .stalled, message: msg, retryable: true)
            }
        }
        resources.replaceStallTask(task)
    }

    /// Resume watchdog: no inbound byte (frame, Pong, heartbeat) within `resumeDeadline` of `resume()`.
    private func armResumeWatchdog(for attemptID: UInt64) {
        let limit = resumeDeadline
        let timerClock = clock
        let bytesAtResume = traffic.bytesIn
        let task = Task { [weak self] in
            do {
                try await timerClock.sleep(for: limit)
            } catch {
                return
            }
            await MainActor.run {
                guard let self,
                      self.isCurrentAttempt(attemptID),
                      self.state == .connected,
                      self.traffic.bytesIn == bytesAtResume else { return }
                self.attemptEnded(reason: .disconnected, message: L10n.Screen.connectionLost, retryable: true)
            }
        }
        resources.replaceStallTask(task)
    }

    private func resetAutoReconnect() {
        hasEstablishedSession = false
        autoRetriesUsed = 0
        reconnectOnResume = false
    }

    /// The current attempt is over. A transient loss of an established session reconnects by itself (at most
    /// `autoReconnect.maxAttempts` times, with backoff); anything else lands in `.failed`.
    private func attemptEnded(
        reason: ScreenFailureReason,
        message: String,
        retryable: Bool,
        setup: ScreenSetupRequirement? = nil
    ) {
        guard retryable, hasEstablishedSession, autoRetriesUsed < autoReconnect.maxAttempts else {
            failCurrentAttempt(reason: reason, message: message, setup: setup)
            return
        }
        if state == .paused {
            currentAttemptID &+= 1
            resources.tearDownAttempt()
            heldButtons = 0
            reconnectOnResume = true
            return
        }
        scheduleAutoReconnect()
    }

    private func scheduleAutoReconnect() {
        isAutomaticRetry = true
        autoRetriesUsed += 1
        reconnectAttemptCount = autoRetriesUsed
        startAttempt(isReconnect: true, after: autoReconnect.delay(beforeRetry: autoRetriesUsed))
    }

    private func startNetworkMonitoringIfNeeded() {
        guard !isMonitoringNetwork else { return }
        isMonitoringNetwork = true
        networkMonitor.start { [weak self] newPath in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.isMonitoringNetwork else { return }
                    if self.networkPath != newPath {
                        let routeChanged = !self.networkPath.routeSignature.isEmpty
                            && self.networkPath.routeSignature != newPath.routeSignature
                        self.networkPath = newPath
                        if routeChanged { self.resources.currentUDPDriver?.handlePathChange() }
                        self.syncQualityLimitsIfConnected(force: false)
                        self.notifyObservers()
                    }
                }
            }
        }
    }

    private func syncQualityLimitsIfConnected(force: Bool) {
        guard state == .connected || state == .paused else { return }
        let resolved = ScreenQualityLimits.resolve(
            preset: qualityPreset,
            resolution: resolutionPreset,
            network: networkPath,
            maxScreenSidePixels: maxScreenSidePixels,
            maxMbps: maxMbps
        )
        if !force && appliedQualityLimits == resolved {
            return
        }
        appliedQualityLimits = resolved
        resources.currentClient?.sendSettings(
            preset: resolved.effectivePreset.rawValue,
            maxBitsPerSecond: resolved.maxBitsPerSecond,
            maxFps: resolved.maxFps,
            maxWidth: resolved.maxWidth,
            maxHeight: resolved.maxHeight
        )
    }

    private func releaseHeldButtonsIfNeeded() {
        guard heldButtons != 0 else { return }
        heldButtons = 0
        resources.currentClient?.pointer(x: lastPointerX, y: lastPointerY, buttons: 0)
    }

    private func failCurrentAttempt(reason: ScreenFailureReason, message: String, setup: ScreenSetupRequirement? = nil) {
        currentAttemptID &+= 1
        resources.tearDownAttempt()
        heldButtons = 0
        state = .failed(ScreenFailure(reason: reason, message: message, setup: setup))
        notifyObservers()
    }

    func recordBytesOut(_ count: Int) {
        traffic.addOut(count)
    }

    func handleClientStage(_ rawStage: String) {
        let mapped: ScreenConnectStage = switch rawStage {
        case "welcome": .welcome
        case "firstFrame": .firstFrame
        default: currentConnectStage
        }
        currentConnectStage = mapped
        switch state {
        case .connecting:
            state = .connecting(stage: mapped)
            notifyObservers()
        case let .reconnecting(attempt, _):
            state = .reconnecting(attempt: attempt, stage: mapped)
            notifyObservers()
        default:
            break
        }
    }

    func handleClientStatus(status: String, message: String?, cause: ScreenHostDisconnectCause? = nil) {
        switch status {
        case "connecting":
            break
        case "connected":
            hasEstablishedSession = true
            let shouldPause = !isViewerVisible || lastLifecyclePhase == .background
            state = shouldPause ? .paused : .connected
            syncQualityLimitsIfConnected(force: true)
            if shouldPause {
                resources.cancelStallTask()
                resources.currentUDPDriver?.pause()
                resources.currentClient?.pause()
            }
            notifyObservers()
        case "disconnected":
            var reasonText = (message?.isEmpty == false) ? message! : L10n.Screen.disconnected
            if case let .bye(reason)? = cause {
                reasonText = ScreenHostPlatform.byeMessage(for: reason, hostMessage: reasonText, platform: platform)
            }
            attemptEnded(reason: .disconnected, message: reasonText, retryable: cause?.isRetryable ?? false)
        default:
            break
        }
    }

    func handleClientResized(width: Int, height: Int) {
        guard width > 0, height > 0 else { return }
        frameSize = CGSize(width: width, height: height)
        notifyObservers()
    }

    func handleClientRegion(x: Int, y: Int, width: Int, height: Int, backdrop: ScreenPixelFrame?) {
        if width > 0 && height > 0 {
            activeRegion = CGRect(x: x, y: y, width: width, height: height)
            if let backdrop {
                backdropFrame = backdrop
            }
        } else {
            activeRegion = nil
            backdropFrame = nil
        }
        notifyObservers()
    }

    func handleClientFrame(_ frame: ScreenPixelFrame, backdrop: ScreenPixelFrame?) {
        let handlingStart = DispatchTime.now().uptimeNanoseconds
        defer { frameHandlingMicros &+= Int((DispatchTime.now().uptimeNanoseconds &- handlingStart) / 1_000) }
        var structural = false
        if !hasReceivedFirstFrame {
            hasReceivedFirstFrame = true
            autoRetriesUsed = 0
            resources.cancelStallTask()
            structural = true
        }
        currentFrame = frame
        if activeRegion != nil {
            if let backdrop {
                backdropFrame = backdrop
            }
        } else {
            backdropFrame = nil
            if frameSize == .zero {
                frameSize = CGSize(width: frame.width, height: frame.height)
                structural = true
            }
        }
        framesDecoded += 1
        frameDeliveryCount += 1
        onVideoFrame?(frame, backdropFrame)
        if structural { notifyObservers() }
    }

    func handleClientCursorPosition(x: Int, y: Int, visible: Bool) {
        cursor.x = x
        cursor.y = y
        cursor.isVisible = visible
        onCursorMoved?()
    }

    func handleClientCursorShape(_ shape: ScreenCursorShape) {
        cursor.shape = shape
        onCursorMoved?()
    }

    func handleClientCaret(_ caretState: ScreenCaretState?) {
        caret = caretState
        notifyObservers()
    }

    func handleClientDesktop(_ newState: ScreenDesktopState) {
        guard desktopState != newState else { return }
        desktopState = newState
        if newState != .active {
            releaseHeldButtonsIfNeeded()
            resources.cancelStallTask()
        } else if !hasReceivedFirstFrame && state == .connected {
            armStallDeadline(for: currentAttemptID)
        }
        notifyObservers()
    }

    func handleClientInputBlocked(_ blocked: Bool) {
        guard isInputBlocked != blocked else { return }
        isInputBlocked = blocked
        notifyObservers()
    }

    func handleClientStats(_ stats: ScreenHostStats) {
        latestHostStats = stats
        notifyObservers()
    }

    func handleTransportMode(_ mode: ScreenTransportMode) {
        guard transportMode != mode else { return }
        transportMode = mode
        notifyObservers()
    }

    func handleClientTiming(_ timing: ScreenHostTiming) {
        latestTiming = timing
        notifyObservers()
    }

    func handleClientClipboard(_ text: String) {
        latestRemoteClipboard = text
        onRemoteClipboard?(text)
        notifyObservers()
    }

    private func notifyObservers() {
        let snapshot = Array(observers.values)
        for callback in snapshot {
            callback()
        }
    }
}
