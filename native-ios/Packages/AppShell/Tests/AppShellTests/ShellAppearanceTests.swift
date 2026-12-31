import AppShell
import ShinDesign
import XCTest

/// D3 (R1b): the UI gets the App appearance; terminal renderers keep the built-in palettes they used before.
final class ShellAppearanceTests: XCTestCase {
    func testAppAppearanceDrivesUIAndTerminalKeepsBuiltIns() {
        XCTAssertEqual(ShellAppearance.uiTheme(dark: true), ShinTheme.appDark)
        XCTAssertEqual(ShellAppearance.uiTheme(dark: false), ShinTheme.appLight)
        XCTAssertEqual(ShellAppearance.terminalTheme(dark: true), .shinphonyDark)
        XCTAssertEqual(ShellAppearance.terminalTheme(dark: false), .lightModern)
        XCTAssertEqual(ShellAppearance.uiTheme(dark: true).terminal, ShinTheme.shinphonyDark.terminal)
        XCTAssertEqual(ShellAppearance.uiTheme(dark: false).terminal, ShinTheme.lightModern.terminal)
        XCTAssertEqual(ShellAppearance.terminalTheme(for: .appDark), .shinphonyDark)
        XCTAssertEqual(ShellAppearance.terminalTheme(for: .appLight), .lightModern)
    }
}
