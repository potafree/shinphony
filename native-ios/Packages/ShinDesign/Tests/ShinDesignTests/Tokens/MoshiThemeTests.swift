import Foundation
import XCTest
@testable import ShinDesign

final class MoshiThemeTests: XCTestCase {
    private func fixtureCases() throws -> [[String: Any]] {
        let url = Bundle.module.url(forResource: "moshi_fixture", withExtension: "json")!
        let data = try Data(contentsOf: url)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap(object["cases"] as? [[String: Any]])
    }

    func testMoshiV1DerivesSurfacesWithinDeltaE1() throws {
        let cases = try fixtureCases()
        XCTAssertGreaterThanOrEqual(cases.count, 5)
        var comparisons = 0
        for entry in cases {
            let input = try XCTUnwrap(entry["input"] as? [String: Any])
            let expected = try XCTUnwrap(entry["expected"] as? [String: Any])
            let theme = try ShinMoshiTheme.importTheme(jsonObject: input)
            let frame = try XCTUnwrap(ShinColor(css: try XCTUnwrap(expected["frame"] as? String)))
            let raised = try XCTUnwrap(ShinColor(css: try XCTUnwrap(expected["raised"] as? String)))
            let hairline = try XCTUnwrap(expected["hairline"] as? [Any])
            XCTAssertLessThanOrEqual(theme.frame.deltaE(to: frame), 1.0, entry["name"] as? String ?? "?")
            XCTAssertLessThanOrEqual(theme.raised.deltaE(to: raised), 1.0, entry["name"] as? String ?? "?")
            comparisons += 2
            let comps = try XCTUnwrap(hairline.compactMap { $0 as? NSNumber }.map { $0.doubleValue }, entry["name"] as? String ?? "hairline")
            XCTAssertEqual(comps.count, 4)
            XCTAssertEqual(theme.hairline.alpha, comps[3], accuracy: 0.001)
            let expectedHairline = ShinColor(red: comps[0], green: comps[1], blue: comps[2], alpha: comps[3])
            let a = theme.hairline.composited(over: theme.canvas)
            let b = expectedHairline.composited(over: theme.canvas)
            XCTAssertLessThanOrEqual(a.deltaE(to: b), 1.0)
            comparisons += 1
            XCTAssertEqual(theme.terminal.ansi.count, 16)
            XCTAssertEqual(theme.accent, theme.terminal.cursor)
        }
        XCTAssertEqual(comparisons, cases.count * 3)
    }

    func testMoshiV1RejectsMissingMode() {
        XCTAssertThrowsError(try ShinMoshiTheme.importTheme(jsonObject: ["v": 1, "colors": ["background": "#000000", "foreground": "#ffffff"]])) { error in
            XCTAssertEqual(error as? ShinMoshiError, .missingMode)
        }
    }

    func testMoshiV1RejectsUnknownModeAndVersion() {
        let base: [String: Any] = ["v": 1, "mode": "sepia", "colors": ["background": "#000000", "foreground": "#ffffff"]]
        XCTAssertThrowsError(try ShinMoshiTheme.importTheme(jsonObject: base)) { error in
            XCTAssertEqual(error as? ShinMoshiError, .invalidMode("sepia"))
        }
        let v2: [String: Any] = ["v": 2, "mode": "dark", "colors": ["background": "#000000", "foreground": "#ffffff"]]
        XCTAssertThrowsError(try ShinMoshiTheme.importTheme(jsonObject: v2)) { error in
            XCTAssertEqual(error as? ShinMoshiError, .unsupportedVersion(2))
        }
    }

    func testMoshiV1RejectsMissingAndInvalidColors() {
        XCTAssertThrowsError(try ShinMoshiTheme.importTheme(jsonObject: ["v": 1, "mode": "dark", "colors": ["foreground": "#ffffff"]])) { error in
            XCTAssertEqual(error as? ShinMoshiError, .missingColor("background"))
        }
        XCTAssertThrowsError(try ShinMoshiTheme.importTheme(jsonObject: ["v": 1, "mode": "dark", "colors": ["background": "banana", "foreground": "#ffffff"]])) { error in
            XCTAssertEqual(error as? ShinMoshiError, .invalidColor("background"))
        }
    }
}
