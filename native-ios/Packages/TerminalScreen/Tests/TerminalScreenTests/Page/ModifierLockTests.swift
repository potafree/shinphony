import Foundation
import XCTest
@testable import TerminalScreen

final class ModifierLockTests: XCTestCase {
    func testATapHoldsTheModifierForOneKey() {
        var lock = ModifierLock()
        lock.tap(.control, at: 10)
        XCTAssertEqual(lock.hold(of: .control), .once)
        XCTAssertEqual(lock.consume(), [.control])
        XCTAssertEqual(lock.hold(of: .control), .off)
        XCTAssertEqual(lock.consume(), [])
    }

    func testASecondTapWithinTheWindowLocksUntilTappedAgain() {
        var lock = ModifierLock()
        lock.tap(.alt, at: 10)
        lock.tap(.alt, at: 10 + ModifierLock.lockWindow)
        XCTAssertEqual(lock.hold(of: .alt), .locked)
        XCTAssertEqual(lock.consume(), [.alt])
        XCTAssertEqual(lock.consume(), [.alt])
        lock.tap(.alt, at: 20)
        XCTAssertEqual(lock.hold(of: .alt), .off)
    }

    func testALateSecondTapReleasesInsteadOfLocking() {
        var lock = ModifierLock()
        lock.tap(.control, at: 10)
        lock.tap(.control, at: 10 + ModifierLock.lockWindow + 0.01)
        XCTAssertEqual(lock.hold(of: .control), .off)
    }

    func testALongPressLocksAndOnlyOneShotModifiersAreReleased() {
        var lock = ModifierLock()
        lock.lock(.control)
        lock.tap(.alt, at: 10)
        XCTAssertEqual(lock.consume(), [.control, .alt])
        XCTAssertEqual(lock.held, [.control])
        lock.clear()
        XCTAssertTrue(lock.isEmpty)
    }
}
