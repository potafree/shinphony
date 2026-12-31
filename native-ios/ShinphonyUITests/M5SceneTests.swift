import UIKit
import XCTest

/// The M5 B scenes (NR-100, iPhone/iPad, Dark). Run only on a dedicated simulator (Astra); the helper scripts set
/// `SHIN_SKIP_XCT_SCREENSHOT=1` on hosts where the screenshot service times out.
class M5SceneCase: M4SceneCase {
    func openTool(_ label: String) {
        // R7c: regular width shows the tools as segments with stable ids ("terminal-tool-files").
        let byID = app.buttons["terminal-tool-\(label.lowercased())"]
        if byID.waitForExistence(timeout: 2), byID.isHittable {
            byID.tap()
            return
        }
        let menu = app.buttons["terminal-tool-menu"]
        if menu.exists && menu.isHittable {
            menu.tap()
            let item = app.buttons[label]
            if item.waitForExistence(timeout: 5) {
                item.tap()
                return
            }
            let menuItem = app.menuItems[label]
            if menuItem.waitForExistence(timeout: 2) {
                menuItem.tap()
                return
            }
        }
        let segment = app.buttons[label]
        if segment.waitForExistence(timeout: 2) {
            segment.tap()
            return
        }
        let segmented = app.otherElements["terminal-tool-segment"]
        if segmented.exists {
            for candidate in segmented.descendants(matching: .button).allElementsBoundByIndex where candidate.label == label {
                candidate.tap()
                return
            }
        }
        XCTFail("tool \(label) entry point")
    }
}

/// M5 tools: Files and Git open from the active terminal workspace (Web was removed in #854).
final class M5Scene1ToolsTests: M5SceneCase {
    func testToolsOpenFromTheTerminalWorkspace() throws {
        let session = try BHost.required("SHIN_B_SESSION")["SHIN_B_SESSION"]!
        try ensureComputer()
        openSession(session)
        attach("m5-terminal")

        openTool("Files")
        XCTAssertTrue(app.tables["files.table"].waitForExistence(timeout: 30)
            || app.staticTexts["files.pathBar"].waitForExistence(timeout: 5), "Files tool")
        attach("m5-files")

        openTool("Git")
        XCTAssertTrue(app.otherElements["git.canvas"].waitForExistence(timeout: 30), "Git tool")
        attach("m5-git")

        openTool("Terminal")
        XCTAssertTrue(app.otherElements["terminal-page"].waitForExistence(timeout: 10))
    }
}

/// M5 settings pages: Pro, Voice input, Help & privacy and Support diagnostics.
final class M5Scene2SettingsPagesTests: M5SceneCase {
    func testProVoiceHelpAndSupportPages() throws {
        XCTAssertTrue(app.buttons["home.settings"].waitForExistence(timeout: wait))
        app.buttons["home.settings"].tap()

        let pro = app.cells["settings.row.pro"]
        XCTAssertTrue(pro.waitForExistence(timeout: wait), "Pro settings row")
        pro.tap()
        XCTAssertTrue(app.otherElements["pro.page"].waitForExistence(timeout: wait), "Pro page")
        attach("m5-pro")
        goBack()

        let voice = app.cells["settings.row.voice"]
        // R7e (Duo run 5): the row can sit below the fold on a short screen.
        if !voice.waitForExistence(timeout: 3) || !voice.isHittable { reveal(voice, in: app.tables.containing(.cell, identifier: "settings.row.pro").firstMatch) }
        XCTAssertTrue(voice.waitForExistence(timeout: wait), "Voice settings row")
        voice.tap()
        XCTAssertTrue(app.tables["voiceSettings.list"].waitForExistence(timeout: wait), "Voice settings page")
        attach("m5-voice-settings")
        goBack()

        let help = app.cells["settings.row.help"]
        // R7e (Duo run 5): the row can sit below the fold on a short screen.
        if !help.waitForExistence(timeout: 3) || !help.isHittable { reveal(help, in: app.tables.containing(.cell, identifier: "settings.row.pro").firstMatch) }
        XCTAssertTrue(help.waitForExistence(timeout: wait), "Help & privacy row")
        help.tap()
        XCTAssertTrue(app.otherElements["help.page"].waitForExistence(timeout: wait), "Help & privacy page")
        attach("m5-help")
        let diagnostics = app.cells["help.diagnostics"].exists
            ? app.cells["help.diagnostics"]
            : app.descendants(matching: .any).matching(identifier: "help.diagnostics").firstMatch
        XCTAssertTrue(diagnostics.waitForExistence(timeout: wait), "Safe diagnostic summary")
        diagnostics.tap()
        XCTAssertTrue(app.otherElements["support.page"].waitForExistence(timeout: wait), "Support diagnostics page")
        attach("m5-support")
        closeSettings()
    }
}

/// Server info opens from the Home add menu for a saved computer.
final class M5Scene3ServerInfoTests: M5SceneCase {
    func testServerInfoOpensFromComputerMenu() throws {
        try ensureComputer()
        XCTAssertTrue(app.buttons["home.add"].waitForExistence(timeout: wait))
        app.buttons["home.add"].tap()
        let info = app.buttons["Server Info"]
        XCTAssertTrue(info.waitForExistence(timeout: wait), "Server Info menu")
        info.tap()
        let server = app.buttons[computer]
        XCTAssertTrue(server.waitForExistence(timeout: wait), "Server Info ▸ \(computer)")
        server.tap()
        XCTAssertTrue(app.otherElements["serverInfo.page"].waitForExistence(timeout: wait), "Server info page")
        attach("m5-server-info")
        if app.buttons["serverInfo.done"].exists {
            app.buttons["serverInfo.done"].tap()
        }
    }
}

/// MO-1: closing the session on iPad returns the detail column to the Home dashboard (D4, R2a).
final class M5Scene4IPadSplitCloseTests: M5SceneCase {
    func testClosingSessionReturnsEmptyDetailOnIPad() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("iPad scene") }
        let session = try BHost.required("SHIN_B_SESSION")["SHIN_B_SESSION"]!
        try ensureComputer()
        openSession(session)
        app.buttons["terminal-more"].firstMatch.tap()
        let close = app.buttons["Close Session"]
        XCTAssertTrue(close.waitForExistence(timeout: wait), "Close Session action")
        close.tap()
        XCTAssertTrue(app.descendants(matching: .any)["home.dashboard"].waitForExistence(timeout: wait), "dashboard detail")
        attach("m5-ipad-empty-detail")
    }
}
