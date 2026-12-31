import AppCore
import AppCoreTesting
import ShinConnect
import ShinModels
import XCTest

final class SessionRegistryInterfaceTests: XCTestCase {
    func testACallerOpensATargetThroughTheRegistryAndReadsItBack() async {
        let target = RemoteSessionTarget(manager: .tmux, name: "release")
        let opened = OpenSession(id: "s1", serverID: "prod", title: "release", target: target, status: .connected)
        let registry = ScriptedSessionRegistry(snapshot: RegistrySnapshot(), opens: [opened])
        let registering: any SessionRegistry = registry

        let session = await registering.open(OpenRequest(serverID: "prod", target: target, entry: .tap))
        await registering.focus("s1")
        let snapshot = await registering.snapshot()
        let calls = await registry.calls

        XCTAssertEqual(session, opened)
        XCTAssertEqual(snapshot.session(serverID: "prod", target: target)?.id, "s1")
        XCTAssertEqual(snapshot.activeID, "s1")
        XCTAssertEqual(calls, [.open(OpenRequest(serverID: "prod", target: target, entry: .tap)), .focus("s1")])
    }
}
