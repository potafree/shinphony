import CoreImage
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Where the time goes, averaged (µs): host capture→encoded, encoded→sent,
/// the client's RTT and decode time; whether low-latency rate control is on.
public struct ScreenHostTiming: Equatable, Sendable {
  public var captureToEncodedMicros: Int, encodedToSentMicros: Int, rttMillis: Int, decodeMicros: Int
  public var lowLatency: Bool
  /// Host totals: frames sent, changed pictures captured.
  public var framesSent: Int, pictures: Int
  public init(captureToEncodedMicros: Int, encodedToSentMicros: Int, rttMillis: Int, decodeMicros: Int,
              lowLatency: Bool, framesSent: Int = 0, pictures: Int = 0) {
    self.captureToEncodedMicros = captureToEncodedMicros; self.encodedToSentMicros = encodedToSentMicros
    self.rttMillis = rttMillis; self.decodeMicros = decodeMicros; self.lowLatency = lowLatency
    self.framesSent = framesSent; self.pictures = pictures
  }
}

public protocol ScreenHostClientDelegate: AnyObject {
  /// Bytes for the transport (the SSH forward).
  func screenHostClient(_ client: ScreenHostClientSession, output data: Data)
  /// "connecting", "connected" or "disconnected" (with a short reason).
  func screenHostClient(_ client: ScreenHostClientSession, status: String, message: String?)
  func screenHostClient(_ client: ScreenHostClientSession, resizedTo width: Int, height: Int)
  /// A decoded frame reached the texture buffer.
  func screenHostClient(_ client: ScreenHostClientSession, frameAtMicros: Int64)
  func screenHostClient(_ client: ScreenHostClientSession, probe argb: UInt32, atMicros: Int64)
  func screenHostClient(_ client: ScreenHostClientSession, clipboard text: String)
  /// The connect step now being waited on: `welcome`, then `firstFrame`.
  func screenHostClient(_ client: ScreenHostClientSession, stage: String)
  /// What the host reports about its encoder (bench sheet).
  func screenHostClient(_ client: ScreenHostClientSession, stats: ScreenHostStats)
  /// Host timing plus this client's RTT and decode time (bench sheet).
  func screenHostClient(_ client: ScreenHostClientSession, timing: ScreenHostTiming)
  /// The frames now show this part of the picture (full-picture pixels;
  /// width 0 = whole); told just before the first such frame.
  func screenHostClient(_ client: ScreenHostClientSession, regionX x: Int, y: Int, width: Int, height: Int)
  /// The Mac's text caret (full-picture pixels); [source] 1 Accessibility, 2 last click.
  func screenHostClient(_ client: ScreenHostClientSession, caretX x: Int, y: Int, width: Int, height: Int,
                        source: Int)
  /// The Mac pointer in video pixels.
  func screenHostClient(_ client: ScreenHostClientSession, cursorX x: Int, y: Int, visible: Bool)
  /// The Mac pointer's shape (also for a shape repeated by id): PNG, hotspot
  /// and size in video pixels.
  func screenHostClient(_ client: ScreenHostClientSession, cursorImage png: Data, hotX: Int, hotY: Int,
                        width: Int, height: Int)
  func screenHostClient(_ client: ScreenHostClientSession, desktop state: String)
  func screenHostClient(_ client: ScreenHostClientSession, inputBlocked: Bool)
  /// The host offers the UDP media fast path (#939); PR-A3 decides whether to probe.
  func screenHostClient(_ client: ScreenHostClientSession, udpOffer: ScreenUDPOffer)
  /// The host moved video back to the SSH stream (0x91).
  func screenHostClient(_ client: ScreenHostClientSession, udpDeactivatedBy reason: UInt8, lastDecodedFrameSeq: UInt32)
}

public extension ScreenHostClientDelegate {
  func screenHostClient(_ client: ScreenHostClientSession, stage: String) {}
  func screenHostClient(_ client: ScreenHostClientSession, stats: ScreenHostStats) {}
  func screenHostClient(_ client: ScreenHostClientSession, timing: ScreenHostTiming) {}
  func screenHostClient(_ client: ScreenHostClientSession, regionX x: Int, y: Int, width: Int, height: Int) {}
  func screenHostClient(_ client: ScreenHostClientSession, caretX x: Int, y: Int, width: Int, height: Int,
                        source: Int) {}
  func screenHostClient(_ client: ScreenHostClientSession, cursorX x: Int, y: Int, visible: Bool) {}
  func screenHostClient(_ client: ScreenHostClientSession, cursorImage png: Data, hotX: Int, hotY: Int,
                        width: Int, height: Int) {}
  func screenHostClient(_ client: ScreenHostClientSession, desktop state: String) {}
  func screenHostClient(_ client: ScreenHostClientSession, inputBlocked: Bool) {}
  func screenHostClient(_ client: ScreenHostClientSession, udpOffer: ScreenUDPOffer) {}
  func screenHostClient(_ client: ScreenHostClientSession, udpDeactivatedBy reason: UInt8, lastDecodedFrameSeq: UInt32) {}
}

/// Why a client connection ended, so the app can tell a dropped link (worth
/// an automatic reconnect) from a host that said goodbye on purpose.
public enum ScreenHostDisconnectCause: Equatable, Sendable {
  /// The byte stream ended (EOF or transport error).
  case transportClosed
  /// No Pong (or any other message) for `pongTimeout` while unpaused: a
  /// half-open socket that never delivered a FIN.
  case connectionLost
  /// The host's bytes did not parse.
  case protocolError
  /// The host sent Bye with this reason.
  case bye(ScreenHostByeReason)

  /// Transient link failures are retryable; a Bye never is (sign-in, busy,
  /// permission or a stopped host need the user, not another dial).
  public var isRetryable: Bool {
    if case .bye = self { return false }
    return true
  }
}

/// Engine C client: Hello with the token, then decode video into the texture
/// buffer; input goes out as protocol messages (spec/engine-c.md).
public final class ScreenHostClientSession {
  public weak var delegate: ScreenHostClientDelegate?

  private let token: String
  private let maxWidth: Int, maxHeight: Int
  private let queue = DispatchQueue(label: "shinphony.screen-host.client")
  private let reader = ScreenHostReader()
  private let decoder = ScreenVideoDecoder()
  private let lock = NSLock()
  private var pixelBuffer: CVPixelBuffer?
  private var probe: (x: Int, y: Int)?
  private var connected = false
  private var closed = false
  private var waitingForKeyframe = true
  private var lastButtons = 0

  /// [helloSent]: the handoff port scan already sent Hello on this connection.
  public init(token: String, maxWidth: Int = 0, maxHeight: Int = 0, helloSent: Bool = false) {
    self.helloSent = helloSent
    self.token = token
    self.maxWidth = maxWidth
    self.maxHeight = maxHeight
  }

  private let helloSent: Bool
  /// Seconds between Pings once connected (the RTT goes to the host).
  public var pingInterval: TimeInterval = 1
  /// Seconds without a Pong (or any message) while unpaused before the link
  /// counts as lost (half-open TCP after a Wi-Fi/cellular switch).
  public var pongTimeout: TimeInterval = 8
  /// Monotonic seconds; tests replace it with a manual clock.
  public var uptime: @Sendable () -> TimeInterval = {
    TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
  }
  private var pingTimer: DispatchSourceTimer?
  /// Why the connection ended (nil while open).
  public var disconnectCause: ScreenHostDisconnectCause? {
    lock.lock(); defer { lock.unlock() }
    return cause
  }
  private var cause: ScreenHostDisconnectCause?
  /// Uptime of the last message from the host (on the queue); the Pong watchdog's reference.
  private var lastHeardAt: TimeInterval = 0
  /// Region told by the host, applied with the next decoded frame; the one in
  /// effect; the last whole picture behind it.
  private var pendingRegion: (Int, Int, Int, Int)?
  private var activeRegion = false
  /// The region the frames show (or will, once pendingRegion applies).
  private var currentRegion: (Int, Int, Int, Int) = (0, 0, 0, 0)
  /// Parameter sets the decoder runs on.
  private var currentFormat: (ScreenHostCodec, [Data])?
  /// UDP media v1 (#939): Region/VideoFormat generations, whichever channel
  /// brings them first. TCP copies count as epochs 1, 2, … in arrival order
  /// (the host bumps format_epoch per VideoFormat and region_epoch per Region).
  private var epochs = ScreenUDPEpochTracker()
  private var tcpFormatEpoch: UInt16 = 0
  private var tcpRegionEpoch: UInt16 = 0
  /// A UDP keyframe brought inline metadata: TCP copies may be late duplicates.
  private var udpMetaApplied = false
  /// Frame number of the last decoded frame (TCP HAS_FRAME_SEQ or UDP), shared
  /// by both paths so a frame never decodes twice. Under `lock`.
  private var lastDecodedSeq: UInt32?
  private var backdrop: CVPixelBuffer?
  /// While paused the link stays silent: no pings either.
  private var paused = false
  private var rttMillis = 0
  private var decodeSum = 0, decodeCount = 0
  private static func nowMicros() -> UInt64 { DispatchTime.now().uptimeNanoseconds / 1000 }

  /// CPU time this process has used (user + system), for the bench sheet.
  public static func processCpuMicros() -> Int64 {
    var usage = rusage()
    guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
    func micros(_ t: timeval) -> Int64 { Int64(t.tv_sec) * 1_000_000 + Int64(t.tv_usec) }
    return micros(usage.ru_utime) + micros(usage.ru_stime)
  }
  /// Cursor shapes by id, so a repeated shape costs the host only its id.
  private var cursorShapes: [UInt32: (Data, Int, Int, Int, Int)] = [:]

  public func start() {
    delegate?.screenHostClient(self, status: "connecting", message: nil)
    delegate?.screenHostClient(self, stage: "welcome")
    if helloSent { return }
    write(.hello(version: ScreenHostMessage.version, token: token, maxWidth: UInt16(clamping: maxWidth),
                 maxHeight: UInt16(clamping: maxHeight)))
  }

  public func input(_ data: Data) {
    queue.async { [self] in
      guard !isClosed else { return }
      do {
        let messages = try reader.feed(data)
        if !messages.isEmpty { lastHeardAt = uptime() }
        for message in messages { handle(message) }
      } catch {
        end("Disconnected", cause: .protocolError)
      }
    }
  }

  public func inputClosed() {
    queue.async { [self] in
      end(connected ? "Disconnected" : "Screen host not reachable", cause: .transportClosed)
    }
  }

  // MARK: Input out

  public func pointer(x: Int, y: Int, buttons: Int) {
    write(.pointer(x: UInt16(clamping: x), y: UInt16(clamping: y), buttons: UInt8(truncatingIfNeeded: buttons)))
  }

  public func scroll(x: Int, y: Int, dx: Int, dy: Int) {
    write(.scroll(x: UInt16(clamping: x), y: UInt16(clamping: y), dx: Int16(clamping: dx), dy: Int16(clamping: dy)))
  }

  public func key(_ keysym: UInt32, down: Bool) { write(.key(keysym: keysym, down: down)) }

  public func sendClipboard(_ text: String) { write(.clipboard(text)) }

  /// B1: committed text to type on the Mac as Unicode.
  public func sendText(_ text: String) { write(.text(text)) }

  /// Quality limits for the host (0 = host default / no size limit).
  public func sendSettings(preset: Int, maxBitsPerSecond: Int, maxFps: Int, maxWidth: Int, maxHeight: Int) {
    write(.settings(preset: UInt8(clamping: preset), maxBitsPerSecond: UInt32(clamping: maxBitsPerSecond),
                    maxFps: UInt8(clamping: maxFps), maxWidth: UInt16(clamping: maxWidth),
                    maxHeight: UInt16(clamping: maxHeight)))
  }

  /// The viewer is hidden (app in the background, screen locked, covered).
  /// Zoomed in: ask for this part of the picture (width 0 = whole).
  public func requestRegion(x: Int, y: Int, width: Int, height: Int) {
    write(.regionRequest(x: UInt16(clamping: x), y: UInt16(clamping: y), width: UInt16(clamping: width),
                         height: UInt16(clamping: height)))
  }

  /// The keyboard is up (on) or down: the host reports the caret meanwhile.
  public func setCaretWatch(_ on: Bool) { write(.caretWatch(on)) }

  /// The last whole picture, shown behind the region while zoomed.
  public func copyBackdropBuffer() -> CVPixelBuffer? {
    lock.lock(); defer { lock.unlock() }
    return backdrop
  }

  public func pause() {
    queue.async { [self] in
      paused = true
      disarmPingTimer()
    }
    write(.pause)
  }

  public func resume() {
    // The link was silent on purpose while paused: the watchdog counts from now.
    queue.async { [self] in
      paused = false
      lastHeardAt = uptime()
      armPingTimer()
    }
    write(.resume)
  }

  public func setProbe(x: Int, y: Int) {
    lock.lock(); probe = (x, y); lock.unlock()
  }

  // MARK: Output

  public func copyPixelBuffer() -> CVPixelBuffer? {
    lock.lock(); defer { lock.unlock() }
    return pixelBuffer
  }

  public func snapshotPNG() -> Data? {
    guard let buffer = copyPixelBuffer() else { return nil }
    let image = CIImage(cvPixelBuffer: buffer)
    guard let cg = CIContext().createCGImage(image, from: image.extent) else { return nil }
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(dest, cg, nil)
    return CGImageDestinationFinalize(dest) ? data as Data : nil
  }

  public func close() {
    lock.lock()
    let wasClosed = closed
    closed = true
    lock.unlock()
    guard !wasClosed else { return }
    // Cancel at once (not on the queue): the session must not wait a Ping period to go away.
    queue.async { self.decoder.invalidate() }
    stopPinging()
  }

  deinit {
    pingTimer?.cancel()
  }

  // MARK: Private

  private var isClosed: Bool {
    lock.lock(); defer { lock.unlock() }
    return closed
  }

  private func write(_ message: ScreenHostMessage) {
    guard !isClosed else { return }
    delegate?.screenHostClient(self, output: message.encoded())
  }

  private func handle(_ message: ScreenHostMessage) {
    switch message {
    case let .welcome(_, width, height, _):
      if !connected {
        connected = true
        lastHeardAt = uptime()
        delegate?.screenHostClient(self, stage: "firstFrame")
        delegate?.screenHostClient(self, status: "connected", message: nil)
        startPinging()
      }
      delegate?.screenHostClient(self, resizedTo: Int(width), height: Int(height))
    case let .videoFormat(codec, sets):
      tcpFormatEpoch &+= 1
      let fresh = epochs.offerFormat(tcpFormatEpoch)
      // A late SSH copy of what a UDP keyframe already applied inline.
      if udpMetaApplied && (!fresh || currentFormat.map { $0 == codec && $1 == sets } == true) { return }
      configure(codec: codec, sets: sets)
    case let .videoFrame(_, keyframe, frameSeq, data):
      decodeFrame(keyframe: keyframe, frameSeq: frameSeq, data: data)
    case let .udpOffer(offer):
      delegate?.screenHostClient(self, udpOffer: offer)
    case let .hostUdpDeactivate(_, last, reason):
      delegate?.screenHostClient(self, udpDeactivatedBy: reason, lastDecodedFrameSeq: last)
    case let .hostClipboard(text):
      delegate?.screenHostClient(self, clipboard: text)
    case let .stats(stats):
      delegate?.screenHostClient(self, stats: stats)
    case let .region(x, y, w, h):
      tcpRegionEpoch &+= 1
      let fresh = epochs.offerRegion(tcpRegionEpoch)
      let region = (Int(x), Int(y), Int(w), Int(h))
      if udpMetaApplied && (!fresh || region == currentRegion) { return }
      setRegion(region)
    case let .caret(x, y, w, h, source):
      delegate?.screenHostClient(self, caretX: Int(x), y: Int(y), width: Int(w), height: Int(h),
                                 source: Int(source))
    case let .pong(sent):
      let rtt = max(1, Int((Self.nowMicros() &- sent) / 1000))
      rttMillis = rtt
      write(.network(rttMillis: UInt16(clamping: rtt)))
    case let .timing(encode, queued, rtt, lowLatency, framesSent, pictures):
      let decode = decodeCount > 0 ? decodeSum / decodeCount : 0
      decodeSum = 0; decodeCount = 0
      delegate?.screenHostClient(self, timing: ScreenHostTiming(
        captureToEncodedMicros: Int(encode), encodedToSentMicros: Int(queued), rttMillis: Int(rtt),
        decodeMicros: decode, lowLatency: lowLatency, framesSent: Int(framesSent), pictures: Int(pictures)))
    case let .cursor(x, y, visible):
      delegate?.screenHostClient(self, cursorX: Int(x), y: Int(y), visible: visible)
    case let .cursorImage(id, hotX, hotY, width, height, png):
      cursorShapes[id] = (png, Int(hotX), Int(hotY), Int(width), Int(height))
      delegate?.screenHostClient(self, cursorImage: png, hotX: Int(hotX), hotY: Int(hotY),
                                 width: Int(width), height: Int(height))
    case let .cursorShape(id):
      guard let s = cursorShapes[id] else { return }
      delegate?.screenHostClient(self, cursorImage: s.0, hotX: s.1, hotY: s.2, width: s.3, height: s.4)
    case let .desktopState(state):
      let name = switch state {
      case .active: "active"
      case .locked: "locked"
      case .secure: "secure"
      }
      delegate?.screenHostClient(self, desktop: name)
    case let .inputBlocked(on):
      delegate?.screenHostClient(self, inputBlocked: on)
    case let .bye(reason, detail):
      end(Self.message(for: reason, detail: detail), cause: .bye(reason))
    default:
      break
    }
  }

  private func configure(codec: ScreenHostCodec, sets: [Data]) {
    do {
      try decoder.configure(codec: codec, parameterSets: sets)
      currentFormat = (codec, sets)
      waitingForKeyframe = true
    } catch {
      currentFormat = nil
      write(.keyframeRequest)
    }
  }

  private func setRegion(_ region: (Int, Int, Int, Int)) {
    pendingRegion = region
    currentRegion = region
  }

  /// On the queue: one access unit from either path.
  private func decodeFrame(keyframe: Bool, frameSeq: UInt32?, data: Data) {
    if let frameSeq, let last = decodedSeq, Int32(bitPattern: frameSeq &- last) <= 0 { return }  // duplicate
    if waitingForKeyframe && !keyframe { return }
    let decodeStart = Self.nowMicros()
    let decoded = decoder.decode(data)
    decodeSum += Int(Self.nowMicros() &- decodeStart)
    decodeCount += 1
    guard let image = decoded else {
      waitingForKeyframe = true
      write(.keyframeRequest)
      return
    }
    waitingForKeyframe = false
    if let frameSeq { lock.lock(); lastDecodedSeq = frameSeq; lock.unlock() }
    frameDecoded(image)
  }

  // MARK: UDP media v1 (#939)

  /// A frame the UDP media path rebuilt and released in decodable order
  /// (ScreenUDPMediaSession.takeDecodable). Inline Region + VideoFormat are
  /// applied by epoch before the decode, so a keyframe that overtakes their
  /// SSH copies still decodes at the right size; the late copies are ignored.
  public func receiveUDPFrame(_ frame: ScreenUDPCompletedFrame) {
    queue.async { [self] in
      guard !isClosed, let parts = ScreenUDPEnvelope.split(flags: frame.flags, envelope: frame.envelope) else { return }
      lastHeardAt = uptime()
      if let meta = parts.meta {
        udpMetaApplied = true
        if epochs.offerFormat(frame.formatEpoch), let codec = ScreenHostCodec(rawValue: meta.codec) {
          let sets = meta.parameterSets.map { Data($0) }
          if currentFormat.map({ $0 == codec && $1 == sets }) != true { configure(codec: codec, sets: sets) }
        }
        if epochs.offerRegion(frame.regionEpoch) {
          let region = (Int(meta.regionX), Int(meta.regionY), Int(meta.regionW), Int(meta.regionH))
          if region != currentRegion { setRegion(region) }
        }
      }
      decodeFrame(keyframe: frame.isKeyframe, frameSeq: frame.frameSeq, data: Data(parts.sample))
    }
  }

  private var decodedSeq: UInt32? { lock.lock(); defer { lock.unlock() }; return lastDecodedSeq }

  /// Frame number of the last decoded frame (0 before any numbered frame);
  /// safe from any thread, delegate callbacks included.
  public var lastDecodedFrameSeq: UInt32 { decodedSeq ?? 0 }

  /// Video from the next frame over the UDP path this probe validated.
  public func sendUDPActivate(sessionId: UInt64, generation: UInt16, probeNonce: UInt64, pathToken: UInt32) {
    write(.udpActivate(sessionId: sessionId, generation: generation, probeNonce: probeNonce, pathToken: pathToken))
  }

  /// Video back to the SSH stream.
  public func sendUDPDeactivate(sessionId: UInt64, lastDecodedFrameSeq: UInt32, reason: ScreenUDPDeactivateReason) {
    write(.udpDeactivate(sessionId: sessionId, lastDecodedFrameSeq: lastDecodedFrameSeq, reason: reason.rawValue))
  }

  public func sendTCPMediaFeedback(lastDecodedFrameSeq: UInt32, ackedVideoBytes: UInt64, receivedKbps: UInt32,
                                   owdGradientUs: Int32) {
    write(.tcpMediaFeedback(lastDecodedFrameSeq: lastDecodedFrameSeq, ackedVideoBytes: ackedVideoBytes,
                            receivedKbps: receivedKbps, owdGradientUs: owdGradientUs))
  }

  /// On the queue: Ping every [pingInterval] once connected.
  private func startPinging() {
    lock.lock()
    let running = pingTimer != nil
    lock.unlock()
    guard !running else { return }
    let timer = DispatchSource.makeTimerSource(queue: queue)
    if !paused { Self.schedulePing(timer, interval: pingInterval) }
    timer.setEventHandler { [weak self] in
      self?.pingTimerFires += 1
      self?.pingTick()
    }
    timer.resume()
    lock.lock()
    let closedMeanwhile = closed
    if !closedMeanwhile { pingTimer = timer }
    lock.unlock()
    if closedMeanwhile { timer.cancel() }
  }

  /// Repeating Ping with 10 % leeway so the system can coalesce the wakeups.
  private static func schedulePing(_ timer: DispatchSourceTimer, interval: TimeInterval) {
    timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(Int(interval * 100)))
  }

  /// On the queue: a paused link is silent on purpose, so the timer sleeps until `resume()` (0 wakeups).
  private func disarmPingTimer() {
    lock.lock(); let timer = pingTimer; lock.unlock()
    timer?.schedule(deadline: .distantFuture, repeating: .never)
  }

  /// On the queue: `resume()` re-arms a timer that `pause()` put to sleep.
  private func armPingTimer() {
    lock.lock(); let timer = pingTimer; lock.unlock()
    if let timer { Self.schedulePing(timer, interval: pingInterval) }
  }

  /// On the queue: one Ping period. Unpaused and silent for `pongTimeout` (no Pong, no frame, no
  /// heartbeat): a half-open socket after a network switch, which TCP alone would not report for minutes.
  private func pingTick() {
    guard !isClosed else { stopPinging(); return }
    if paused { return }
    if uptime() - lastHeardAt >= pongTimeout {
      end("Connection lost", cause: .connectionLost)
      return
    }
    write(.ping(Self.nowMicros()))
  }

  /// Cancels the Ping timer; safe from any thread.
  private func stopPinging() {
    lock.lock()
    let timer = pingTimer
    pingTimer = nil
    lock.unlock()
    timer?.cancel()
  }

  /// How often the Ping timer's handler ran (queue-confined; tests read it through `pingTimerFiresForTesting`).
  private var pingTimerFires = 0

  /// Timer wakeups so far, after the queue drained.
  var pingTimerFiresForTesting: Int { queue.sync { pingTimerFires } }

  /// Runs one Ping period now (tests drive it with a manual clock).
  func pingTickForTesting() { queue.sync { pingTick() } }

  /// The Ping timer is still scheduled.
  var isPingTimerActive: Bool {
    queue.sync {}
    lock.lock(); defer { lock.unlock() }
    return pingTimer != nil
  }

  private func frameDecoded(_ image: CVPixelBuffer) {
    let at = Int64(DispatchTime.now().uptimeNanoseconds / 1000)
    if let p = pendingRegion {
      pendingRegion = nil
      lock.lock()
      if p.2 > 0 && !activeRegion { backdrop = pixelBuffer }
      if p.2 == 0 { backdrop = nil }
      lock.unlock()
      activeRegion = p.2 > 0
      delegate?.screenHostClient(self, regionX: p.0, y: p.1, width: p.2, height: p.3)
    }
    lock.lock()
    pixelBuffer = image
    let probe = self.probe
    lock.unlock()
    delegate?.screenHostClient(self, frameAtMicros: at)
    if let probe, let argb = Self.pixel(image, x: probe.x, y: probe.y) {
      delegate?.screenHostClient(self, probe: argb, atMicros: at)
    }
  }

  private func end(_ message: String, cause: ScreenHostDisconnectCause) {
    lock.lock()
    let wasClosed = closed
    closed = true
    if !wasClosed { self.cause = cause }
    lock.unlock()
    guard !wasClosed else { return }
    stopPinging()
    decoder.invalidate()
    delegate?.screenHostClient(self, status: "disconnected", message: message)
  }

  /// A rebuilt or updated app can make macOS ask on the Mac's screen before
  /// capture starts; the host then gives up with this detail.
  static func message(for reason: ScreenHostByeReason, detail: String) -> String {
    if reason == .permissionMissing && detail == "screen capture did not start" {
      return "Confirm screen recording on the Mac, then connect again"
    }
    if reason == .hostStopped && detail == "locked" {
      return "The computer stayed locked. Unlock it, then connect again"
    }
    return message(for: reason)
  }

  static func message(for reason: ScreenHostByeReason) -> String {
    switch reason {
    case .auth: "Sign-in failed"
    case .busy: "Screen host is busy"
    case .permissionMissing: "Screen Recording is not allowed on the Mac"
    case .hostStopped: "Screen host stopped"
    case .protocolError: "Disconnected"
    }
  }

  /// 0xAARRGGBB of one pixel of a BGRA buffer.
  static func pixel(_ buffer: CVPixelBuffer, x: Int, y: Int) -> UInt32? {
    guard x >= 0, y >= 0, x < CVPixelBufferGetWidth(buffer), y < CVPixelBufferGetHeight(buffer) else { return nil }
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
    let p = base.advanced(by: y * CVPixelBufferGetBytesPerRow(buffer) + x * 4).assumingMemoryBound(to: UInt8.self)
    return 0xFF00_0000 | UInt32(p[2]) << 16 | UInt32(p[1]) << 8 | UInt32(p[0])
  }
}
