import AppShell
import ShinKit
import XCTest

final class ShellLifecycleTests: XCTestCase {
    func testLifecycleSourceReportsCurrentThenChanges() async {
        let source = ShellLifecyclePhaseSource(.inactive)
        let currentPhase = await source.currentPhase()
        XCTAssertEqual(currentPhase, .inactive)
        var iterator = source.phases().makeAsyncIterator()
        let first = await iterator.next()
        XCTAssertEqual(first, .inactive)
        source.set(.active)
        source.set(.active)
        source.set(.background)
        let second = await iterator.next()
        let third = await iterator.next()
        XCTAssertEqual([second, third], [.active, .background])
    }

    func testLifecycleSourceTakesChangesFromTwoTasks() async {
        let source = ShellLifecyclePhaseSource(.active)
        await withTaskGroup(of: Void.self) { group in
            group.addTask { for _ in 0..<200 { source.set(.inactive) } }
            group.addTask { for _ in 0..<200 { source.set(.background) } }
        }
        let phase = await source.currentPhase()
        XCTAssertTrue(phase == .inactive || phase == .background)
    }
}
