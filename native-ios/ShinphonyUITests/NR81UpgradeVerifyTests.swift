import UIKit
import XCTest

/// NR-81 (#717): verifies the NR-81 upgrade rows on the **already-migrated** simulator.
///
/// Astra runs this after overlay-installing the native app over a filled Flutter 1.2.11 container. It must not
/// erase, reset or seed anything, so it launches the app with the ordinary scene arguments only (inherited from
/// `M2SceneCase`, which adds the English keyboard/language pair and the Save Password interruption monitor) and
/// reads what the migration preserved.
///
/// Every expected value comes from `SHIN_NR81_*`; the defaults match the filled simulator. Each row is its own
/// `XCTContext.runActivity` with a screenshot, and `continueAfterFailure` keeps a single run reporting every
/// row. Without `SHIN_NR81_VERIFY=1` the test skips before the app is launched, so normal scene runs never
/// execute it.
final class NR81UpgradeVerifyTests: M3SceneCase {
    /// The row keys the migration fill used; override any of them with the matching process environment value.
    private enum Key {
        static let verify = "SHIN_NR81_VERIFY"
        static let computers = "SHIN_NR81_COMPUTERS"
        static let policy = "SHIN_NR81_POLICY"
        static let fontSize = "SHIN_NR81_FONT_SIZE"
        static let palette = "SHIN_NR81_PALETTE"
        static let keyFirst = "SHIN_NR81_KEY_FIRST"
        static let keyEnabled = "SHIN_NR81_KEY_ENABLED"
        static let customName = "SHIN_NR81_CUSTOM_NAME"
        static let customText = "SHIN_NR81_CUSTOM_TEXT"
        static let webName = "SHIN_NR81_WEB_NAME"
        static let webURL = "SHIN_NR81_WEB_URL"
        static let webSession = "SHIN_NR81_WEB_SESSION"
        static let sessions = "SHIN_NR81_SESSIONS"
    }

    private var enabled: Bool { expected(Key.verify, "") == "1" }

    private func expected(_ name: String, _ fallback: String) -> String {
        guard let value = ProcessInfo.processInfo.environment[name], !value.isEmpty else { return fallback }
        return value
    }

    private func expectedList(_ name: String, _ fallback: String) -> [String] {
        expected(name, fallback).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Without the flag the app is not launched at all; the test body then throws `XCTSkip`.
    override func setUp() {
        guard enabled else { return }
        super.setUp()
        continueAfterFailure = true
    }

    func testMigratedStateIsVisible() throws {
        try XCTSkipUnless(
            enabled,
            "SHIN_NR81_VERIFY=1 is not set; the NR-81 upgrade verification only runs on the migrated simulator.")
        check("1 Home lists the migrated computers") { checkComputers() }
        check("2 Face ID policy row") { checkFaceIDPolicy() }
        check("3 Terminal appearance (size and palette)") { checkTerminalAppearance() }
        check("4 Key bar editor (first item, Shift+Tab, mig-ls)") { checkKeyBar() }
        check("5 Saved web project on mig-key") { checkWebProject() }
        check("6 Open workspaces and tabs listed") { checkOpenWorkspaces() }
        check("7 Getting started is not shown") { checkGettingStartedHidden() }
    }

    // MARK: - Harness

    /// One row: its own activity, a screenshot attachment, and no early exit on a failed assertion. Afterwards it
    /// returns to a known Home state (settings dismissed, list at the top) so later rows do not inherit a scrolled
    /// or half-dismissed screen.
    private func check(_ name: String, _ body: () -> Void) {
        XCTContext.runActivity(named: name) { _ in
            body()
            attach(name)
        }
        returnHome()
    }

    private func note(_ text: String, name: String) {
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @discardableResult
    private func waitForGone(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter().wait(for: [gone], timeout: timeout) == .completed
    }

    private func openSettings() {
        let button = app.buttons["home.settings"]
        XCTAssertTrue(button.waitForExistence(timeout: wait), "Settings button on Home")
        button.tap()
        // Astra B round 1: after a dismissal the present wave can swallow the first tap. Retry once.
        if app.navigationBars["Settings"].waitForExistence(timeout: 5) { return }
        button.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: wait), "Settings page")
    }

    /// The settings modal is up (its root or any page this test pushes).
    private func settingsSheetIsUp() -> Bool {
        ["Settings", "Security", "Terminal", "Key Bar", "Font"].contains { app.navigationBars[$0].exists }
    }

    /// Closes a transient action sheet or popover menu so its buttons cannot swallow a later tap.
    private func dismissTransientMenu() {
        let sheet = app.sheets.firstMatch
        if sheet.exists {
            let cancel = sheet.buttons["Cancel"]
            // An action sheet can report an empty visible frame and swipeDown then fails the whole test (Astra B
            // run 3); tapping above the sheet dismisses it instead.
            if cancel.exists, cancel.isHittable {
                cancel.tap()
            } else {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
            }
            _ = waitForGone(sheet, timeout: 3)
        }
        let popoverDismiss = app.otherElements["PopoverDismissRegion"]
        if popoverDismiss.exists { popoverDismiss.tap() }
    }

    /// Pops any pushed settings page, then dismisses the root sheet and waits until it is really gone before it
    /// returns.
    ///
    /// Astra B round 2: a pushed page (e.g. Settings § Security) has no "Done" — its bar carries `BackButton` — so
    /// tapping a bare `buttons["Done"]` behind it landed on `security.pairedDevices` and left a menu open. Pop every
    /// pushed page with its BackButton first; only then tap the root bar's own "Done". Never tap
    /// `security.pairedDevices`.
    private func dismissSettings() {
        guard settingsSheetIsUp() else { return }
        dismissTransientMenu()
        var pops = 0
        while !app.navigationBars["Settings"].exists, pops < 5 {
            let back = app.buttons["BackButton"].firstMatch
            guard back.exists, back.isHittable else { break }
            let pushed = ["Security", "Terminal", "Key Bar", "Font"].first { app.navigationBars[$0].exists }
            back.tap()
            if let pushed { _ = waitForGone(app.navigationBars[pushed], timeout: 5) }
            pops += 1
        }
        var dismisses = 0
        while app.navigationBars["Settings"].exists, dismisses < 3 {
            let done = app.navigationBars["Settings"].buttons["Done"]
            if done.exists, done.isHittable { done.tap() }
            _ = waitForGone(app.navigationBars["Settings"], timeout: 5)
            dismisses += 1
        }
        let home = app.buttons["home.settings"]
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: home)
        XCTAssertEqual(XCTWaiter().wait(for: [hittable], timeout: 5), .completed,
                       "Home is interactive after Settings was dismissed (the sheet was stuck)")
        XCTAssertTrue(home.isHittable, "home.settings is hittable after dismissSettings")
    }

    /// Back to Home after a row, with the list scrolled to the top.
    private func returnHome() {
        dismissTransientMenu()
        if settingsSheetIsUp() { dismissSettings() }
        let back = app.buttons["terminal-back"]
        if back.exists { back.tap() }
        _ = app.buttons["home.settings"].waitForExistence(timeout: wait)
        scrollHomeCollectionToTop()
    }

    /// Swipes the Home collection down until its topmost cell stops moving up.
    private func scrollHomeCollectionToTop() {
        let list = app.collectionViews["home.collection"]
        guard list.waitForExistence(timeout: 5) else { return }
        var previous = -CGFloat.greatestFiniteMagnitude
        for _ in 0..<8 {
            let top = list.cells.allElementsBoundByIndex.filter(\.exists).map(\.frame.minY).min()
            guard let top else { break }
            if top <= previous { break }
            previous = top
            list.swipeDown()
        }
    }

    // MARK: - Rows

    /// 1. Home lists `Bench password`, `mig-key`, `mig-jump`. Astra B round 1: do not `waitForExistence(30)`
    /// first — a name below the fold would time out before the scroll. Check `exists`, scroll at once, and record
    /// the seconds until every name is found (that includes the scroll; the real launch timing comes from video).
    private func checkComputers() {
        let names = expectedList(Key.computers, "Bench password,mig-key,mig-jump")
        let start = Date()
        for name in names {
            let header = computerHeader(name)
            if !header.exists { scrollHomeUntilShown(header, timeout: 30) }
            XCTAssertTrue(header.exists, "computer \(name) is listed on Home")
        }
        let seconds = Date().timeIntervalSince(start)
        note(String(format: "Seconds until all names found (includes scroll): %.1f s for %@.",
                    seconds, names.joined(separator: ", ")),
             name: "1-home-load-seconds")
    }

    /// 2. Settings ▸ Security shows the Face ID policy value (`Keep unlocked · 4 h`).
    private func checkFaceIDPolicy() {
        openSettings()
        cell("Security").tap()
        let row = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", "Ask again, ")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: wait), "Face ID policy row (Security ▸ Ask again)")
        let observed = row.exists ? row.label.replacingOccurrences(of: "Ask again, ", with: "") : "<missing>"
        let policy = expected(Key.policy, "Keep unlocked · 4 h")
        note("Face ID policy row text: '\(row.label)' (value '\(observed)'; expected '\(policy)').", name: "2-policy-text")
        XCTAssertEqual(observed, policy, "Face ID policy value")
    }

    /// 3. Terminal appearance: font size 15 and the Nord palette.
    private func checkTerminalAppearance() {
        openSettings()
        cell("Terminal").tap()
        let larger = app.buttons["Larger"].firstMatch
        XCTAssertTrue(larger.waitForExistence(timeout: wait), "font size stepper")
        let sizeValue = (larger.value as? String) ?? ""
        let size = expected(Key.fontSize, "15")
        note("Terminal size stepper value: '\(sizeValue)' (expected to contain '\(size)').", name: "3-font-size")
        XCTAssertTrue(sizeValue.contains(size), "terminal font size '\(sizeValue)' contains '\(size)'")

        let palette = expected(Key.palette, "Nord")
        let indicator = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", palette)).firstMatch
        note("Palette indicator containing '\(palette)': "
                + (indicator.exists ? "found — '\(indicator.label)'" : "not found anywhere in the native UI"),
             name: "3-palette")
        XCTAssertTrue(indicator.exists, "terminal palette '\(palette)' has an indicator in the UI")
    }

    /// 4. Key bar editor: first item `Page Up`, `Shift+Tab` enabled, a custom action `mig-ls` (`ls -la`, Enter).
    private func checkKeyBar() {
        openSettings()
        cell("Terminal").tap()
        let keyBarRow = app.cells["settings.terminal.keyBar"]
        XCTAssertTrue(keyBarRow.waitForExistence(timeout: wait), "Key Bar row in Settings ▸ Terminal")
        keyBarRow.tap()

        let tables = app.tables.allElementsBoundByIndex.filter { $0.exists && !$0.frame.isEmpty }
        guard let table = tables.last else {
            XCTFail("key bar editor table")
            return
        }
        let sectionTitles: Set<String> = ["Active keys", "Available keys", "Custom actions", "Reset"]
        let itemRows = table.cells.allElementsBoundByIndex
            .filter { $0.exists && !$0.frame.isEmpty && !$0.label.isEmpty }
            .filter { !sectionTitles.contains($0.label) && $0.label != "Reset Toolbar Layout" }
            .sorted { $0.frame.minY < $1.frame.minY }
        note("Key bar editor rows in order: \(itemRows.map(\.label).joined(separator: " | "))", name: "4-rows")

        let first = expected(Key.keyFirst, "Page Up")
        XCTAssertEqual(itemRows.first?.label ?? "", first, "first key-bar item")

        let enabledKey = expected(Key.keyEnabled, "Shift+Tab")
        let enabledCell = table.cells.matching(NSPredicate(format: "label == %@", enabledKey)).firstMatch
        XCTAssertTrue(enabledCell.waitForExistence(timeout: wait), "\(enabledKey) is present in the editor")
        let availableHeader = app.staticTexts["Available keys"].firstMatch
        if availableHeader.exists, enabledCell.exists {
            XCTAssertLessThan(enabledCell.frame.minY, availableHeader.frame.minY,
                              "\(enabledKey) is in the active section (enabled)")
        }

        let customName = expected(Key.customName, "mig-ls")
        let customText = expected(Key.customText, "ls -la")
        let custom = table.cells.matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", customName, customText)).firstMatch
        XCTAssertTrue(custom.waitForExistence(timeout: wait), "custom action \(customName) (\(customText), Enter)")
        note("Custom action cell: '\(custom.exists ? custom.label : "<missing>")'", name: "4-custom-action")
    }

    /// 5. `mig-key` has a saved web project `mig web` (`http://localhost:3000/`).
    private func checkWebProject() {
        let name = expected(Key.webName, "mig web")
        let url = expected(Key.webURL, "http://localhost:3000/")
        let session = expected(Key.webSession, "bench-main")
        open(row: session)
        trustIfAsked(timeout: 5)

        let menu = app.buttons["terminal-tool-menu"]
        if menu.waitForExistence(timeout: wait) {
            menu.tap()
            let web = app.buttons["Web"]
            if web.waitForExistence(timeout: 5) { web.tap() }
        } else {
            let segment = app.buttons["terminal-tool-web"]
            if segment.waitForExistence(timeout: 5) { segment.tap() }
        }

        let bookmarks = app.buttons["web.bookmarks"]
        XCTAssertTrue(bookmarks.waitForExistence(timeout: 30), "Web tool with a Bookmarks button")
        bookmarks.tap()

        let predicate = NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", name, url)
        let sheet = app.sheets.firstMatch
        let alert = app.alerts.firstMatch
        let found = sheet.buttons.matching(predicate).firstMatch.waitForExistence(timeout: 5)
            || alert.buttons.matching(predicate).firstMatch.waitForExistence(timeout: 5)
        note("Web bookmark expected: '\(name) · \(url)' (found: \(found))", name: "5-web-bookmark")
        XCTAssertTrue(found, "saved web project \(name) (\(url))")

        for root in [sheet, alert] where root.exists {
            let cancel = root.buttons["Cancel"]
            if cancel.exists { cancel.tap() }
        }
    }

    /// 6. The restored workspaces/tabs are listed on Home (or the switcher).
    private func checkOpenWorkspaces() {
        let bench = computerHeader("Bench password")
        _ = bench.waitForExistence(timeout: 30)
        XCTAssertTrue(bench.exists, "computer Bench password is listed")

        for session in expectedList(Key.sessions, "bench-main,b1-tmux-96498") {
            let row = app.staticTexts[session].firstMatch
            if !row.waitForExistence(timeout: 10) { scrollHomeUntilShown(row, timeout: 30) }
            XCTAssertTrue(row.exists, "session \(session) is listed on Home")
        }

        let shells = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "shell")).allElementsBoundByIndex
            .filter { $0.exists && !$0.frame.isEmpty }
        note("Shell session rows seen: \(shells.count) (\(shells.map(\.label).joined(separator: ", ")))", name: "6-shell-count")
        XCTAssertGreaterThanOrEqual(shells.count, 2, "two shell sessions are listed")
    }

    /// 7. The migrated install already dismissed Getting started, so neither the pill nor the empty Home shows.
    private func checkGettingStartedHidden() {
        XCTAssertFalse(app.otherElements["nextStep.pill"].waitForExistence(timeout: 3),
                       "Getting started next-step pill is not shown")
        XCTAssertFalse(app.buttons["nextStep.action"].exists, "Getting started next-step action is not shown")
        XCTAssertFalse(app.otherElements["home.start"].exists,
                       "Home is the migrated list, not the empty Getting started hero")
    }
}
