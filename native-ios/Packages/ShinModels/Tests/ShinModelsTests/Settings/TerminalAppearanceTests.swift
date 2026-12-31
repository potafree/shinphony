import XCTest
@testable import ShinModels

final class TerminalAppearanceTests: XCTestCase {
    func testDefaultsAreJetBrainsMono13BlockBlinking() {
        let appearance = TerminalAppearance()
        XCTAssertEqual(appearance.fontFamily, .jetBrainsMono)
        XCTAssertEqual(appearance.fontSize, 13)
        XCTAssertEqual(appearance.cursorStyle, .block)
        XCTAssertTrue(appearance.cursorBlink)
        XCTAssertEqual(TerminalAppearance.default, appearance)
        XCTAssertEqual(TerminalBundledFont.allCases.map(\.displayName), ["JetBrains Mono", "Hack", "Meslo LGS", "Fira Code"])
    }

    func testCodableRoundTripKeepsEveryField() throws {
        let appearance = TerminalAppearance(fontFamily: .firaCode, fontSize: 17.5, cursorStyle: .underline, cursorBlink: false,
                                            palette: .tokyoNight)
        let data = try JSONEncoder().encode(appearance)
        let object = try JSONSerialization.jsonObject(with: data) as! NSDictionary
        XCTAssertEqual(object, NSDictionary(dictionary: [
            "fontFamily": "Fira Code", "fontSize": 17.5, "cursorStyle": "underline", "cursorBlink": false,
            "palette": "tokyoNight",
        ]))
        XCTAssertEqual(try JSONDecoder().decode(TerminalAppearance.self, from: data), appearance)
        let empty = try JSONDecoder().decode(TerminalAppearance.self, from: Data("{}".utf8))
        XCTAssertEqual(empty, TerminalAppearance())
        XCTAssertEqual(empty.palette, .automatic, "a value saved before #721 reads as Automatic")
        let unknown = try JSONDecoder().decode(TerminalAppearance.self, from: Data(#"{"palette":"bogus"}"#.utf8))
        XCTAssertEqual(unknown.palette, .automatic)
    }

    func testFontSizeClampsToNineThroughTwentyFourInHalfSteps() throws {
        XCTAssertEqual(TerminalAppearance(fontSize: 3).fontSize, 9)
        XCTAssertEqual(TerminalAppearance(fontSize: 48).fontSize, 24)
        XCTAssertEqual(TerminalAppearance(fontSize: 13.3).fontSize, 13.5)
        XCTAssertEqual(TerminalAppearance(fontSize: 13.2).fontSize, 13)
        XCTAssertEqual(TerminalAppearance(fontSize: .nan).fontSize, 13)
        var appearance = TerminalAppearance()
        appearance.fontSize = 30
        XCTAssertEqual(appearance.fontSize, 24)
        let decoded = try JSONDecoder().decode(TerminalAppearance.self, from: Data(#"{"fontSize":8.6}"#.utf8))
        XCTAssertEqual(decoded.fontSize, 9)
        XCTAssertEqual(TerminalAppearance.fontSizeRange, 9 ... 24)
        XCTAssertEqual(TerminalAppearance.fontSizeStep, 0.5)
    }

    func testUnknownFontAndCursorNamesFallBackToDefaults() throws {
        let json = #"{"fontFamily":"Comic Mono","fontSize":15,"cursorStyle":"beam","cursorBlink":"yes"}"#
        let decoded = try JSONDecoder().decode(TerminalAppearance.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.fontFamily, .jetBrainsMono)
        XCTAssertEqual(decoded.fontSize, 15)
        XCTAssertEqual(decoded.cursorStyle, .block)
        XCTAssertTrue(decoded.cursorBlink)
        XCTAssertEqual(TerminalBundledFont(name: "Hack"), .hack)
        XCTAssertEqual(TerminalBundledFont(name: "nope"), .jetBrainsMono)
    }

    func testBundledFontsMapToTheRendererFamiliesAndResourceFiles() {
        XCTAssertEqual(TerminalBundledFont.allCases.map(\.rendererFamily), [.jetBrainsMono, .hack, .meslo, .firaCode])
        XCTAssertEqual(TerminalBundledFont.allCases.map(\.resourceName), [
            "JetBrainsMonoNerdFont-Regular", "HackNerdFont-Regular", "MesloLGSNerdFont-Regular", "FiraCodeNerdFont-Regular",
        ])
    }
}
