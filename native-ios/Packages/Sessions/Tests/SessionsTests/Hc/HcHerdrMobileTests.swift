import Foundation
import ShinModels
import XCTest
@testable import Sessions

final class HcHerdrMobileTests: XCTestCase {
    private var hello: [String: Any] {
        [
            "generation": 1,
            "core": ["id": "core-mobile"],
            "methods": ["terminal.list", "terminal.attach"],
        ]
    }

    private func decodeUTF16Base64(_ command: String) -> String {
        let encoded = command.split(separator: " ").last.map(String.init) ?? ""
        let data = Data(base64Encoded: encoded) ?? Data()
        var units: [UInt16] = []
        var i = data.startIndex
        while i + 1 < data.endIndex {
            units.append(UInt16(data[i]) | UInt16(data[i + 1]) << 8)
            i += 2
        }
        return String(decoding: units, as: UTF16.self)
    }

    /// (a) HcProvider parses real status_ms / finished_ms / created_ms, row["title"], turn/herdr.seen, and state == "finished".
    func testParsesRealTimestampsRowTitleUnreadAndFinishedSessions() throws {
        let liveRow: [String: Any] = [
            "address": "t1",
            "name": NSNull(),
            "title": "✳ Fix Home status accuracy",
            "created_ms": 1_760_000_000_000,
            "status_ms": 1_760_000_120_000,
            "state": "live",
            "pid": 420,
            "turn": 3,
            "reason": NSNull(),
            "cwd": "/Volumes/work/repos/Shinphony",
            "labels": [
                "where": "Shinphony / 1",
                "herdr.space": "sp1",
                "herdr.seen": "2",
            ],
            "status": [
                "app": "claude-code",
                "state": "done",
                "msg": "All HomeUI tests passed",
            ],
        ]
        let finishedRow: [String: Any] = [
            "address": "t2",
            "name": NSNull(),
            "title": "Database migration check",
            "created_ms": 1_760_000_000_000,
            "status_ms": 1_760_000_200_000,
            "finished_ms": 1_760_000_300_000,
            "state": "finished",
            "pid": NSNull(),
            "turn": 1,
            "exit_code": 1,
            "reason": "exited",
            "cwd": "/Volumes/work/repos/Shinphony",
            "labels": [
                "where": "Shinphony / 2",
                "herdr.space": "sp1",
                "herdr.seen": "1",
            ],
        ]
        let createdOnlyRow: [String: Any] = [
            "address": "t3",
            "name": "w1-home",
            "title": "✳ Implement Home layout",
            "created_ms": 1_760_000_050_000,
            "state": "live",
            "pid": 421,
            "turn": 2,
            "reason": NSNull(),
            "labels": ["herdr.seen": "2"],
        ]

        let targets = try HcProvider.parseSnapshot(
            hello,
            ["terminals": [liveRow, finishedRow, createdOnlyRow]],
            windows: false
        )
        XCTAssertEqual(targets.count, 3)

        let live = try XCTUnwrap(targets.first { $0.name == "t1" })
        XCTAssertEqual(live.observedAt, Date(timeIntervalSince1970: 1_760_000_120))
        XCTAssertEqual(live.hcStatusMs, 1_760_000_120_000)
        XCTAssertEqual(live.title, "Shinphony")
        XCTAssertEqual(live.hcTitle, "✳ Fix Home status accuracy")
        XCTAssertEqual(live.hcMessage, "All HomeUI tests passed")
        XCTAssertEqual(live.hcTurn, 3)
        XCTAssertEqual(live.hcSeenTurn, 2)
        XCTAssertTrue(live.isHcUnread)
        XCTAssertFalse(live.isHcFinished)

        let finished = try XCTUnwrap(targets.first { $0.name == "t2" })
        XCTAssertEqual(finished.observedAt, Date(timeIntervalSince1970: 1_760_000_300))
        XCTAssertEqual(finished.hcFinishedMs, 1_760_000_300_000)
        XCTAssertEqual(finished.hcExitCode, 1)
        XCTAssertEqual(finished.hcReason, "exited")
        XCTAssertEqual(finished.title, "Shinphony")
        XCTAssertTrue(finished.isHcFinished)
        XCTAssertFalse(finished.isHcUnread)

        let named = try XCTUnwrap(targets.first { $0.name == "t3" })
        XCTAssertEqual(named.observedAt, Date(timeIntervalSince1970: 1_760_000_050))
        XCTAssertEqual(named.title, "w1-home")
        XCTAssertEqual(named.hcMessage, "✳ Implement Home layout")
        XCTAssertFalse(named.isHcUnread)

        let spaces = HerdrSpaces.of(targets)
        XCTAssertEqual(spaces, [HerdrSpace(id: "sp1", name: "Shinphony", live: 1)])
    }

    func testPinParamsAndPinCommandPosixAndWindowsQuoting() throws {
        let pin = try HcProvider.pinParams(address: "t7a", pinned: true)
        XCTAssertEqual(pin["terminal"] as? String, "t7a")
        XCTAssertEqual((pin["labels"] as? [String: String])?["herdr.pinned"], "1")

        let unpin = try HcProvider.pinParams(address: "t7a", pinned: false)
        XCTAssertEqual((unpin["labels"] as? [String: String])?["herdr.pinned"], "")

        let posixPin = try HcProvider.pinCommand("t7a", pinned: true, windows: false, session: "work", socket: "/tmp/hc 'q'.sock")
        XCTAssertTrue(posixPin.contains("HC_SESSION='work'"))
        XCTAssertTrue(posixPin.contains("HC_SOCKET='/tmp/hc '\\''q'\\''.sock'"))
        XCTAssertTrue(posixPin.contains("\"$hc_bin\" label 't7a' 'herdr.pinned=1' --json"))

        let winUnpin = try HcProvider.pinCommand("t7a", pinned: false, windows: true, session: "work", socket: "\\\\.\\pipe\\hc-test'q")
        let winScript = decodeUTF16Base64(winUnpin)
        XCTAssertTrue(winScript.contains("$env:HC_SOCKET = '\\\\.\\pipe\\hc-test''q';"))
        XCTAssertTrue(winScript.contains("$env:HC_SESSION = 'work';"))
        XCTAssertTrue(winScript.contains("& $hcPath label 't7a' 'herdr.pinned=' --json"))
    }

    func testPinValidationRejectsUnsafeAddressesSessionsAndSockets() {
        for badAddress in ["", "7a", "t7;rm", "-t1", "a/b/t1", "../t1"] {
            XCTAssertThrowsError(try HcProvider.pinParams(address: badAddress, pinned: true)) {
                XCTAssertEqual($0 as? HcProviderError, .invalidAddress)
            }
            XCTAssertThrowsError(try HcProvider.pinCommand(badAddress, pinned: true)) {
                XCTAssertEqual($0 as? HcProviderError, .invalidAddress)
            }
        }
        XCTAssertThrowsError(try HcProvider.pinCommand("t7", pinned: true, session: "bad;cmd")) {
            XCTAssertEqual($0 as? HcProviderError, .invalidSession)
        }
        XCTAssertThrowsError(try HcProvider.pinCommand("t7", pinned: true, socket: "relative.sock")) {
            XCTAssertEqual($0 as? HcProviderError, .invalidSocket)
        }
    }

    func testReadHistoryCommandAndParamsPosixAndWindowsQuoting() throws {
        let params = try HcProvider.readHistoryParams(address: "t2sh", lines: 500)
        XCTAssertEqual(params["terminal"] as? String, "t2sh")
        XCTAssertEqual(params["lines"] as? Int, 500)

        let posix = try HcProvider.readHistoryCommand("t2sh", lines: 300, windows: false, session: "default", socket: "/tmp/s'1.sock")
        XCTAssertTrue(posix.contains("HC_SESSION='default'"))
        XCTAssertTrue(posix.contains("HC_SOCKET='/tmp/s'\\''1.sock'"))
        XCTAssertTrue(posix.contains("\"$hc_bin\" read --lines 300 't2sh'"))

        let win = try HcProvider.readHistoryCommand("t2sh", lines: 150, windows: true, session: "dev.1", socket: "\\\\.\\pipe\\hc_1")
        let winScript = decodeUTF16Base64(win)
        XCTAssertTrue(winScript.contains("$env:HC_SOCKET = '\\\\.\\pipe\\hc_1';"))
        XCTAssertTrue(winScript.contains("$env:HC_SESSION = 'dev.1';"))
        XCTAssertTrue(winScript.contains("& $hcPath read --lines 150 't2sh'"))
    }

    func testReadHistoryValidationRejectsInvalidAddressesBoundsSessionsAndSockets() {
        XCTAssertThrowsError(try HcProvider.readHistoryCommand("bad addr", lines: 100)) {
            XCTAssertEqual($0 as? HcProviderError, .invalidAddress)
        }
        XCTAssertThrowsError(try HcProvider.readHistoryCommand("t1", lines: -1)) {
            XCTAssertEqual($0 as? HcProviderError, .invalidTarget)
        }
        XCTAssertThrowsError(try HcProvider.readHistoryCommand("t1", lines: 100_001)) {
            XCTAssertEqual($0 as? HcProviderError, .invalidTarget)
        }
        XCTAssertThrowsError(try HcProvider.readHistoryParams(address: "t1", lines: -5)) {
            XCTAssertEqual($0 as? HcProviderError, .invalidTarget)
        }
        XCTAssertThrowsError(try HcProvider.readHistoryCommand("t1", lines: 50, session: "..")) {
            XCTAssertEqual($0 as? HcProviderError, .invalidSession)
        }
        XCTAssertThrowsError(try HcProvider.readHistoryCommand("t1", lines: 50, socket: "tcp://bad")) {
            XCTAssertEqual($0 as? HcProviderError, .invalidSocket)
        }
    }
}
