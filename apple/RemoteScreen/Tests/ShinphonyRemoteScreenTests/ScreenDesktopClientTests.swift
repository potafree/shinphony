import XCTest
@testable import ShinphonyRemoteScreen

/// 0x8E DesktopState and 0x8C InputBlocked reach the client's delegate; a
/// locked host may send DesktopState before any Welcome.
final class ScreenDesktopClientTests: XCTestCase {
  private final class Recorder: ScreenHostClientDelegate {
    let lock = NSLock()
    private var _desktops: [String] = [], _blocked: [Bool] = [], _statuses: [(String, String?)] = []
    var desktops: [String] { lock.lock(); defer { lock.unlock() }; return _desktops }
    var blocked: [Bool] { lock.lock(); defer { lock.unlock() }; return _blocked }
    var statuses: [(String, String?)] { lock.lock(); defer { lock.unlock() }; return _statuses }
    func screenHostClient(_ c: ScreenHostClientSession, output data: Data) {}
    func screenHostClient(_ c: ScreenHostClientSession, status: String, message: String?) {
      lock.lock(); _statuses.append((status, message)); lock.unlock()
    }
    func screenHostClient(_ c: ScreenHostClientSession, resizedTo width: Int, height: Int) {}
    func screenHostClient(_ c: ScreenHostClientSession, frameAtMicros: Int64) {}
    func screenHostClient(_ c: ScreenHostClientSession, probe argb: UInt32, atMicros: Int64) {}
    func screenHostClient(_ c: ScreenHostClientSession, clipboard text: String) {}
    func screenHostClient(_ c: ScreenHostClientSession, desktop state: String) {
      lock.lock(); _desktops.append(state); lock.unlock()
    }
    func screenHostClient(_ c: ScreenHostClientSession, inputBlocked: Bool) {
      lock.lock(); _blocked.append(inputBlocked); lock.unlock()
    }
  }

  func testMessagesRoundTrip() throws {
    XCTAssertEqual(Array(ScreenHostMessage.desktopState(.locked).encoded()), [0x8E, 0, 0, 0, 1, 1])
    XCTAssertEqual(Array(ScreenHostMessage.inputBlocked(true).encoded()), [0x8C, 0, 0, 0, 1, 1])
    for m in [ScreenHostMessage.desktopState(.active), .desktopState(.secure), .inputBlocked(false)] {
      XCTAssertEqual(try ScreenHostReader().feed(m.encoded()), [m])
    }
  }

  func testAnUnknownDesktopStateIsNotActive() throws {
    XCTAssertEqual(try ScreenHostReader().feed(Data([0x8E, 0, 0, 0, 1, 7])), [.desktopState(.secure)],
                   "a newer host's state is treated as not active, not as a broken stream")
  }

  /// Feeds [messages] and waits (up to 10 s) until [until] holds.
  private func run(_ messages: [ScreenHostMessage], until: @escaping (Recorder) -> Bool) -> Recorder {
    let recorder = Recorder()
    let client = ScreenHostClientSession(token: "t", helloSent: true)
    client.delegate = recorder
    client.start()
    client.input(Data(messages.flatMap { Array($0.encoded()) }))
    let end = Date().addingTimeInterval(10)
    while !until(recorder) && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
    client.close()
    return recorder
  }

  func testLockedBeforeWelcomeIsReported() {
    let r = run([.accepted, .desktopState(.locked), .desktopState(.active),
                 .welcome(version: 1, width: 320, height: 200, codec: .hevc)]) {
      $0.desktops.count >= 2 && $0.statuses.contains { $0.0 == "connected" }
    }
    XCTAssertEqual(r.desktops, ["locked", "active"])
    XCTAssertTrue(r.statuses.contains { $0.0 == "connected" })
  }

  func testSecureDesktopAndInputBlocked() {
    let r = run([.welcome(version: 1, width: 320, height: 200, codec: .hevc), .desktopState(.secure),
                 .desktopState(.active), .inputBlocked(true), .inputBlocked(false)]) {
      $0.desktops.count >= 2 && $0.blocked.count >= 2
    }
    XCTAssertEqual(r.desktops, ["secure", "active"])
    XCTAssertEqual(r.blocked, [true, false])
  }

  func testLongLockByeHasItsOwnWords() {
    XCTAssertEqual(ScreenHostClientSession.message(for: .hostStopped, detail: "locked"),
                   "The computer stayed locked. Unlock it, then connect again")
  }
}
