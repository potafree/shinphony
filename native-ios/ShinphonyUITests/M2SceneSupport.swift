import UIKit
import XCTest

/// The test host for the M2 B scenes, from `SHIN_B_*` (the runner passes them as `TEST_RUNNER_SHIN_B_*`).
struct BHost {
    let host: String
    let port: String
    let user: String
    let password: String

    static func required(_ names: String...) throws -> [String: String] {
        let env = ProcessInfo.processInfo.environment
        var values: [String: String] = [:]
        for name in names {
            guard let value = env[name], !value.isEmpty else { throw XCTSkip("\(name) is not set; see run_m2_scenes.sh") }
            values[name] = value
        }
        return values
    }

    static func load() throws -> BHost {
        let values = try required("SHIN_B_HOST", "SHIN_B_USER", "SHIN_B_PASSWORD")
        return BHost(
            host: values["SHIN_B_HOST"]!, port: ProcessInfo.processInfo.environment["SHIN_B_PORT"] ?? "22",
            user: values["SHIN_B_USER"]!, password: values["SHIN_B_PASSWORD"]!)
    }
}

class M2SceneCase: XCTestCase {
    let app = XCUIApplication()
    let wait: TimeInterval = 20

    override func setUp() {
        continueAfterFailure = false
        // English QWERTY + English language, so an erased simulator whose
        // default keyboard is pinyin does not insert marked text.
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleKeyboards", "en_US"]
        // R7 (#702): the app opts host secrets out of Password AutoFill, but a B run must never stall on the
        // system "Save Password?" sheet if a simulator build still offers it.
        addUIInterruptionMonitor(withDescription: "Save Password") { element in
            Self.dismissSavePassword(in: element)
        }
        app.launch()
        XCTAssertTrue(app.otherElements["shinphony-root"].waitForExistence(timeout: wait))
    }

    func tapAdd(_ choice: String) {
        let add = app.buttons["home.add"]
        XCTAssertTrue(add.waitForExistence(timeout: wait))
        add.tap()
        let item = app.buttons[choice]
        if item.waitForExistence(timeout: 2) { item.tap() }
    }

    func fill(_ identifier: String, _ text: String, clear: Bool = true) {
        let field = app.textFields[identifier].exists ? app.textFields[identifier] : app.secureTextFields[identifier]
        XCTAssertTrue(field.waitForExistence(timeout: wait), identifier)
        // R7d/R7e (Duo runs 4–5): on a short screen the next field sits under the keyboard. Return moves to the next
        // field and the form scrolls it into view itself (no gesture: a drag in run 5 also took the sheet's bar with it).
        // Drags are the last resort; addComputer brings the bar back before Save.
        var returns = 0
        let focusedElement = app.descendants(matching: .any).matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
        while field.exists, !field.isHittable, !Self.hasFocus(field), focusedElement.exists, returns < 3 {
            app.typeText("\n")
            returns += 1
            Thread.sleep(forTimeInterval: 0.5)
        }
        // R9 (#712): drag inside the frontmost sheet's table/collection, not at fixed app coordinates. On the iPhone
        // B1 run the old drag from app (0.5, 0.40) to (0.5, 0.15) started above the medium sheet (on the dimmed
        // Home), so it never scrolled or expanded the sheet and the Name field stayed under the keyboard.
        var drags = 0
        while field.exists, !field.isHittable, !Self.hasFocus(field), drags < 5, let form = frontmostForm {
            let from = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
            from.press(forDuration: 0.05, thenDragTo: form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)))
            drags += 1
        }
        if Self.hasFocus(field) {
            typeInto(field, text, clear: clear)
            return
        }
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: field)
        XCTAssertEqual(XCTWaiter().wait(for: [hittable], timeout: wait), .completed, "\(identifier) not hittable")
        field.tap()
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasKeyboardFocus == true"), object: field)
        XCTAssertEqual(XCTWaiter().wait(for: [focused], timeout: wait), .completed, "\(identifier) did not get keyboard focus")
        typeInto(field, text, clear: clear)
    }

    /// R9 (#712): the scroll container of the frontmost presented sheet — the last table, else the last collection
    /// view in the app tree (a backing page's table comes first, the sheet's comes last).
    var frontmostForm: XCUIElement? {
        let tables = app.tables.allElementsBoundByIndex.filter { $0.exists && !$0.frame.isEmpty }
        if let table = tables.last { return table }
        return app.collectionViews.allElementsBoundByIndex.filter { $0.exists && !$0.frame.isEmpty }.last
    }

    static func hasFocus(_ element: XCUIElement) -> Bool {
        element.exists && ((element.value(forKey: "hasKeyboardFocus") as? Bool) ?? false)
    }

    private func typeInto(_ field: XCUIElement, _ text: String, clear: Bool) {
        if clear, let value = field.value as? String, !value.isEmpty, value != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
        }
        field.typeText(text)
    }

    /// R7e (Duo run 5): a bar button of a sheet form that is gone (the bar was hidden while the form was dragged).
    /// The form puts its bar back on layout; a downward drag of the form is the fallback that shows a hidden bar.
    func revealBarButton(_ button: XCUIElement) {
        var drags = 0
        while !(button.exists && button.isHittable), drags < 3 {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
            from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
            drags += 1
        }
        XCTAssertTrue(button.waitForExistence(timeout: 5), "\(button) on screen")
    }

    func addComputer(name: String, host: BHost, keyPassphrase: String? = nil) {
        // NR-99: "Add Computer" pairs; the editor is "Add Manually".
        tapAdd("Add Manually")
        fill("server-editor.name", name)
        fill("server-editor.host", host.host)
        fill("server-editor.port", host.port)
        fill("server-editor.username", host.user)
        if let keyPassphrase {
            app.buttons["SSH key"].firstMatch.tap()
            app.buttons["server-editor.stored-key"].tap()
            fill("server-editor.password", keyPassphrase)
        } else {
            fill("server-editor.password", host.password)
        }
        revealBarButton(app.buttons["server-editor.save"])
        app.buttons["server-editor.save"].tap()
        assertNoSavePasswordOffer()
        trustIfAsked()
        XCTAssertTrue(computerHeader(name).waitForExistence(timeout: wait), "computer row \(name)")
    }

    /// The home header of a computer: its label is the name, then its state ("M3 Host, Not connected").
    func computerHeader(_ name: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, "\(name), ")).firstMatch
    }

    /// "Not Now" on the system "Save Password?" sheet (English or Chinese simulator), wherever it is hosted.
    static let savePasswordDismissLabels = ["Not Now", "Not now", "以后", "暂时不"]

    @discardableResult
    static func dismissSavePassword(in root: XCUIElement) -> Bool {
        for label in savePasswordDismissLabels {
            let button = root.buttons[label].firstMatch
            if button.exists, button.isHittable {
                button.tap()
                return true
            }
        }
        return false
    }

    /// Checks the app and SpringBoard for the sheet once after a credential form closes.
    func dismissSavePasswordIfShown(timeout: TimeInterval = 2) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if Self.dismissSavePassword(in: app) || Self.dismissSavePassword(in: springboard) { return }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < deadline
    }

    /// R8 (#710): after Save, the system must not offer "Save Password?" at all (SSH secrets live in Shinphony's own
    /// keychain, never iCloud Keychain). Polls the app and SpringBoard for 5 s and fails if the sheet or an alert shows.
    func assertNoSavePasswordOffer(timeout: TimeInterval = 5) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            for (where_, root) in [("app", app), ("SpringBoard", springboard)] {
                if let label = Self.savePasswordLabel(in: root) {
                    XCTFail("R8: system Save Password offer appeared in \(where_): \(label)")
                    return
                }
            }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < deadline
    }

    /// The visible text of a Save Password sheet or alert under `root`, or nil. Does not tap anything.
    static func savePasswordLabel(in root: XCUIElement) -> String? {
        for label in savePasswordDismissLabels + ["Save Password", "Save Password…"] {
            let button = root.buttons[label].firstMatch
            if button.exists { return "button \(label)" }
        }
        for alert in root.alerts.allElementsBoundByIndex.prefix(3) {
            let text = alert.staticTexts.allElementsBoundByIndex.prefix(4).map(\.label).joined(separator: " ")
            let combined = "\(alert.label) \(text)"
            if combined.localizedCaseInsensitiveContains("save password") || combined.contains("密码") {
                return "alert \(combined)"
            }
        }
        let saveButton = root.buttons.matching(NSPredicate(
            format: "label CONTAINS[c] 'save password' OR label CONTAINS '存储密码' OR label CONTAINS '保存密码'")).firstMatch
        if saveButton.exists { return "button \(saveButton.label)" }
        let text = root.staticTexts.matching(NSPredicate(
            format: "label CONTAINS[c] 'save password' OR label CONTAINS '存储密码' OR label CONTAINS '保存密码'")).firstMatch
        if text.exists { return "text \(text.label)" }
        return nil
    }

    /// Answers the Trust Host Key page if it comes up. R7c (iPad run 3): the "Save Password?" sheet can arrive on top
    /// of the trust page right after Save; the interruption monitor dismissed it mid-tap and the Trust tap landed at
    /// {-1,-1}, leaving the (modal) trust page up. So: clear the sheet first, tap Trust only when hittable, and retry
    /// until the page is gone.
    func trustIfAsked(timeout: TimeInterval? = nil) {
        let trust = app.buttons["trust-page.trust"]
        guard trust.waitForExistence(timeout: timeout ?? wait) else { return }
        for _ in 0 ..< 5 {
            dismissSavePasswordIfShown(timeout: 1)
            if trust.isHittable { trust.tap() }
            let gone = NSPredicate(format: "exists == false")
            if XCTWaiter().wait(for: [expectation(for: gone, evaluatedWith: trust)], timeout: 5) == .completed { return }
        }
        XCTFail("Trust Host Key page still up after five Trust taps")
    }

    /// Back in the front navigation stack. R7d (Duo run 4): on iOS 26 the back button can report as `Other`
    /// (`_UIButtonBarButton`). R7e (Duo run 5): it is not even inside the `NavigationBar` element (a floating bar-item
    /// container), so look for the system "BackButton" id app-wide, then any button of the last bar, then an edge swipe
    /// that starts inside the page (a Duo sheet starts at x = 8; a swipe from the screen edge missed it).
    func goBack() {
        let backs = app.descendants(matching: .any).matching(identifier: "BackButton").allElementsBoundByIndex
            .filter { $0.exists && !$0.frame.isEmpty }
        if let back = backs.last(where: { $0.isHittable }) {
            back.tap()
            return
        }
        if let back = backs.last {
            back.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            return
        }
        let bars = app.navigationBars
        let count = bars.count
        var left: CGFloat = 0
        if count > 0 {
            let last = bars.element(boundBy: count - 1)
            let button = last.buttons.firstMatch
            if button.exists, button.isHittable {
                button.tap()
                return
            }
            left = last.frame.minX
        }
        let width = app.frame.width
        let edge = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: left + 3, dy: app.frame.height / 2))
        edge.press(forDuration: 0.05, thenDragTo: edge.withOffset(CGVector(dx: width * 0.7, dy: 0)))
    }

    /// Scrolls the front table until `cell` can be tapped (a short screen keeps lower rows below the fold).
    func reveal(_ cell: XCUIElement, in table: XCUIElement? = nil) {
        let list = table ?? app.tables.firstMatch
        var swipes = 0
        while !(cell.exists && cell.isHittable), swipes < 5 {
            list.swipeUp()
            swipes += 1
        }
    }

    func open(row title: String) {
        let row = app.staticTexts[title].firstMatch
        scrollHomeUntilShown(row, timeout: 60)
        XCTAssertTrue(row.exists, "row \(title)")
        // R7f (Duo run 6, B4): the row showed up while the list was still decelerating after a swipe; the tap only
        // stopped the scroll and Home stayed for 20 s. Wait for the row to stop moving, then tap; tap once more if
        // nothing opened (no terminal page, no trust page) within 5 s and the row is still there.
        waitUntilSettled(row)
        row.tap()
        let opened = NSPredicate { _, _ in
            self.app.otherElements["terminal-page"].exists || self.app.buttons["trust-page.trust"].exists
        }
        let first = XCTNSPredicateExpectation(predicate: opened, object: nil)
        if XCTWaiter().wait(for: [first], timeout: 5) != .completed, row.exists, row.isHittable {
            waitUntilSettled(row)
            row.tap()
        }
    }

    /// Waits (up to 3 s) until `element`'s frame is the same in two reads 0.3 s apart.
    func waitUntilSettled(_ element: XCUIElement) {
        var last = element.frame
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.3)
            guard element.exists else { return }
            let now = element.frame
            if now == last { return }
            last = now
        }
    }

    /// The host keeps every session earlier runs created and home orders groups by recent activity, so a row can sit
    /// below the fold, where its cell is not in the tree. Scrolls down, then up, until it shows or the wall-clock
    /// deadline passes; callers still assert on the row.
    func scrollHomeUntilShown(_ row: XCUIElement, timeout: TimeInterval) {
        let list = app.collectionViews.firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        var down = true
        var swipes = 0
        while !row.waitForExistence(timeout: 2), Date() < deadline {
            if down { list.swipeUp() } else { list.swipeDown() }
            swipes += 1
            if swipes % 8 == 0 { down.toggle() }
        }
    }

    /// The terminal surface: TerminalView takes text input, so XCUITest sees it as a text view (`terminal-view`).
    var terminal: XCUIElement { app.textViews["terminal-view"].firstMatch }

    func waitForTerminal() {
        XCTAssertTrue(app.otherElements["terminal-page"].waitForExistence(timeout: wait))
        XCTAssertTrue(app.otherElements["terminal-ready"].waitForExistence(timeout: 60))
        XCTAssertFalse(app.otherElements["terminal-connection-status"].waitForExistence(timeout: 3))
    }

    func type(_ text: String) {
        terminal.tap()
        app.typeText(text)
    }

    /// Fills the screen with `marker`, selects the word under a long press and copies it.
    func copiedAfterFilling(_ marker: String) -> String? {
        type("clear; for i in $(seq 120); do echo \(marker); done\n")
        Thread.sleep(forTimeInterval: 2)
        return copyUnderLongPress()
    }

    func copyUnderLongPress() -> String? {
        UIPasteboard.general.string = ""
        terminal.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).press(forDuration: 1.0)
        let copy = app.menuItems["Copy"].exists ? app.menuItems["Copy"] : app.buttons["Copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5), "Copy in the edit menu")
        copy.tap()
        return UIPasteboard.general.string
    }

    func backToList() {
        let back = app.buttons["terminal-back"]
        if back.exists { back.tap() }
        XCTAssertTrue(app.buttons["home.add"].waitForExistence(timeout: wait))
        // The terminal page slides out after home.add is already in the tree; wait until it is gone.
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.otherElements["terminal-page"])
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: wait), .completed, "terminal page left")
    }

    func uniqueName(_ scene: String) -> String { "\(scene) \(Int(Date().timeIntervalSince1970) % 100_000)" }
}
