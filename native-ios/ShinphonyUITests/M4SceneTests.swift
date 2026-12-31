import UIKit
import XCTest

/// The M4 B scenes (NR-99, iPhone, Dark). Run with run_m4_scenes.sh on a dedicated simulator (Astra only).
class M4SceneCase: M3SceneCase {
    func openSettingsRow(_ row: String) {
        let settings = app.buttons["home.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: wait), "Settings button")
        settings.tap()
        let cell = app.cells["settings.row.\(row)"]
        XCTAssertTrue(cell.waitForExistence(timeout: wait), "Settings row \(row)")
        cell.tap()
    }

    func closeSettings() {
        let done = app.buttons["Done"].firstMatch
        // Bounded: back out at most 6 levels (an unbounded loop hung B5 for 27 min).
        var steps = 0
        while steps < 6, !done.isHittable {
            let back = app.navigationBars.buttons.element(boundBy: 0)
            guard back.exists, back.identifier != "device-key-list.edit" else { break }
            back.tap(); steps += 1
        }
        if done.exists { done.tap() }
    }
}

/// B1: a pairing link (`shinphony://ssh-pair#<invitation>`, fresh from the test host's Hook) opens the pairing flow,
/// which reaches the review page with the host's name and pinned key.
final class M4Scene1PairingLinkTests: M4SceneCase {
    func testB1PairingLinkOpensTheReviewPage() throws {
        let link = try BHost.required("SHIN_B_PAIR_LINK")["SHIN_B_PAIR_LINK"]!
        let url = try XCTUnwrap(URL(string: link))
        XCTAssertEqual(url.scheme, "shinphony")
        XCTAssertEqual(url.host, "ssh-pair")
        app.open(url)
        let name = app.textFields["pairing.confirm.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 90), "pairing review page")
        attach("b1-pairing-review")
        app.buttons["pairing.cancel"].firstMatch.tap()
    }
}

/// B2: on an erased simulator, empty Home shows the onboarding start; Add computer opens pairing.
final class M4Scene2EmptyHomeTests: M4SceneCase {
    func testB2EmptyHomeAddComputerOpensPairing() throws {
        let hero = app.descendants(matching: .any)["home.hero"]
        guard hero.waitForExistence(timeout: wait) else {
            throw XCTSkip("Home is not empty; erase the simulator before scene 2")
        }
        attach("b2-empty-home")
        app.buttons["home.addComputer"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["pairing.install.command"].waitForExistence(timeout: wait),
                      "pairing install page")
        // Scan is the page's primary way in (Dart "the Add-server panel offers Scan first and routes it").
        XCTAssertTrue(app.buttons["pairing.install.scan"].exists, "Scan offered first")
        attach("b2-pairing-install")
        app.buttons["pairing.cancel"].firstMatch.tap()
        XCTAssertTrue(hero.waitForExistence(timeout: wait), "back on empty Home")
    }
}

/// B3: Settings ▸ Notifications lists the computer; its host page opens.
final class M4Scene3NotificationsHostTests: M4SceneCase {
    func testB3NotificationsHostPage() throws {
        try ensureComputer()
        openSettingsRow("notifications")
        XCTAssertTrue(app.tables["notifications.table"].waitForExistence(timeout: wait), "notifications page")
        attach("b3-notifications")
        let host = app.cells.matching(NSPredicate(format: "identifier BEGINSWITH 'notifications.host.' AND label BEGINSWITH %@", computer)).firstMatch
        XCTAssertTrue(host.waitForExistence(timeout: wait), "host row \(computer)")
        host.tap()
        XCTAssertTrue(app.navigationBars[computer].waitForExistence(timeout: wait), "host page")
        attach("b3-notifications-host")
        closeSettings()
    }
}

/// B4: Settings ▸ Security ▸ Paired devices (no Hook report until NR-99b: the empty state).
final class M4Scene4PairedDevicesTests: M4SceneCase {
    func testB4SecurityPairedDevices() throws {
        openSettingsRow("security")
        let paired = app.buttons["security.pairedDevices"]
        XCTAssertTrue(paired.waitForExistence(timeout: wait), "Paired Devices button")
        attach("b4-security")
        paired.tap()
        XCTAssertTrue(app.tables["pairings.table"].waitForExistence(timeout: wait), "paired devices page")
        attach("b4-paired-devices")
        closeSettings()
    }
}

/// B5: Settings ▸ Device keys lists an imported key; swipe-delete removes it.
final class M4Scene5KeySwipeDeleteTests: M4SceneCase {
    func testB5KeyListSwipeDelete() throws {
        let values = try BHost.required("SHIN_B_KEY_B64", "SHIN_B_KEY_PASSPHRASE")
        let key = String(decoding: Data(base64Encoded: values["SHIN_B_KEY_B64"]!) ?? Data(), as: UTF8.self)
        XCTAssertTrue(key.contains("BEGIN OPENSSH PRIVATE KEY"))
        openSettingsRow("deviceKeys")
        XCTAssertTrue(app.navigationBars["SSH Keys"].waitForExistence(timeout: wait), "key list")
        let add = app.buttons["device-key-list.add-nav"].exists ? app.buttons["device-key-list.add-nav"] : app.buttons["device-key-list.add"]
        add.tap()
        let input = app.textViews["key-import-page.key-input"]
        XCTAssertTrue(input.waitForExistence(timeout: wait), "key import page")
        UIPasteboard.general.string = key
        input.press(forDuration: 1.0)
        let paste = app.menuItems["Paste"].exists ? app.menuItems["Paste"] : app.buttons["Paste"]
        XCTAssertTrue(paste.waitForExistence(timeout: 5), "Paste")
        paste.tap()
        // Return on the key moves to the passphrase and scrolls it above button + keyboard (round 3, g20);
        // Return on the passphrase imports (the keyboard may cover the button: round 2, f22).
        input.typeText("\n")
        let passphrase = app.secureTextFields["key-import-page.passphrase"]
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasKeyboardFocus == true"), object: passphrase)
        XCTAssertEqual(XCTWaiter().wait(for: [focused], timeout: wait), .completed, "Return on the key focuses the passphrase")
        fill("key-import-page.passphrase", values["SHIN_B_KEY_PASSPHRASE"]! + "\n")
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: input)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: wait), .completed, "import sheet closed")
        XCTAssertFalse(app.alerts["Key not saved"].exists, "key saved")
        let rows = app.cells.matching(NSPredicate(format: "identifier BEGINSWITH 'device-key-row.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: wait), "imported key row")
        let before = rows.count
        attach("b5-keys-before")
        rows.element(boundBy: before - 1).swipeLeft()
        let delete = app.buttons["Delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: wait), "swipe Delete")
        delete.tap()
        let confirm = app.alerts.buttons["Delete key"]
        XCTAssertTrue(confirm.waitForExistence(timeout: wait), "delete confirmation")
        confirm.tap()
        let fewer = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == %d", before - 1), object: rows)
        XCTAssertEqual(XCTWaiter().wait(for: [fewer], timeout: wait), .completed, "row removed")
        attach("b5-keys-after")
        closeSettings()
    }
}

/// B6 (NR-99b): set up a device key on the test host from Home ▸ Add ▸ Device Key Login, connect with it, then delete
/// the computer: the delete revokes the key (the password is asked for) and nothing reports a refusal. The host side
/// (the `shinphony:<key id>` line leaves `authorized_keys`) is checked by the runner before and after.
/// Needs Face ID enrolled on the simulator; the runner matches each Face ID prompt while scene 6 runs.
final class M4Scene6DeviceKeySetupTests: M4SceneCase {
    func testB6DeviceKeySetupConnectAndRevokeOnDelete() throws {
        let host = try BHost.load()
        let name = uniqueName("B6")
        addComputer(name: name, host: host)
        tapAdd("Device Key Login")
        let server = app.buttons[name]
        XCTAssertTrue(server.waitForExistence(timeout: wait), "Device Key Login ▸ \(name)")
        server.tap()
        XCTAssertTrue(app.tables["host-key-setup.table"].waitForExistence(timeout: wait), "host device-key page")
        let unsupported = app.staticTexts["host-key-setup.unsupported-reason"]
        if unsupported.waitForExistence(timeout: 2) {
            attach("b6-unsupported")
            if unsupported.label.contains("Secure Enclave") {
                throw XCTSkip("This simulator has no Secure Enclave, so it can't keep a device key. "
                    + "Criterion 9 is pending D: device-checklist-M4 items 8-9 (set up, connect, revoke on delete)")
            }
            throw XCTSkip("Face ID is not enrolled on this simulator; enroll it (Features ▸ Face ID ▸ Enrolled) first")
        }
        attach("b6-host-key-page")
        let enroll = app.cells["host-key-setup.enroll-cell"]
        XCTAssertTrue(enroll.waitForExistence(timeout: wait), "Set up row")
        enroll.tap()
        trustIfAsked()
        let consent = app.alerts["Add this phone's key?"]
        XCTAssertTrue(consent.waitForExistence(timeout: 90), "public-key consent")
        attach("b6-consent")
        let keep = consent.buttons["Add Key, Keep Password Protected"]
        (keep.exists ? keep : consent.buttons["Add Key"]).tap()
        let ready = app.staticTexts["Device key login is ready."]
        let refused = app.staticTexts["Couldn't create a device key on this iPhone. Password login still works."]
        let settled = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in ready.exists || refused.exists }, object: nil)
        _ = XCTWaiter().wait(for: [settled], timeout: 120)
        XCTAssertFalse(refused.exists, "the Secure Enclave refused the key: see the device-key debug log for its status")
        XCTAssertTrue(ready.exists, "device key login ready")
        XCTAssertTrue(app.cells["host-key-setup.device-key-cell"].exists, "the page shows the device key")
        attach("b6-ready")
        app.navigationBars.buttons["Close"].firstMatch.tap()

        // Connect with the key: New Session reaches the computer's session panel.
        tapAdd("New Session")
        let target = app.buttons[name]
        XCTAssertTrue(target.waitForExistence(timeout: wait), "New Session ▸ \(name)")
        target.tap()
        trustIfAsked()
        XCTAssertTrue(app.otherElements["newSession.panel"].waitForExistence(timeout: 90), "connected with the device key")
        attach("b6-connected")
        app.swipeDown()

        // Delete the computer: the delete revokes the key on the computer after the password.
        tapAdd("Delete Computer")
        let doomed = app.buttons[name]
        XCTAssertTrue(doomed.waitForExistence(timeout: wait), "Delete Computer ▸ \(name)")
        doomed.tap()
        let confirm = app.buttons["delete.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: wait), "delete confirmation")
        attach("b6-delete")
        confirm.tap()
        let password = app.secureTextFields["password-page.input"]
        if password.waitForExistence(timeout: 60) {
            fill("password-page.input", host.password)
            app.buttons["password-page.continue"].tap()
        }
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: computerHeader(name))
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 120), .completed, "computer removed")
        XCTAssertFalse(app.alerts["Device key not changed"].exists, "the revoke was not refused")
        attach("b6-deleted")
    }
}

/// B7 (NR-99c): a push shown while the app is in front reaches its Home row. `run_m4_scenes.sh 7` adds nothing
/// itself: once this test has added the computer, its pusher (`push_status_scene.sh`) sends a task_started, then a
/// task_complete, with `xcrun simctl push`, and logs each send time (epoch ms) to `SHIN_B_PUSH_LOG`. The row
/// ("From notifications", route-less) must say Working, then Done, each within 2 s of its push. The test logs
/// "ready <ms>" once its computer is saved; the pusher waits for it, so `all` pushes nothing during scenes 1-6.
final class M4Scene7PushStatusTests: M4SceneCase {
    static let marker = "NR-99c scene 7"

    /// `simctl push` is refused until the app may post notifications. Relaunch with the Debug-only argument that asks
    /// for permission (no relay registration) and tap Allow; a simulator that already allowed shows no alert.
    func allowNotifications() {
        app.terminate()
        app.launchArguments += ["-ShinUITestAskNotifications"]
        app.launch()
        // SpringBoard speaks the simulator's language, not the app's -AppleLanguages (a zh simulator says 允许).
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if alert.waitForExistence(timeout: 10) {
            let allow = alert.buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "允许"])).firstMatch
            XCTAssertTrue(allow.exists, "notification permission alert has an Allow button")
            allow.tap()
        }
        XCTAssertTrue(app.otherElements["shinphony-root"].waitForExistence(timeout: wait))
    }

    func testB7PushedStateReachesTheHomeRow() throws {
        let log = try BHost.required("SHIN_B_PUSH_LOG")["SHIN_B_PUSH_LOG"]!
        allowNotifications()
        try ensureComputer()
        try logReady(log)
        let row = { (state: String) in
            self.app.cells.matching(NSPredicate(
                format: "label CONTAINS %@ AND label CONTAINS[c] %@", Self.marker, state)).firstMatch
        }
        let working = try appeared(row("working"), timeout: 180, pusherLog: log)
        attach("b7-working")
        let done = try appeared(row("done"), timeout: 60, pusherLog: log)
        attach("b7-done")
        let sent = try String(contentsOfFile: log, encoding: .utf8)
            .split(separator: "\n").compactMap { line -> (String, Double)? in
                let parts = line.split(separator: " ")
                guard parts.count == 2, let ms = Double(parts[1]) else { return nil }
                return (String(parts[0]), ms / 1000)
            }
        let started = try XCTUnwrap(sent.first { $0.0 == "task_started" }?.1, "pusher log has task_started")
        let completed = try XCTUnwrap(sent.first { $0.0 == "task_complete" }?.1, "pusher log has task_complete")
        let workingLatency = working - started
        let doneLatency = done - completed
        add(XCTAttachment(string: "working \(workingLatency) s, done \(doneLatency) s"))
        XCTAssertLessThanOrEqual(workingLatency, 2, "Working within 2 s of its push")
        XCTAssertLessThanOrEqual(doneLatency, 2, "Done within 2 s of its push")
    }

    /// Polls every 100 ms; returns the wall-clock time the element first existed. Stops at once when the pusher
    /// logged why it gave up ("error <reason>"), and a timeout names what the pusher sent.
    private func appeared(_ element: XCUIElement, timeout: TimeInterval, pusherLog: String) throws -> TimeInterval {
        let end = Date().addingTimeInterval(timeout)
        var lastCheck = Date.distantPast
        while Date() < end {
            if element.exists { return Date().timeIntervalSince1970 }
            if Date().timeIntervalSince(lastCheck) >= 1 {
                lastCheck = Date()
                if let error = pusherLines(pusherLog).first(where: { $0.hasPrefix("error ") }) {
                    throw PusherGaveUp(line: error)
                }
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw RowTimeout(seconds: Int(timeout), sent: pusherLines(pusherLog))
    }

    /// Tells the pusher its computer is saved: it pushes only after this line, so in `all` nothing lands in scenes 1-6.
    private func logReady(_ path: String) throws {
        let line = "ready \(Int(Date().timeIntervalSince1970 * 1000))\n"
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        guard let handle = FileHandle(forWritingAtPath: path) else {
            throw PusherGaveUp(line: "error the test cannot write ready to \(path)")
        }
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(line.utf8))
    }

    private func pusherLines(_ path: String) -> [String] {
        ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }
}

private struct RowTimeout: Error, CustomStringConvertible {
    let seconds: Int
    let sent: [String]
    var description: String {
        "the B7 row did not appear in \(seconds) s; pusher log: \(sent.isEmpty ? "empty" : sent.joined(separator: " | "))"
    }
}

private struct PusherGaveUp: Error, CustomStringConvertible {
    let line: String
    var description: String { "B7 pusher: \(line.dropFirst("error ".count))" }
}
