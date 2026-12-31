import UIKit
import XCTest

final class M2Scene1PasswordTests: M2SceneCase {
    func testB1AddComputerWithPasswordTrustAndSessionsListed() throws {
        let host = try BHost.load()
        let session = try BHost.required("SHIN_B_SESSION")["SHIN_B_SESSION"]!
        let name = uniqueName("B1")
        addComputer(name: name, host: host)
        open(row: name)
        trustIfAsked()
        waitForTerminal()
        backToList()
        XCTAssertTrue(app.staticTexts[session].waitForExistence(timeout: 60), "session \(session) listed under \(name)")
    }
}

final class M2Scene2KeyTests: M2SceneCase {
    func testB2ImportedEd25519KeyWithPassphraseSignsIn() throws {
        let host = try BHost.load()
        let values = try BHost.required("SHIN_B_KEY_B64", "SHIN_B_KEY_PASSPHRASE")
        let key = String(decoding: Data(base64Encoded: values["SHIN_B_KEY_B64"]!) ?? Data(), as: UTF8.self)
        XCTAssertTrue(key.contains("BEGIN OPENSSH PRIVATE KEY"))
        tapAdd("Import Key")
        UIPasteboard.general.string = key
        let input = app.textViews["key-import-page.key-input"]
        XCTAssertTrue(input.waitForExistence(timeout: wait))
        input.press(forDuration: 1.0)
        let paste = app.menuItems["Paste"].exists ? app.menuItems["Paste"] : app.buttons["Paste"]
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        paste.tap()
        fill("key-import-page.passphrase", values["SHIN_B_KEY_PASSPHRASE"]!)
        app.buttons["key-import-page.continue"].tap()
        XCTAssertTrue(app.buttons["home.add"].waitForExistence(timeout: wait))
        let name = uniqueName("B2")
        addComputer(name: name, host: host, keyPassphrase: values["SHIN_B_KEY_PASSPHRASE"]!)
        open(row: name)
        trustIfAsked()
        waitForTerminal()
        XCTAssertFalse(app.otherElements["password-page.scroll"].exists, "a key sign-in never asks for a password")
    }
}

final class M2Scene3HcTests: M2SceneCase {
    func testB3HcAttachEchoSelectCopyAndTapALink() throws {
        let terminalName = try BHost.required("SHIN_B_HC_TERMINAL")["SHIN_B_HC_TERMINAL"]!
        open(row: terminalName)
        trustIfAsked()
        waitForTerminal()
        let marker = "shinphonyB3\(Int(Date().timeIntervalSince1970) % 100_000)"
        XCTAssertEqual(copiedAfterFilling(marker)?.trimmingCharacters(in: .whitespacesAndNewlines), marker)
        type("clear; for i in $(seq 120); do echo https://example.com/b3; done\n")
        Thread.sleep(forTimeInterval: 2)
        terminal.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        let opened = safari.wait(for: .runningForeground, timeout: 10)
            || app.buttons["Open Link"].waitForExistence(timeout: 2)
        XCTAssertTrue(opened, "a tap on a link opens it")
        app.activate()
    }
}

final class M2Scene4RexTests: M2SceneCase {
    func testB4RexBlockSnapshotThenLiveOutput() throws {
        let values = try BHost.required("SHIN_B_REX_BLOCK", "SHIN_B_REX_MARKER")
        open(row: values["SHIN_B_REX_BLOCK"]!)
        let openHere = app.alerts.buttons["Open Here"]
        XCTAssertTrue(openHere.waitForExistence(timeout: wait), "Rex asks before taking the terminal")
        openHere.tap()
        trustIfAsked()
        waitForTerminal()
        XCTAssertEqual(
            copyUnderLongPress()?.trimmingCharacters(in: .whitespacesAndNewlines), values["SHIN_B_REX_MARKER"]!,
            "the snapshot shows what the block printed before attach")
        let live = "shinphonyB4\(Int(Date().timeIntervalSince1970) % 100_000)"
        XCTAssertEqual(copiedAfterFilling(live)?.trimmingCharacters(in: .whitespacesAndNewlines), live)
    }
}

final class M2Scene5BackgroundTests: M2SceneCase {
    private func openShell() throws {
        let session = try BHost.required("SHIN_B_SESSION")["SHIN_B_SESSION"]!
        open(row: session)
        trustIfAsked()
        waitForTerminal()
    }

    func testB5aFullScreenScroll() throws {
        try openShell()
        type("clear; seq 1 2000\n")
        Thread.sleep(forTimeInterval: 2)
        for _ in 0..<6 { terminal.swipeDown(velocity: .fast) }
        for _ in 0..<6 { terminal.swipeUp(velocity: .fast) }
        XCTAssertTrue(app.otherElements["terminal-top-bar"].exists)
        let marker = "shinphonyB5s"
        XCTAssertEqual(copiedAfterFilling(marker)?.trimmingCharacters(in: .whitespacesAndNewlines), marker)
    }

    func testB5b30SecondsInTheBackgroundKeepsTheConnection() throws {
        try openShell()
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 30)
        app.activate()
        XCTAssertFalse(app.otherElements["terminal-connection-status"].waitForExistence(timeout: 5), "no reconnect after 30 s")
        let marker = "shinphonyB5b"
        XCTAssertEqual(copiedAfterFilling(marker)?.trimmingCharacters(in: .whitespacesAndNewlines), marker)
    }

    func testB5c5MinutesInTheBackgroundReconnects() throws {
        try openShell()
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 300)
        app.activate()
        XCTAssertTrue(app.otherElements["terminal-ready"].waitForExistence(timeout: 60))
        let marker = "shinphonyB5c"
        XCTAssertEqual(copiedAfterFilling(marker)?.trimmingCharacters(in: .whitespacesAndNewlines), marker, "typing works after the reconnect")
    }
}

final class M2Scene6IPadTests: M2SceneCase {
    func testB6RotationAndKeyboardCommands() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("iPad scene") }
        let values = try BHost.required("SHIN_B_SESSION", "SHIN_B_SECOND_SESSION")
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            open(row: values["SHIN_B_SESSION"]!)
            trustIfAsked()
            waitForTerminal()
            open(row: values["SHIN_B_SECOND_SESSION"]!)
            waitForTerminal()
            app.typeKey("[", modifierFlags: .command)
            XCTAssertTrue(app.staticTexts["terminal-title-text"].waitForExistence(timeout: wait))
            XCTAssertEqual(app.staticTexts["terminal-title-text"].label, values["SHIN_B_SESSION"]!, "⌘[ goes back")
            app.typeKey("k", modifierFlags: .command)
            XCTAssertTrue(app.buttons["home.add"].waitForExistence(timeout: wait), "⌘K shows the list")
            XCTAssertTrue(app.otherElements["terminal-page"].exists || app.windows.firstMatch.frame.width < 700,
                          "the terminal stays beside the list when there is room")
        }
        XCUIDevice.shared.orientation = .portrait
    }
}
