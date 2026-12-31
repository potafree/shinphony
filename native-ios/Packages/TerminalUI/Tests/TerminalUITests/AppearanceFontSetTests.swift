import CoreText
import ShinModels
import TerminalRenderer
@testable import TerminalUI
import XCTest

final class AppearanceFontSetTests: XCTestCase {
    func testAppearanceFontSetKeepsFamilySizeAndStyles() throws {
        for font in TerminalBundledFont.allCases {
            let fonts = try FontSet.forAppearance(TerminalAppearance(fontFamily: font, fontSize: 15), scale: 2)
            XCTAssertEqual(fonts.pixelSize, 30)
            let family = CTFontCopyFamilyName(fonts.styled([]).font) as String
            XCTAssertTrue(family.replacingOccurrences(of: " ", with: "")
                .hasPrefix(font.displayName.replacingOccurrences(of: " ", with: "")), "\(font) -> \(family)")
            let boldItalic = fonts.styled([.bold, .italic])
            let traits = CTFontGetSymbolicTraits(boldItalic.font)
            XCTAssertTrue(traits.contains(.traitBold) || boldItalic.syntheticBold)
            XCTAssertTrue(traits.contains(.traitItalic) || boldItalic.syntheticItalic)
        }
        XCTAssertEqual(try FontSet.forAppearance(TerminalAppearance(), scale: 3).pixelSize, 39)
    }

    func testConfigurationCarriesTheAppearance() {
        XCTAssertEqual(TerminalViewConfiguration().appearance, TerminalAppearance())
        let configured = TerminalViewConfiguration(appearance: TerminalAppearance(fontSize: 18))
        XCTAssertEqual(configured.appearance.fontSize, 18)
        XCTAssertEqual(TerminalAppearanceDiff(from: TerminalAppearance(), to: TerminalAppearance(cursorStyle: .bar)),
                       TerminalAppearanceDiff(fonts: false, cursor: true))
        XCTAssertEqual(TerminalAppearanceDiff(from: TerminalAppearance(), to: TerminalAppearance(fontFamily: .hack)),
                       TerminalAppearanceDiff(fonts: true, cursor: false))
        XCTAssertEqual(TerminalAppearance.cursorSequence(TerminalAppearance(cursorStyle: .underline, cursorBlink: false)), "\u{1b}[4 q")
        XCTAssertEqual(TerminalAppearance.cursorSequence(TerminalAppearance(cursorStyle: .bar, cursorBlink: true)), "\u{1b}[5 q")
        XCTAssertEqual(TerminalAppearance.cursorSequence(TerminalAppearance()), "\u{1b}[1 q")
    }
}
