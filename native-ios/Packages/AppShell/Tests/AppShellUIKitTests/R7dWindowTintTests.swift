#if canImport(UIKit)
import AppShell
import ShinDesign
import UIKit
import XCTest

/// R7d (Duo run 4): the Add Computer sheet's Save rendered system blue. Presented controllers inherit the window's
/// tint, and the window had none. The window tint is the App accent (monochrome), resolved per light/dark.
@MainActor
final class R7dWindowTintTests: XCTestCase {
    private func resolved(_ color: UIColor?, dark: Bool) -> UIColor? {
        color?.resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
    }

    func testWindowTintIsTheAccentInBothAppearances() throws {
        // A window is a UIView; host tests cannot make a UIWindow (no NSApplication yet), so the root view stands in.
        let window = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        ShellAppearance.applyTint(to: window)
        for dark in [false, true] {
            let accent = ShellAppearance.uiTheme(dark: dark).accent.uiColor
            XCTAssertEqual(resolved(window.tintColor, dark: dark), resolved(accent, dark: dark), "dark=\(dark)")
            XCTAssertNotEqual(resolved(window.tintColor, dark: dark), resolved(.systemBlue, dark: dark))
        }
    }

    func testAPresentedSheetsBarButtonsInheritTheAccent() throws {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let window = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
            window.overrideUserInterfaceStyle = style
            ShellAppearance.applyTint(to: window)
            let editor = UIViewController()
            editor.navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Save", style: .done, target: nil, action: nil)
            let sheet = UINavigationController(rootViewController: editor)
            sheet.view.frame = window.bounds
            window.addSubview(sheet.view) // the sheet's view hierarchy, as a presentation would host it
            sheet.view.layoutIfNeeded()
            let dark = style == .dark
            let accent = resolved(ShellAppearance.uiTheme(dark: dark).accent.uiColor, dark: dark)
            XCTAssertEqual(resolved(sheet.navigationBar.tintColor, dark: dark), accent, "nav bar buttons, \(style.rawValue)")
            XCTAssertEqual(resolved(editor.view.tintColor, dark: dark), accent, "controls and links, \(style.rawValue)")
        }
    }
}
#endif
