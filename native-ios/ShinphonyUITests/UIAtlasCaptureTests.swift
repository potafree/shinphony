import XCTest

/// #891: Captures deterministic Page Map UI Visual Atlas scenes (`DebugAtlasScenes`) as raw PNGs.
///
/// `tool/ui_atlas.py --mode sim` (Astra only) sets `SHIN_ATLAS_SCENES`, `SHIN_ATLAS_OUT`, and optionally
/// `SHIN_ATLAS_ORIENTATION` (`portrait` | `landscape`) and `SHIN_ATLAS_SETTLE`. Each scene launches the app
/// with `-ShinAtlasScene <id>`, waits for the `atlas-scene-<id>` anchor, settles, and writes
/// `<SHIN_ATLAS_OUT>/<id>.png`. Zero network, zero real hosts.
final class UIAtlasCaptureTests: XCTestCase {
    private var scenes: [String] {
        let raw = ProcessInfo.processInfo.environment["SHIN_ATLAS_SCENES"] ?? ""
        return raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private var outputDirectory: String {
        ProcessInfo.processInfo.environment["SHIN_ATLAS_OUT"] ?? ""
    }

    private var settle: TimeInterval {
        Double(ProcessInfo.processInfo.environment["SHIN_ATLAS_SETTLE"] ?? "") ?? 0.8
    }

    private var orientation: String {
        (ProcessInfo.processInfo.environment["SHIN_ATLAS_ORIENTATION"] ?? "portrait").lowercased()
    }

    func testCaptureAtlasScenes() throws {
        let ids = scenes
        let outDir = outputDirectory
        XCTAssertFalse(ids.isEmpty, "SHIN_ATLAS_SCENES is required (comma-separated scene ids)")
        XCTAssertFalse(outDir.isEmpty, "SHIN_ATLAS_OUT is required (host directory for raw PNGs)")
        try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

        XCUIDevice.shared.orientation = orientation == "landscape" ? .landscapeLeft : .portrait

        for id in ids {
            let app = XCUIApplication()
            app.launchArguments += [
                "-ShinAtlasScene", id,
                "-AppleLanguages", "(en)",
                "-AppleLocale", "en_US",
            ]
            app.launch()

            let anchor = app.descendants(matching: .any).matching(identifier: "atlas-scene-\(id)").firstMatch
            XCTAssertTrue(anchor.waitForExistence(timeout: 30), "atlas scene \(id) did not mount (atlas-scene-\(id) missing)")
            Thread.sleep(forTimeInterval: settle)

            let shot = XCUIScreen.main.screenshot()
            let url = URL(fileURLWithPath: outDir).appendingPathComponent("\(id).png")
            try shot.pngRepresentation.write(to: url)
            add(XCTAttachment(screenshot: shot))

            app.terminate()
        }
    }
}
