#if os(macOS)
import Network
import XCTest
@testable import ShinphonyRemoteScreen

final class ScreenHostHandoffTests: XCTestCase {
  static let token = String(repeating: "ab", count: 32)
  static let nonce = "0123456789abcdef"

  func testScreenHostHandoffParsesTheStartURL() throws {
    let url = try XCTUnwrap(URL(string: "shinphony://screen-host/start?v=1&token=\(Self.token)&nonce=\(Self.nonce)"))
    let parsed = try XCTUnwrap(ScreenHostHandoff.parse(url))
    XCTAssertEqual(parsed.token, Self.token)
    XCTAssertEqual(parsed.nonce, Self.nonce)
  }

  func testScreenHostHandoffRejectsAnythingElse() {
    let t = Self.token, n = Self.nonce
    for bad in [
      "other://screen-host/start?v=1&token=\(t)&nonce=\(n)",
      "shinphony://activity/start?v=1&token=\(t)&nonce=\(n)",
      "shinphony://screen-host/stop?v=1&token=\(t)&nonce=\(n)",
      "shinphony://screen-host/start?v=2&token=\(t)&nonce=\(n)",
      "shinphony://screen-host/start?token=\(t)&nonce=\(n)",
      "shinphony://screen-host/start?v=1&token=\(t.dropLast(2))&nonce=\(n)",
      "shinphony://screen-host/start?v=1&token=\(t.uppercased())&nonce=\(n)",
      "shinphony://screen-host/start?v=1&token=\(t)&nonce=\(n.dropLast())",
      "shinphony://screen-host/start?v=1&token=\(t)",
      "shinphony://screen-host/start?v=1&token=\(t)&token=\(t)&nonce=\(n)",
    ] {
      XCTAssertNil(URL(string: bad).flatMap(ScreenHostHandoff.parse), bad)
    }
  }

  func testScreenHostHandoffNeedsTheSwitchAndScreenRecording() throws {
    let suite = "shinphony.handoff.\(UUID().uuidString)"
    let d = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { d.removePersistentDomain(forName: suite) }
    XCTAssertFalse(ScreenHostAutostart(defaults: d, screenRecordingAllowed: { true }).allowsHandoff, "switched off")
    ScreenHostAutostart(defaults: d, screenRecordingAllowed: { true }).remember(on: true)
    XCTAssertFalse(ScreenHostAutostart(defaults: d, screenRecordingAllowed: { false }).allowsHandoff, "no grant")
    XCTAssertTrue(ScreenHostAutostart(defaults: d, screenRecordingAllowed: { true }).allowsHandoff)
  }
}

final class ScreenHostArmTests: XCTestCase {
  var server: ScreenHostServer!
  var ports: ClosedRange<UInt16>!
  var blocker: NWListener?

  func waitUntil(_ what: String, timeout: TimeInterval = 10, _ condition: () -> Bool) {
    let end = Date().addingTimeInterval(timeout)
    while !condition() {
      if Date() > end { XCTFail("timed out: \(what)"); return }
      RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
  }

  func start(blockFirst: Bool = false) {
    let base = UInt16.random(in: 47_400...59_000)
    ports = base...(base + 9)
    if blockFirst {
      let params = NWParameters.tcp
      params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: base)!)
      blocker = try? NWListener(using: params)
      blocker?.newConnectionHandler = { $0.cancel() }
      var ready = false
      blocker?.stateUpdateHandler = { if case .ready = $0 { ready = true } }
      blocker?.start(queue: .main)
      waitUntil("blocker") { ready }
    }
    server = ScreenHostServer(makeSource: { FakeFrameSource() }, sink: FakeInputSink(), ports: ports)
    server.start()
    waitUntil("listening") { server.listeningPort != 0 }
  }

  override func tearDown() {
    server?.stop()
    blocker?.cancel()
  }

  func client() -> WireClient { WireClient(port: server.listeningPort) }
  func hello(_ c: WireClient, _ token: String) { c.send(.hello(version: 1, token: token, maxWidth: 0, maxHeight: 0)) }
  func welcomed(_ c: WireClient) -> Bool { c.snapshot.contains { if case .welcome = $0 { true } else { false } } }
  func refused(_ c: WireClient) -> Bool { c.snapshot.contains { if case .bye(.auth, _) = $0 { true } else { false } } }

  func testScreenHostBindsTheFirstFreePortInItsRange() {
    start(blockFirst: true)
    XCTAssertEqual(server.listeningPort, Int(ports.lowerBound) + 1)
  }

  func testScreenHostWithoutAHandoffRefusesEveryHello() {
    start()
    XCTAssertEqual(server.listeningPort, Int(ports.lowerBound))
    let c = client()
    hello(c, ScreenHostHandoffTests.token)
    waitUntil("bye auth") { refused(c) }
    c.cancel()
  }

  func testScreenHostArmedTokenIsSingleUse() {
    start()
    XCTAssertTrue(server.arm(token: ScreenHostHandoffTests.token, nonce: ScreenHostHandoffTests.nonce))
    let a = client()
    hello(a, ScreenHostHandoffTests.token)
    waitUntil("welcome") { welcomed(a) }
    a.cancel()
    waitUntil("session ended") { !server.hasSession }
    let b = client()
    hello(b, ScreenHostHandoffTests.token)
    waitUntil("used token refused") { refused(b) }
    b.cancel()
  }

  func testScreenHostArmedTokenExpires() {
    start()
    server.armTTL = 0.2
    XCTAssertTrue(server.arm(token: ScreenHostHandoffTests.token, nonce: ScreenHostHandoffTests.nonce))
    RunLoop.current.run(until: Date().addingTimeInterval(0.4))
    let c = client()
    hello(c, ScreenHostHandoffTests.token)
    waitUntil("expired token refused") { refused(c) }
    c.cancel()
  }

  func testScreenHostRefusesAReplayedNonce() {
    start()
    XCTAssertTrue(server.arm(token: ScreenHostHandoffTests.token, nonce: ScreenHostHandoffTests.nonce))
    XCTAssertFalse(server.arm(token: String(repeating: "cd", count: 32), nonce: ScreenHostHandoffTests.nonce))
  }
}
#endif
