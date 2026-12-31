import Foundation
import ShinConnect
import ShinConnectTesting
import ShinKit
import ShinKitTesting
import XCTest

final class InterruptedCauseTests: XCTestCase {
    func testBaselineTheImportedKeySignsIn() async {
        let world = EnsureWorld()
        let outcome = await world.ensure(EnsureWorld.target(), .interactive, .switchTo).value
        XCTAssertEqual(outcome.connected?.reused, false)
        XCTAssertEqual(world.entries("connect.ssh_failed").count, 0)
    }

    /// #728: the pool's pinned host keys pass the known hosts' key types on to the dial.
    func testTheDialAsksForTheTrustedHostKeyTypeFirst() async {
        let world = EnsureWorld()
        _ = await world.ensure(EnsureWorld.target(), .interactive, .switchTo).value
        let preferences = await world.connector.hostKeyPreferences
        XCTAssertEqual(preferences, [["ssh-ed25519"]])
    }

    func testAHostKeyPinnedForTheSameHostAndPortNamesTheCause() async {
        let world = EnsureWorld(knownHosts: MemoryKnownHosts(trusted: true, fingerprint: "SHA256:previous-run-host"))
        let outcome = await world.ensure(EnsureWorld.target(), .interactive, .switchTo).value
        XCTAssertEqual(outcome.failure?.cause,
                       .connect(ConnectFailure(hop: .target, stage: .session, cause: .hostKeyChanged)))
        XCTAssertEqual(world.entries("connect.failed").first?.data["cause"], .string("host_key_changed"))
        let book = await world.knownHosts.book
        XCTAssertEqual(book.entries.map(\.fingerprint), ["SHA256:previous-run-host"])
    }

    func testAHostKeyThePairingPinsDoNotAllowNamesTheCause() async {
        let world = EnsureWorld(knownHosts: MemoryKnownHosts(trusted: false))
        let outcome = await world.ensure(EnsureWorld.target(pins: ["MD5:ff"]), .interactive, .switchTo).value
        XCTAssertEqual(outcome.failure?.cause,
                       .connect(ConnectFailure(hop: .target, stage: .session, cause: .hostKeyUntrusted)))
        let questions = await world.prompt.questions
        XCTAssertEqual(questions.count, 0)
        let saves = await world.knownHosts.saves
        XCTAssertEqual(saves, 0)
        let dials = await world.connector.dials
        XCTAssertEqual(dials, 1)
    }

    func testAConnectionTheServerDropsBeforeSignInNamesWhy() async {
        let world = EnsureWorld(connector: ScriptConnector(then: .fail(.closed)))
        let outcome = await world.ensure(EnsureWorld.target(), .interactive, .foreground).value
        guard case .connect(let failure)? = outcome.failure?.cause else { return XCTFail(outcome.label) }
        XCTAssertEqual(failure.cause, .closed)
        XCTAssertNotEqual(failure.cause, .other)
        XCTAssertEqual(world.entries("connect.failed").first?.data["cause"], .string("closed"))
    }
}
