import XCTest

/// #865 Wave 0B: captures the deterministic App Store demo scenes (`DebugStoreDemoScenes`) as raw PNGs.
///
/// `tool/store_capture_130.sh` (Astra only) sets `SHIN_STORE_SCENES` and `SHIN_STORE_OUT`. Every scene is one
/// launch of `-ShinStoreDemoScene <id>`; the test waits for the scene's `store-demo-<id>` root anchor, lets the
/// layout and glass settle, and writes `XCUIScreen.main.screenshot()` to `<SHIN_STORE_OUT>/<id>.png`.
/// Nothing here touches a live host: the app itself mounts the demo fixtures, zero network.
final class Store130CaptureTests: XCTestCase {
    private var scenes: [String] {
        let raw = ProcessInfo.processInfo.environment["SHIN_STORE_SCENES"] ?? ""
        return raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private var outputDirectory: String {
        ProcessInfo.processInfo.environment["SHIN_STORE_OUT"] ?? ""
    }

    private var settle: TimeInterval {
        Double(ProcessInfo.processInfo.environment["SHIN_STORE_SETTLE"] ?? "") ?? 0.8
    }

    func testCaptureDemoScenes() throws {
        let ids = scenes
        let outDir = outputDirectory
        XCTAssertFalse(ids.isEmpty, "SHIN_STORE_SCENES is required (comma-separated scene ids)")
        XCTAssertFalse(outDir.isEmpty, "SHIN_STORE_OUT is required (a host directory for the raw PNGs)")
        try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

        for id in ids {
            if id == "iphone-lock" || id == "duo-lock" {
                try captureLockScreenLiveActivity(id: id, outDir: outDir)
                continue
            }
            let app = XCUIApplication()
            app.launchArguments += [
                "-ShinStoreDemoScene", id,
                "-AppleLanguages", "(en)",
                "-AppleLocale", "en_US",
            ]
            app.launch()

            let anchor = app.descendants(matching: .any).matching(identifier: "store-demo-\(id)").firstMatch
            XCTAssertTrue(anchor.waitForExistence(timeout: 30), "scene \(id) did not mount (store-demo-\(id) missing)")
            Thread.sleep(forTimeInterval: settle)

            let shot = XCUIScreen.main.screenshot()
            let url = URL(fileURLWithPath: outDir).appendingPathComponent("\(id).png")
            try shot.pngRepresentation.write(to: url)
            add(XCTAttachment(screenshot: shot))

            app.terminate()
        }
    }

    /// Launches `live-activity-lock` to start a real `TaskActivity`, backgrounds to Home, pulls down Cover Sheet
    /// (the real iOS Lock Screen), accepts any one-time "Allow" Live Activity prompt, and captures the screen.
    private func captureLockScreenLiveActivity(id: String, outDir: String) throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "-ShinStoreDemoScene", "live-activity-lock",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
        ]
        app.launch()
        let anchor = app.descendants(matching: .any).matching(identifier: "store-demo-live-activity-lock").firstMatch
        XCTAssertTrue(anchor.waitForExistence(timeout: 30), "live-activity-lock did not mount")
        Thread.sleep(forTimeInterval: 2.0)

        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1.5)

        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let top = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.01))
        let bottom = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.88))
        top.press(forDuration: 0.05, thenDragTo: bottom)
        Thread.sleep(forTimeInterval: 2.5)

        for label in ["Always Allow", "Allow"] {
            let button = springboard.buttons[label]
            if button.waitForExistence(timeout: 2.0) {
                button.tap()
                Thread.sleep(forTimeInterval: 2.0)
                break
            }
        }

        let shot = XCUIScreen.main.screenshot()
        let url = URL(fileURLWithPath: outDir).appendingPathComponent("\(id).png")
        try shot.pngRepresentation.write(to: url)
        add(XCTAttachment(screenshot: shot))
        app.terminate()
    }
}
