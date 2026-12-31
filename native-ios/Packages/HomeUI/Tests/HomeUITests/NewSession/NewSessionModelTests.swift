import Foundation
import Sessions
import ShinModels
import XCTest
@testable import HomeUI

final class NewSessionModelTests: XCTestCase {
    private let op = "0123456789abcdef0123456789abcdef"

    private func probe(
        kinds: Set<NewSessionKind>,
        spaces: [HerdrSpace] = [],
        tmuxSessions: [String] = ["main", "work"]
    ) -> NewSessionProbe {
        NewSessionProbe(supportedKinds: kinds, herdrSpaces: spaces, tmuxSessions: tmuxSessions)
    }

    private func model(
        kinds: Set<NewSessionKind> = [.herdr, .rex, .tmux],
        spaces: [HerdrSpace] = [],
        nowMillis: Int = 1_763_250_000_000
    ) -> NewSessionModel {
        NewSessionModel(
            probe: probe(kinds: kinds, spaces: spaces),
            operationId: op,
            nowMillis: { nowMillis },
            randomBytes: { _ in Array(repeating: 0xab, count: 16) }
        )
    }

    func testKindsOfferedPerServerCapabilityAllThree() {
        let m = model(kinds: [.herdr, .rex, .tmux])
        XCTAssertEqual(m.offeredKinds, [.herdr, .rex, .tmux])
        XCTAssertEqual(m.kind, .herdr)
    }

    func testKindsOfferedPerServerCapabilityRexOnly() {
        let m = model(kinds: [.rex])
        XCTAssertEqual(m.offeredKinds, [.rex])
        XCTAssertEqual(m.kind, .rex)
    }

    func testKindsOfferedPerServerCapabilityTmuxAndHerdrNoRex() {
        let m = model(kinds: [.tmux, .herdr])
        XCTAssertEqual(m.offeredKinds, [.herdr, .tmux])
        XCTAssertFalse(m.offeredKinds.contains(.rex))
    }

    func testHerdrRequestExistingSpaceCarriesSpaceLabel() throws {
        let space = HerdrSpace(id: "sp0128808a207f07ef5f886c6ea30bc477", name: "proj", live: 2)
        let m = model(spaces: [space])
        m.folder = "/home/user/proj"
        m.typedName = "shell-1"
        let request = try m.buildRequest()
        XCTAssertEqual(request.kind, .herdr)
        XCTAssertEqual(request.name, "shell-1")
        XCTAssertEqual(request.directory, "/home/user/proj")
        let remote = try XCTUnwrap(request.remote)
        XCTAssertEqual(remote.manager, .hc)
        XCTAssertEqual(remote.inSpace, space.id)
        XCTAssertNil(remote.newSpace)
        let labels = HcProvider.runParams(remote)["labels"] as? [String: Any]
        XCTAssertEqual(labels?["herdr.space"] as? String, space.id)
        XCTAssertEqual(labels?["shinphony.operation"] as? String, op)
    }

    func testHerdrRequestNewSpaceWhenFolderHasNoMatchingSpace() throws {
        let m = model(spaces: [HerdrSpace(id: "sp1", name: "other", live: 1)])
        m.folder = "/home/user/proj"
        m.typedName = "shell-1"
        XCTAssertTrue(m.canOfferNewSpace)
        let request = try m.buildRequest()
        let remote = try XCTUnwrap(request.remote)
        XCTAssertEqual(remote.newSpace, "proj")
        XCTAssertEqual(remote.inSpace, "sp" + String(repeating: "ab", count: 16))
        let labels = HcProvider.runParams(remote)["labels"] as? [String: Any]
        XCTAssertEqual(labels?["where"] as? String, "proj / 1")
    }

    func testRexRequestBuildsRexCreateRequest() throws {
        let m = model()
        m.kind = .rex
        m.typedName = "  my rex  "
        m.folder = "/srv/work"
        let request = try m.buildRequest()
        XCTAssertEqual(request.kind, .rex)
        let rex = try XCTUnwrap(request.rex)
        XCTAssertEqual(rex.name, "my rex")
        XCTAssertEqual(rex.operationId, op)
        XCTAssertEqual(rex.directory, "/srv/work")
        XCTAssertEqual(rex.marker, "shinphony.operation:\(op)")
        XCTAssertNil(request.remote)
    }

    func testTmuxNewSessionCommandUsesOperationEnvAndDirectory() throws {
        let m = model()
        m.kind = .tmux
        m.typedName = "shell-1"
        m.folder = "/srv/work"
        let request = try m.buildRequest()
        XCTAssertEqual(request.kind, .tmux)
        XCTAssertEqual(request.tmuxWindow, false)
        let command = try XCTUnwrap(request.tmuxCommand)
        XCTAssertTrue(command.contains("tmux new-session -d -s 'shell-1'"), command)
        XCTAssertTrue(command.contains("SHINPHONY_CREATE_OPERATION=\(op)"), command)
        XCTAssertTrue(command.contains("-c '/srv/work'"), command)
    }

    func testTmuxNewWindowCommandTargetsChosenSession() throws {
        let m = model()
        m.kind = .tmux
        m.tmuxMode = .newWindow
        m.tmuxSession = "work"
        m.folder = "~"
        let request = try m.buildRequest()
        XCTAssertEqual(request.tmuxWindow, true)
        XCTAssertEqual(request.tmuxSession, "work")
        XCTAssertNil(request.directory)
        let command = try XCTUnwrap(request.tmuxCommand)
        XCTAssertTrue(command.contains("tmux new-window -t '=work:'"), command)
        XCTAssertTrue(command.contains("@shinphony_operation '\(op)'"), command)
    }

    func testSameOperationIdAcrossRetryBuilds() throws {
        let m = model()
        m.kind = .rex
        let first = try m.buildRequest()
        let second = try m.buildRequest()
        XCTAssertEqual(first.operationId, op)
        XCTAssertEqual(second.operationId, op)
        XCTAssertEqual(first.operationId, second.operationId)
    }

    func testGeneratedOperationIdIs32HexWhenNotInjected() {
        let m = NewSessionModel(probe: probe(kinds: [.rex]))
        XCTAssertEqual(m.operationId.count, 32)
        XCTAssertTrue(m.operationId.allSatisfy { "0123456789abcdef".contains($0) })
    }

    func testEmptyNameGeneratesShellDefaultFromInjectedClock() throws {
        let m = model(nowMillis: 1_763_250_000_000)
        m.typedName = "   "
        let expected = "shell-" + String(1_763_250_000_000, radix: 36)
        XCTAssertEqual(m.resolvedName(), expected)
        m.kind = .rex
        XCTAssertEqual(try m.buildRequest().name, expected)
    }

    func testTypedNameIsTrimmedAndKept() {
        let m = model()
        m.typedName = "  build-1 "
        XCTAssertEqual(m.resolvedName(), "build-1")
    }

    func testDefaultFolderIsTildeAndMapsToNilDirectory() throws {
        let m = model()
        XCTAssertEqual(m.folder, "~")
        XCTAssertNil(m.directoryForRequest)
        m.folder = "/srv/work"
        XCTAssertEqual(m.directoryForRequest, "/srv/work")
        m.folder = "  "
        XCTAssertNil(m.directoryForRequest)
    }

    func testHerdrFailureMessageKeepsProviderMessage() {
        let failure = RemoteProviderFailure(.unavailable, "herdr-core reported \"boom\". If it persists, run `hc server restart`.")
        XCTAssertEqual(
            NewSessionModel.failureMessage(for: RemoteProviderException(failure: failure), kind: .herdr),
            failure.message
        )
    }

    func testRexFailureMessageKeepsTypedMessage() {
        XCTAssertEqual(
            NewSessionModel.failureMessage(for: RexFailure("server_stopped"), kind: .rex),
            "The Rex server is stopped or inaccessible. Start it on the server, then refresh."
        )
        XCTAssertEqual(
            NewSessionModel.failureMessage(for: RexCreateFailure("The request may have completed. Refresh.", uncertain: true), kind: .rex),
            "The request may have completed. Refresh."
        )
    }

    func testTmuxFailureMessageIsTypedNotGeneric() {
        XCTAssertEqual(
            NewSessionModel.failureMessage(for: TmuxProviderError.invalidSession, kind: .tmux),
            "That tmux session no longer exists. Pick another session."
        )
        XCTAssertEqual(
            NewSessionModel.failureMessage(
                for: RemoteProviderException(failure: RemoteProviderFailure(.timeout, "tmux timed out after 8s")),
                kind: .tmux
            ),
            "tmux timed out after 8s"
        )
    }
}
