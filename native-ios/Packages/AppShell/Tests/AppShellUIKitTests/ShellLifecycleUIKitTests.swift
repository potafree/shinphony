#if canImport(UIKit)
import AppShell
import ShinKit
import UIKit
import XCTest

@MainActor
final class ShellLifecycleUIKitTests: XCTestCase {
    func testApplicationNotificationsMoveThePhase() async {
        let center = NotificationCenter()
        let source = ShellLifecyclePhaseSource(.inactive)
        let observer = ShellLifecycleObserver(source: source, center: center)
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        var phase = await source.currentPhase()
        XCTAssertEqual(phase, .active)
        center.post(name: UIApplication.willResignActiveNotification, object: nil)
        phase = await source.currentPhase()
        XCTAssertEqual(phase, .inactive)
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        phase = await source.currentPhase()
        XCTAssertEqual(phase, .background)
        center.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        phase = await source.currentPhase()
        XCTAssertEqual(phase, .inactive)
        XCTAssertEqual(ShellLifecycleObserver.phase(for: .active), .active)
        XCTAssertEqual(ShellLifecycleObserver.phase(for: .background), .background)
        XCTAssertEqual(ShellLifecycleObserver.phase(for: .inactive), .inactive)
        withExtendedLifetime(observer) {}
    }
}
#endif
