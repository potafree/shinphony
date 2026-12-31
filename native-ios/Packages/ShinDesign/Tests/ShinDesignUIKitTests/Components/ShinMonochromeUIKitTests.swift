#if canImport(UIKit)
import ShinDesign
import UIKit
import XCTest

/// D3 (monochrome): switches, selection and links use neutrals in the App appearances; terminal themes unchanged.
@MainActor
final class ShinMonochromeUIKitTests: XCTestCase {
    func testSwitchOnTrackIsTheTextColourInAppAppearances() {
        for theme in [ShinTheme.appLight, .appDark] {
            XCTAssertEqual(ShinSwitch(theme: theme, isOn: true).switchControl.onTintColor, theme.text.uiColor)
        }
        XCTAssertEqual(ShinSwitch(theme: .shinphonyDark, isOn: true).switchControl.onTintColor,
                       ShinTheme.shinphonyDark.accent.uiColor)
        XCTAssertNil(ShinSwitch(theme: .shinphonyDark, isOn: true).switchControl.thumbTintColor)
    }

    /// The thumb stays visible on the text-coloured track: on-accent while on, system white while off.
    func testSwitchThumbContrastsWithTheTrack() {
        for theme in [ShinTheme.appLight, .appDark] {
            let toggle = ShinSwitch(theme: theme, isOn: true)
            XCTAssertEqual(toggle.switchControl.thumbTintColor, theme.onAccent.uiColor)
            XCTAssertGreaterThanOrEqual(theme.onAccent.contrast(with: theme.switchOnTint), 4.5)
            toggle.tapForTesting()
            XCTAssertNil(toggle.switchControl.thumbTintColor)
        }
    }

    func testSelectedPillUsesSurfaceRaised() {
        for theme in [ShinTheme.appLight, .appDark] {
            let pill = ShinPillSegment(theme: theme, label: "Password", isSelected: true, onSelect: { _ in })
            let fills = ShinMonochromeUIKitTests.allViews(pill).compactMap(\.backgroundColor)
            XCTAssertTrue(fills.contains(theme.surfaceRaised.uiColor), "\(theme.isDark)")
        }
    }

    func testPrimaryButtonIsTheInverse() {
        for theme in [ShinTheme.appLight, .appDark] {
            let button = ShinPrimaryButton(theme: theme, title: "Continue")
            XCTAssertEqual(button.configuration?.background.backgroundColor, theme.text == theme.accent ? theme.text.uiColor : theme.accent.uiColor)
            XCTAssertEqual(button.configuration?.baseForegroundColor, theme.onAccent.uiColor)
        }
    }

    static func allViews(_ root: UIView) -> [UIView] {
        [root] + root.subviews.flatMap(allViews)
    }
}
#endif
