import AppWiring
import Sessions
import ShinConnect
import ShinModels
import XCTest

final class HcTargetCheckTests: XCTestCase {
    private let target = RemoteSessionTarget(manager: .hc, name: "t1a", hcCoreId: "core1", hcCreatedMs: 1, hcSession: "main")

    private func connection(_ output: String, status: Int32 = 0) -> FakeChainConnection {
        let connection = FakeChainConnection()
        connection.execScript = { _ in (output, status) }
        return connection
    }

    func testAListedTerminalIsPresent() async throws {
        let connection = connection(#"{"terminals":[{"address":"t1a"},{"address":"t2b"}]}"#)
        let answer = try await ChainAttachTargetCheck().check(target, on: connection, round: 1)
        XCTAssertEqual(answer, .present(target))
        XCTAssertEqual(connection.commands, [try HcProvider.listCommand(session: "main")])
    }

    func testATerminalMissingFromAReadableListIsGone() async throws {
        let answer = try await ChainAttachTargetCheck().check(target, on: connection(#"{"terminals":[{"address":"t2b"}]}"#), round: 1)
        XCTAssertEqual(answer, .gone)
    }

    func testAnUnreadableAnswerIsNeverTakenAsGone() async {
        for (output, status) in [("", Int32(127)), ("garbage", Int32(0))] {
            do {
                _ = try await ChainAttachTargetCheck().check(target, on: connection(output, status: status), round: 1)
                XCTFail("expected a throw for \(output) \(status)")
            } catch {}
        }
    }

    func testARexTargetIsPresentWithoutAsking() async throws {
        let rex = RemoteSessionTarget(manager: .rex, name: "block")
        let connection = connection("")
        let answer = try await ChainAttachTargetCheck().check(rex, on: connection, round: 1)
        XCTAssertEqual(answer, .present(rex))
        XCTAssertEqual(connection.commands, [])
    }

    func testMalformedSiblingCannotProveGone() async {
        do {
            _ = try await ChainAttachTargetCheck().check(target, on: connection(#"{"terminals":[{"address":"t2b"},42]}"#), round: 1)
            XCTFail("Lossy list must not confirm absence")
        } catch { XCTAssertEqual(error as? AttachTargetUnreadable, .malformed) }
    }

    func testCompleteEmptyAndUnreadableRemainDistinct() async throws {
        let empty = try await ChainAttachTargetCheck().check(target, on: connection(#"{"terminals":[]}"#), round: 1)
        XCTAssertEqual(empty, .gone)
        do {
            _ = try await ChainAttachTargetCheck().check(target, on: connection(#"{"terminals":[{}]}"#), round: 1)
            XCTFail("Dropped row must not become a complete empty list")
        } catch { XCTAssertEqual(error as? AttachTargetUnreadable, .malformed) }
    }

}
