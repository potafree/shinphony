import AppWiring
import XCTest

/// R2a (#670 item 9): the saved appearance is applied before the migration recovery page is shown, so the page
/// never opens in the wrong theme and then flips.
@MainActor
final class AppLaunchOrderTests: XCTestCase {
    func testUnreadableMigrationIsPresentedAfterAppearanceApplied() async {
        var events: [String] = []
        await AppLaunchSequence.presentLaunch(
            route: .migrationUnreadable,
            loadPreferences: { events.append("appearance-applied") },
            presentMigrationUnreadable: { events.append("migration-unreadable") })
        XCTAssertEqual(events, ["appearance-applied", "migration-unreadable"])
    }

    func testHomeRouteOnlyLoadsPreferences() async {
        var events: [String] = []
        await AppLaunchSequence.presentLaunch(
            route: .home,
            loadPreferences: { events.append("appearance-applied") },
            presentMigrationUnreadable: { events.append("migration-unreadable") })
        XCTAssertEqual(events, ["appearance-applied"])
    }
}
