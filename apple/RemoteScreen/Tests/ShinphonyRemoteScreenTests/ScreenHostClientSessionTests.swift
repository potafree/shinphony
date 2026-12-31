import XCTest
@testable import ShinphonyRemoteScreen

/// L1-A (iter-20261221-131): the client notices a half-open link and frees its
/// Ping timer on close.
final class ScreenHostClientSessionTests: XCTestCase {
  /// Seconds that move only when the test says so.
  private final class ManualTime: @unchecked Sendable {
    private let lock = NSLock()
    private var seconds: TimeInterval = 0
    var now: TimeInterval { lock.lock(); defer { lock.unlock() }; return seconds }
    func advance(_ by: TimeInterval) { lock.lock(); seconds += by; lock.unlock() }
  }

  private final class Recorder: ScreenHostClientDelegate {
    private let lock = NSLock()
    private var _statuses: [(String, String?)] = []
    private var _pings = 0
    private var _outputs = 0
    var statuses: [(String, String?)] { lock.lock(); defer { lock.unlock() }; return _statuses }
    var disconnects: [String?] { statuses.filter { $0.0 == "disconnected" }.map(\.1) }
    var pings: Int { lock.lock(); defer { lock.unlock() }; return _pings }
    var outputs: Int { lock.lock(); defer { lock.unlock() }; return _outputs }
    func screenHostClient(_ c: ScreenHostClientSession, output data: Data) {
      let pings = ((try? ScreenHostReader().feed(data)) ?? []).filter {
        if case .ping = $0 { return true }
        return false
      }.count
      lock.lock(); _outputs += 1; _pings += pings; lock.unlock()
    }
    func screenHostClient(_ c: ScreenHostClientSession, status: String, message: String?) {
      lock.lock(); _statuses.append((status, message)); lock.unlock()
    }
    func screenHostClient(_ c: ScreenHostClientSession, resizedTo width: Int, height: Int) {}
    func screenHostClient(_ c: ScreenHostClientSession, frameAtMicros: Int64) {}
    func screenHostClient(_ c: ScreenHostClientSession, probe argb: UInt32, atMicros: Int64) {}
    func screenHostClient(_ c: ScreenHostClientSession, clipboard text: String) {}
  }

  /// A connected client whose real Ping timer never fires on its own, so the
  /// test drives every Ping period with virtual time.
  private func connectedClient(_ time: ManualTime) -> (ScreenHostClientSession, Recorder) {
    let recorder = Recorder()
    let client = ScreenHostClientSession(token: "t", helloSent: true)
    client.pingInterval = 3600
    client.uptime = { time.now }
    client.delegate = recorder
    client.start()
    client.input(ScreenHostMessage.welcome(version: 1, width: 320, height: 200, codec: .h264).encoded())
    // One "frame" worth of traffic: a frame before any format is dropped, but it is still host traffic.
    client.input(ScreenHostMessage.videoFrame(captureMicros: 1, keyframe: true, data: Data([0, 0, 0, 1, 0x65])).encoded())
    XCTAssertTrue(eventually { recorder.statuses.contains { $0.0 == "connected" } })
    client.pingTickForTesting()  // drains the queue: the inputs above are handled
    return (client, recorder)
  }

  func testPongWatchdogDetectsHalfOpenSilentSocketAndDisconnects() {
    let time = ManualTime()
    let (client, recorder) = connectedClient(time)
    XCTAssertEqual(client.pongTimeout, 8.0)

    // The host stops answering (no FIN). Tick the Ping period every 0.5 s of virtual time.
    var disconnectedAt: TimeInterval?
    for _ in 0..<40 {
      time.advance(0.5)
      client.pingTickForTesting()
      if disconnectedAt == nil, !recorder.disconnects.isEmpty { disconnectedAt = time.now }
    }
    print("SCREEN_PONG_WATCHDOG disconnectedAt=\(disconnectedAt.map { String($0) } ?? "never")")
    let at = try? XCTUnwrap(disconnectedAt, "a silent half-open link must be detected")
    if let at {
      XCTAssertGreaterThanOrEqual(at, 8.0)
      XCTAssertLessThanOrEqual(at, 9.5)
    }
    XCTAssertEqual(recorder.disconnects.count, 1)
    XCTAssertEqual(recorder.disconnects.first ?? nil, "Connection lost")
    XCTAssertEqual(client.disconnectCause, .connectionLost)
    XCTAssertEqual(client.disconnectCause?.isRetryable, true)
    XCTAssertFalse(client.isPingTimerActive, "a lost link frees its Ping timer")
  }

  func testPongWatchdogStaysDormantWhilePausedAndRestartsOnResume() {
    let time = ManualTime()
    let (client, recorder) = connectedClient(time)

    client.pause()
    for _ in 0..<120 {  // 60 s paused: the link is silent on purpose
      time.advance(0.5)
      client.pingTickForTesting()
    }
    print("SCREEN_PONG_PAUSED falseDisconnects=\(recorder.disconnects.count)")
    XCTAssertEqual(recorder.disconnects.count, 0, "no false disconnect while paused")

    client.resume()
    client.input(ScreenHostMessage.pong(1).encoded())
    client.pingTickForTesting()  // drains the queue: the Pong is heard at t = 60 s
    for _ in 0..<14 {  // 7 s after the last Pong: still alive
      time.advance(0.5)
      client.pingTickForTesting()
    }
    XCTAssertEqual(recorder.disconnects.count, 0, "the watchdog restarts from resume, not from pause")
    time.advance(1.0)
    client.pingTickForTesting()
    XCTAssertEqual(recorder.disconnects.count, 1)
  }

  /// PW-F2: a paused link is silent on purpose, so the Ping timer must not wake the CPU at all.
  func testPausedSessionHasZeroPingTimerWakeups() {
    let time = ManualTime()
    let recorder = Recorder()
    let client = ScreenHostClientSession(token: "t", helloSent: true)
    client.pingInterval = 0.02
    client.uptime = { time.now }
    client.delegate = recorder
    client.start()
    client.input(ScreenHostMessage.welcome(version: 1, width: 320, height: 200, codec: .h264).encoded())
    XCTAssertTrue(eventually { recorder.statuses.contains { $0.0 == "connected" } })
    XCTAssertTrue(eventually(2) { client.pingTimerFiresForTesting >= 3 }, "the timer runs while unpaused")

    client.pause()
    _ = client.pingTimerFiresForTesting  // drains the queue: pause() has taken effect
    let atPause = client.pingTimerFiresForTesting
    Thread.sleep(forTimeInterval: 0.4)  // 20 Ping periods
    let whilePaused = client.pingTimerFiresForTesting - atPause
    print("SCREEN_PING_PAUSED_WAKEUPS \(whilePaused)")
    XCTAssertEqual(whilePaused, 0, "0 timer wakeups while paused")
    XCTAssertTrue(client.isPingTimerActive, "the timer object survives a pause")

    client.resume()
    XCTAssertTrue(eventually(2) { client.pingTimerFiresForTesting - atPause >= 2 }, "resume() re-arms the Ping timer")
    client.close()
  }

  func testClientCloseCancelsPingTimerImmediately() {
    let time = ManualTime()
    weak var weakClient: ScreenHostClientSession?
    var recorder: Recorder?
    var pingsAtClose = 0
    do {
      let (client, rec) = connectedClient(time)
      recorder = rec
      weakClient = client
      XCTAssertTrue(client.isPingTimerActive)
      pingsAtClose = rec.pings
      client.close()
      XCTAssertFalse(client.isPingTimerActive, "close() cancels the Ping timer at once")
      let before = rec.outputs
      client.pingTickForTesting()
      XCTAssertEqual(rec.outputs, before, "0 outbound bytes after close()")
    }
    XCTAssertTrue(eventually(1) { weakClient == nil }, "the session deallocates without waiting a Ping period")
    XCTAssertEqual((recorder?.pings ?? 0) - pingsAtClose, 0, "0 Pings after close()")
  }

  func testDisconnectCausesSeparateRetryableLinkLossFromBye() {
    let cases: [(ScreenHostMessage?, ScreenHostDisconnectCause, Bool)] = [
      (nil, .transportClosed, true),
      (.bye(reason: .auth, detail: ""), .bye(.auth), false),
      (.bye(reason: .busy, detail: ""), .bye(.busy), false),
      (.bye(reason: .permissionMissing, detail: ""), .bye(.permissionMissing), false),
      (.bye(reason: .hostStopped, detail: ""), .bye(.hostStopped), false),
    ]
    for (message, cause, retryable) in cases {
      let time = ManualTime()
      let (client, recorder) = connectedClient(time)
      if let message { client.input(message.encoded()) } else { client.inputClosed() }
      XCTAssertTrue(eventually { recorder.disconnects.count == 1 })
      XCTAssertEqual(client.disconnectCause, cause)
      XCTAssertEqual(client.disconnectCause?.isRetryable, retryable, "\(cause)")
    }
    let broken = ScreenHostClientSession(token: "t", helloSent: true)
    let recorder = Recorder()
    broken.delegate = recorder
    broken.start()
    broken.input(Data([0x80, 0xFF, 0xFF, 0xFF, 0xFF]))
    XCTAssertTrue(eventually { recorder.disconnects.count == 1 })
    XCTAssertEqual(broken.disconnectCause, .protocolError)
    XCTAssertEqual(broken.disconnectCause?.isRetryable, true)
  }
}
