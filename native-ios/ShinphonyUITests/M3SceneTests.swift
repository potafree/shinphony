import UIKit
import XCTest

/// The M3 B scenes (plan §5 M3 exit, iPhone, Dark). Each scene adds the test computer when it is missing.
class M3SceneCase: M2SceneCase {
    let computer = "M3 Host"

    func ensureComputer() throws {
        let host = try BHost.load()
        let header = computerHeader(computer)
        if !header.waitForExistence(timeout: 3) {
            addComputer(name: computer, host: host)
        } else if header.label.contains("Tap to connect") {
            header.tap()
            trustIfAsked()
        }
    }

    func attach(_ name: String) {
        guard ProcessInfo.processInfo.environment["SHIN_SKIP_XCT_SCREENSHOT"] != "1" else { return }
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func scrollHomeToTop() {
        let list = app.collectionViews.firstMatch
        let first = list.cells.firstMatch
        let deadline = Date().addingTimeInterval(30)
        while !(first.exists && first.label.hasPrefix(computer)), Date() < deadline { list.swipeDown() }
    }

    func openNewSession() {
        trustIfAsked(timeout: 1) // a connect-after-save trust page still up (R7c, iPad run 3)
        tapAdd("New Session")
        let server = app.buttons[computer]
        XCTAssertTrue(server.waitForExistence(timeout: wait), "New Session ▸ \(computer)")
        server.tap()
        trustIfAsked()
        XCTAssertTrue(app.otherElements["newSession.panel"].waitForExistence(timeout: 60), "New session panel")
    }

    var keyboardUp: Bool { app.keyboards.firstMatch.waitForExistence(timeout: 3) }

    func openSession(_ name: String) {
        open(row: name)
        trustIfAsked()
        waitForTerminal()
    }

    /// A settings row by its label; rows add their value or state after a comma ("Terminal, JetBrains Mono, 13 pt",
    /// "Light, selected").
    func cell(_ label: String) -> XCUIElement {
        let row = app.cells.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", label, "\(label), ")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: wait), "row \(label)")
        return row
    }

    /// Compose sits at the end of the scrolling keys (DESIGN: keys, Compose, Customize scroll; mic and Return stay
    /// fixed). On iPad the full key set is wider than the bar, so swipe the row until the element can be tapped.
    @discardableResult
    func revealInKeyBar(_ element: XCUIElement) -> XCUIElement {
        XCTAssertTrue(element.waitForExistence(timeout: wait), "\(element) in the key bar")
        let row = app.scrollViews["terminal-key-bar-scroll"]
        var tries = 0
        while !element.isHittable, row.exists, tries < 6 {
            row.swipeLeft()
            tries += 1
        }
        return element
    }

    /// The scrolling key row's item identifiers, left to right. R7f (iPad run 6): the fixed Enter key sits outside the
    /// row; mixing it in made the order depend on how far the row was scrolled (B5 swipes the row to reach Customize),
    /// so the same saved order read differently before and after the relaunch.
    func keyBarOrder() -> [String] {
        let row = app.scrollViews["terminal-key-bar-scroll"]
        XCTAssertTrue(row.waitForExistence(timeout: wait), "key bar row")
        let keys = row.descendants(matching: .button).allElementsBoundByIndex
            .filter { $0.identifier.hasPrefix("terminal-key-") && $0.identifier != "terminal-key-compose" }
        return keys.sorted { $0.frame.minX < $1.frame.minX }.map(\.identifier)
    }
}

/// B1: New session three ways (herdr space, Rex, tmux), each landing once; the panel confirms, cancels and
/// dismisses the keyboard while the keyboard is open (M51).
final class M3Scene1NewSessionTests: M3SceneCase {
    func testB1NewSessionHerdrRexTmuxWithKeyboardOpen() throws {
        try ensureComputer()
        openNewSession()
        app.textFields["newSession.name"].tap()
        XCTAssertTrue(keyboardUp, "keyboard open in the panel")
        app.buttons["newSession.cancel"].tap()
        XCTAssertFalse(app.otherElements["newSession.panel"].waitForExistence(timeout: 3), "Cancel closes the panel")
        openNewSession()
        app.textFields["newSession.name"].tap()
        XCTAssertTrue(keyboardUp)
        app.buttons["newSession.keyboardDone"].tap()
        XCTAssertFalse(app.keyboards.firstMatch.waitForExistence(timeout: 2), "keyboard dismissed")
        XCTAssertTrue(app.otherElements["newSession.panel"].exists, "panel still open")
        app.buttons["newSession.cancel"].tap()

        for kind in ["herdr", "Rex", "tmux"] {
            openNewSession()
            // R3b: the kinds are "Run with" rows with checkmarks.
            let row = app.cells["newSession.kind.\(kind.lowercased())"]
            if row.exists { row.tap() }
            let name = uniqueName("b1-\(kind.lowercased())").replacingOccurrences(of: " ", with: "-")
            fill("newSession.name", name)
            XCTAssertTrue(keyboardUp, "Create with the keyboard open")
            attach("b1-\(kind)-panel-keyboard")
            app.buttons["newSession.create"].tap()
            XCTAssertFalse(app.staticTexts["newSession.failure"].waitForExistence(timeout: 5), "\(kind) create failed")
            waitForTerminal()
            attach("b1-\(kind)-created")
            backToList()
            // Exactly one session row (a cell with the terminal mark) carries the name; a herdr space of the same
            // name is a group header, not a second landing.
            let rows = app.cells.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, "\(name), "))
                .containing(.image, identifier: "home.mark.terminal")
            scrollHomeUntilShown(rows.firstMatch, timeout: 60)
            let once = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 1"), object: rows)
            XCTAssertEqual(XCTWaiter().wait(for: [once], timeout: wait), .completed, "\(kind) lands once (rows: \(rows.count))")
            scrollHomeToTop()
        }
    }
}

/// B2: title tap -> switch panel -> search -> switch; long-press the title -> previous session.
final class M3Scene2SwitcherTests: M3SceneCase {
    func testB2TitleTapSearchSwitchAndLongPressPrevious() throws {
        let values = try BHost.required("SHIN_B_SESSION", "SHIN_B_SECOND_SESSION")
        let first = values["SHIN_B_SESSION"]!, second = values["SHIN_B_SECOND_SESSION"]!
        try ensureComputer()
        openSession(first)
        backToList()
        openSession(second)
        app.buttons["terminal-title"].firstMatch.tap()
        // UISearchTextField: XCUITest reports it as a text field, so find it by identifier alone.
        let search = app.descendants(matching: .any).matching(identifier: "switcher.search").firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: wait), "switch panel")
        attach("b2-switcher")
        search.tap()
        search.typeText(first)
        let row = app.tables["switcher.list"].cells.firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: wait))
        row.tap()
        XCTAssertTrue(app.staticTexts["terminal-title-text"].waitForExistence(timeout: wait))
        XCTAssertEqual(app.staticTexts["terminal-title-text"].label, first, "switched to \(first)")
        app.buttons["terminal-title"].firstMatch.press(forDuration: 1.0)
        XCTAssertTrue(app.staticTexts["terminal-title-text"].waitForExistence(timeout: wait))
        let back = NSPredicate(format: "label == %@", second)
        expectation(for: back, evaluatedWith: app.staticTexts["terminal-title-text"])
        waitForExpectations(timeout: wait)
        attach("b2-previous")
    }
}

/// B3: the "Needs you" capsule appears and taps into the session; the same (session, since) plays once.
/// Before the run, the hc terminal `SHIN_B_NEEDS_YOU` is blocked on a question (hc activity `blocked`).
final class M3Scene3NeedsYouTests: M3SceneCase {
    func testB3CapsuleAppearsOpensTheSessionAndPlaysOnce() throws {
        let title = try BHost.required("SHIN_B_NEEDS_YOU")["SHIN_B_NEEDS_YOU"]!
        try ensureComputer()
        // The capsule is a button (NeedsYouCapsuleView, .button trait); it shows for 6 s per arrival.
        let capsule = app.buttons["needsYou.capsule"]
        XCTAssertTrue(capsule.waitForExistence(timeout: 120), "capsule for \(title)")
        attach("b3-capsule")
        capsule.tap()
        waitForTerminal()
        attach("b3-opened")
        backToList()
        XCTAssertFalse(capsule.waitForExistence(timeout: 70), "same (session, since) plays once")
    }
}

/// B4: Settings ▸ Terminal: font, size and theme; the open terminal applies them at once.
final class M3Scene4AppearanceTests: M3SceneCase {
    func testB4FontSizeThemeApplyToTheOpenTerminal() throws {
        let session = try BHost.required("SHIN_B_SESSION")["SHIN_B_SESSION"]!
        try ensureComputer()
        openSession(session)
        type("clear; ls -la; echo m3-b4\n")
        attach("b4-before")
        backToList()
        app.buttons["home.settings"].tap()
        cell("Terminal").tap()
        cell("Font, JetBrains Mono").tap()
        cell("Fira Code").tap()
        goBack()
        for _ in 0..<5 { app.buttons["Larger"].tap() }
        goBack()
        cell("Appearance").tap()
        cell("Light").tap()
        attach("b4-settings")
        goBack()
        app.buttons["Done"].firstMatch.tap()
        open(row: session)
        waitForTerminal()
        attach("b4-after-fira-18pt-light")
        backToList()
        app.buttons["home.settings"].tap()
        cell("Appearance").tap()
        cell("Dark").tap()
        goBack()
        app.buttons["Done"].firstMatch.tap()
    }
}

/// B5: Composer writes above the keyboard, then sends; a custom key bar order survives a relaunch.
final class M3Scene5ComposerKeyBarTests: M3SceneCase {
    func testB5ComposerSendAndKeyBarOrderSurvivesRelaunch() throws {
        let session = try BHost.required("SHIN_B_SESSION")["SHIN_B_SESSION"]!
        try ensureComputer()
        openSession(session)
        revealInKeyBar(app.buttons["terminal-key-compose"]).tap()
        let text = app.textViews["terminal.composer.text"]
        XCTAssertTrue(text.waitForExistence(timeout: wait))
        XCTAssertTrue(keyboardUp)
        text.typeText("echo m3-b5-composer")
        let keyboard = app.keyboards.firstMatch
        XCTAssertLessThanOrEqual(app.otherElements["terminal-composer"].frame.maxY, keyboard.frame.minY + 1,
                                 "composer sits above the keyboard")
        attach("b5-composer")
        app.buttons["terminal.composer.send"].tap()
        attach("b5-sent")

        let before = keyBarOrder()
        XCTAssertGreaterThan(before.count, 2)
        revealInKeyBar(app.buttons["terminal-key-customize"]).tap()
        // Move Backspace below the key after it (Home on a fresh install). The bar follows the person's order for
        // every key (KeyBarItem.bar, F1 #751); only Ctrl and Alt keep a fixed place.
        let handles = app.tables.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Reorder "))
        let backspace = handles.matching(NSPredicate(format: "label BEGINSWITH %@", "Reorder Backspace")).firstMatch
        XCTAssertTrue(backspace.waitForExistence(timeout: wait))
        // R7e (iPad run 5): the iPad editor is a short popover with Backspace on its last visible row and Ctrl+D below
        // the fold; swiping down could never show both. Scroll Backspace to the middle of the list, then swap it with
        // its neighbour, so both handles are on screen whatever the popover's height.
        let table = app.tables.containing(NSPredicate(format: "label BEGINSWITH %@", "Reorder Backspace")).firstMatch
        for _ in 0 ..< 4 {
            let dy = backspace.frame.midY - table.frame.midY
            if abs(dy) < 44, backspace.isHittable { break }
            let step = max(-table.frame.height * 0.4, min(table.frame.height * 0.4, dy))
            let start = table.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -step)))
        }
        let rows = handles.allElementsBoundByIndex.filter { $0.exists && $0.isHittable }.sorted { $0.frame.minY < $1.frame.minY }
        let index = rows.firstIndex { ($0.label as String).hasPrefix("Reorder Backspace") }
        XCTAssertNotNil(index, "Backspace handle on screen")
        guard let index else { return }
        let neighbour = index + 1 < rows.count ? rows[index + 1] : rows[max(0, index - 1)]
        XCTAssertTrue(neighbour.label != rows[index].label, "a second handle on screen next to Backspace")
        // R7f: drag by coordinates past the neighbour's midpoint, slowly, and hold before release, so the table commits
        // the move (a fast drag released on the midpoint can snap back).
        let from = rows[index].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let below = neighbour.frame.midY > rows[index].frame.midY
        let past = neighbour.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: below ? 0.85 : 0.15))
        from.press(forDuration: 0.6, thenDragTo: past, withVelocity: .slow, thenHoldForDuration: 0.4)
        app.buttons["Done"].firstMatch.tap()
        let changed = keyBarOrder()
        XCTAssertNotEqual(changed, before, "the new order shows on the key bar")

        app.terminate()
        app.launch()
        try ensureComputer()
        openSession(session)
        XCTAssertEqual(keyBarOrder(), changed, "the order survives a relaunch")
        attach("b5-relaunched")
    }
}
