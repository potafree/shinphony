import XCTest
@testable import ShinphonyRemoteScreen

final class ScreenTextTests: XCTestCase {
  func testScreenTextMessageRoundTrips() throws {
    let m = ScreenHostMessage.text("你好, world 👋")
    XCTAssertEqual(try ScreenHostReader().feed(m.encoded()), [m])
  }

  /// F2 (tier B 2026-12-06): " tierb ok" reached Notepad as " bbbbb kk". The
  /// phone side is not it: the whole string goes in one Text message, byte for
  /// byte (the Windows host's typist was the cause).
  func testScreenTextBurstIsEncodedWholeAndInOrder() throws {
    let burst = ScreenHostMessage.text(" tierb ok").encoded()
    XCTAssertEqual(Array(burst), [0x14, 0, 0, 0, 9] + Array(" tierb ok".utf8))
    var long = ""
    while long.count < 200 { long += "Hi, it's 3:45 -- ok? (yes!) 👋; \"q\" #1 & 2/3 " }
    long = String(long.prefix(200))
    XCTAssertEqual(long.count, 200)
    let data = ScreenHostMessage.text(long).encoded()
    XCTAssertEqual(Array(data.dropFirst(5)), Array(long.utf8))
    XCTAssertEqual(try ScreenHostReader().feed(data), [.text(long)])
  }

  func testScreenTextTypesInRunsOfAtMost20UnitsAndReturnForLineBreaks() {
    let long = String(repeating: "中", count: 25)
    XCTAssertEqual(ScreenTextTyping.pieces("ni hao\nok"), [.unicode("ni hao"), .returnKey, .unicode("ok")])
    XCTAssertEqual(ScreenTextTyping.pieces(long), [.unicode(String(repeating: "中", count: 20)),
                                                    .unicode(String(repeating: "中", count: 5))])
    let emoji = String(repeating: "a", count: 19) + "👋b"
    XCTAssertEqual(ScreenTextTyping.pieces(emoji), [.unicode(String(repeating: "a", count: 19)), .unicode("👋b")],
                   "a surrogate pair is never split")
  }
}

extension ScreenHostLoopbackTests {
  func testScreenHostTypesCommittedTextFromTheClient() {
    connect()
    waitUntil("connected") { recorder.read { $0.statuses.contains { $0.0 == "connected" } } }
    client.sendText("你好")
    waitUntil("typed") { sink.snapshot.contains("text 你好") }
  }
}
