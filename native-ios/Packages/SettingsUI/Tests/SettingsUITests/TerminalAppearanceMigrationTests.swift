import Foundation
import ShinModels
import ShinStore
import XCTest
@testable import SettingsUI

/// #721: the first native load seeds `shinphony.terminalAppearance.v1` from the Flutter U12/U13 keys, read-only.
@MainActor
final class TerminalAppearanceMigrationTests: XCTestCase {
    static let u13 = "flutter.shinphony.terminalAppearanceSettings.v1"
    static let workspaceTheme = "flutter.shinphony.workspaceTheme.v1"
    static let systemThemes = "flutter.shinphony.systemWorkspaceThemes.v1"
    static let native = "flutter.shinphony.terminalAppearance.v1"

    /// The NR-81 upgrade data (#721): 1.2.11 with font size 15 and the Nord workspace theme.
    static let upgradeValues: [String: DefaultsValue] = [
        u13: .string(#"{"theme":"system","fontSize":15.0,"fontFamily":"system","displayFrameRate":30}"#),
        workspaceTheme: .string("nord"),
        systemThemes: .string(#"{"enabled":false,"light":"solarizedLight","dark":"shinphonyDark"}"#),
    ]

    private func load(_ backend: InMemoryDefaultsBackend) async -> TerminalAppearance {
        await DefaultsTerminalAppearanceStore(store: DefaultsStore(backend: backend)).loadTerminalAppearance()
    }

    func testSeedsTheFontSizeFromTheFlutterU13Settings() async {
        let appearance = await load(InMemoryDefaultsBackend(values: [
            Self.u13: .string(#"{"theme":"system","fontSize":15.0,"fontFamily":"system","displayFrameRate":30}"#),
        ]))
        XCTAssertEqual(appearance.fontSize, 15)
        XCTAssertEqual(appearance.fontFamily, TerminalAppearance.defaultFontFamily, "system family maps to the default font")
    }

    func testClampsTheSeededFontSizeToTheNativeRange() async {
        let appearance = await load(InMemoryDefaultsBackend(values: [
            Self.u13: .string(#"{"theme":"system","fontSize":30.0,"fontFamily":"hack","displayFrameRate":30}"#),
        ]))
        XCTAssertEqual(appearance.fontSize, TerminalAppearance.fontSizeRange.upperBound)
        XCTAssertEqual(appearance.fontFamily, .hack)
    }

    func testWorkspaceThemeNordSeedsTheNordPalette() async {
        let appearance = await load(InMemoryDefaultsBackend(values: Self.upgradeValues))
        XCTAssertEqual(appearance.palette, .nord)
        XCTAssertEqual(appearance.fontSize, 15)
    }

    func testEachFlutterWorkspaceThemeMapsToItsPalette() {
        let cases: [(String, TerminalPaletteChoice)] = [
            ("nord", .nord), ("shinphonyDark", .shinphonyDark), ("solarizedLight", .solarizedLight),
            ("lightModern", .automatic), ("bogus", .automatic),
        ]
        for (name, expected) in cases {
            XCTAssertEqual(TerminalAppearance.migrated(terminalSettings: nil, workspaceTheme: name, systemThemes: nil).palette,
                           expected, name)
        }
    }

    func testU13PresetIsUsedWhenNoWorkspaceThemeIsPinned() {
        func palette(_ theme: TerminalColorTheme) -> TerminalPaletteChoice {
            TerminalAppearance.migrated(
                terminalSettings: TerminalAppearanceSettings(theme: theme), workspaceTheme: nil, systemThemes: nil).palette
        }
        XCTAssertEqual(palette(.solarizedDark), .solarizedDark)
        XCTAssertEqual(palette(.system), .automatic)
        XCTAssertEqual(palette(.green), .automatic, "unknown to native: Automatic")
    }

    func testFollowingTheSystemThemesSeedsAutomatic() {
        let appearance = TerminalAppearance.migrated(
            terminalSettings: nil, workspaceTheme: "nord", systemThemes: SystemWorkspaceThemes(enabled: true))
        XCTAssertEqual(appearance.palette, .automatic)
    }

    func testUnknownOrAbsentFlutterValuesSeedAutomatic() async {
        let unknown = await load(InMemoryDefaultsBackend(values: [
            Self.workspaceTheme: .string("bogus"),
            Self.u13: .string(#"{"theme":"green","fontSize":13.0}"#),
        ]))
        XCTAssertEqual(unknown.palette, .automatic)
        let fresh = await load(InMemoryDefaultsBackend())
        XCTAssertEqual(fresh, TerminalAppearance())
    }

    func testAPresentNativeValueIsNotOverwritten() async {
        var values = Self.upgradeValues
        values[Self.native] = .string(#"{"fontFamily":"Hack","fontSize":18,"cursorStyle":"bar","cursorBlink":true}"#)
        let backend = InMemoryDefaultsBackend(values: values)
        let appearance = await load(backend)
        XCTAssertEqual(appearance.fontSize, 18)
        XCTAssertEqual(appearance.fontFamily, .hack)
        XCTAssertEqual(appearance.palette, .automatic, "a native value without a palette stays Automatic")
        let after = await backend.snapshot()
        XCTAssertEqual(after[Self.native], values[Self.native])
        let mutations = await backend.mutationCount
        XCTAssertEqual(mutations, 0)
    }

    func testSeedsOnceThenTheNativeValueWins() async {
        let backend = InMemoryDefaultsBackend(values: Self.upgradeValues)
        _ = await load(backend)
        let seeded = await backend.snapshot()[Self.native]
        XCTAssertNotNil(seeded, "the seed is stored in the native key")
        let model = TerminalAppearanceSettingsModel(
            store: DefaultsTerminalAppearanceStore(store: DefaultsStore(backend: backend)))
        await model.load()
        model.setFontSize(17)
        await model.flush()
        let again = await load(backend)
        XCTAssertEqual(again.fontSize, 17)
        XCTAssertEqual(again.palette, .nord)
    }

    func testTheFlutterKeysRawBytesAreUnchangedAfterLoad() async {
        let backend = InMemoryDefaultsBackend(values: Self.upgradeValues)
        _ = await load(backend)
        let after = await backend.snapshot()
        for (key, value) in Self.upgradeValues {
            XCTAssertEqual(after[key], value, key)
        }
        XCTAssertEqual(Set(after.keys), Set(Self.upgradeValues.keys).union([Self.native]), "only the native key is added")
    }
}
