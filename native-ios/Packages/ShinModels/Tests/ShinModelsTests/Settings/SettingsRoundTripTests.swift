import Foundation
import XCTest
@testable import ShinModels

final class SettingsRoundTripTests: XCTestCase {
    func fixtureData(_ relative: String) throws -> Data {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<7 {
            url = url.deletingLastPathComponent()
        }
        return try Data(contentsOf: url.appendingPathComponent("native/migration_fixtures").appendingPathComponent(relative))
    }

    func testU11AppColorModeSampleRoundTrips() throws {
        let data = try fixtureData("valid/U11-shinphony.appColorMode.v1.json")
        let stored = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let decoded = AppColorMode.byName(stored)
        XCTAssertEqual(decoded, .dark)
        XCTAssertEqual(decoded.rawValue, stored)
        XCTAssertEqual(AppColorMode.byName("missing"), .system)
    }

    func testU12SystemWorkspaceThemesSampleRoundTrips() throws {
        let data = try fixtureData("valid/U12-shinphony.systemWorkspaceThemes.v1.json")
        let decoded = try JSONDecoder().decode(SystemWorkspaceThemes.self, from: data)
        XCTAssertEqual(decoded, SystemWorkspaceThemes(enabled: true, light: .solarizedLight, dark: .nord))
        XCTAssertTrue(SettingsTestHelpers.structurallyEqual(try SettingsTestHelpers.jsonObject(data), try SettingsTestHelpers.encode(decoded)))
        let themeData = try fixtureData("valid/U12-shinphony.workspaceTheme.v1.json")
        let storedTheme = String(decoding: themeData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let theme = WorkspaceTheme.byName(storedTheme)
        XCTAssertEqual(theme, .nord)
        XCTAssertEqual(theme?.rawValue, storedTheme)
        XCTAssertTrue(theme?.isDark == true)
        XCTAssertEqual(WorkspaceTheme.byName("missing"), nil)
    }

    func testU13TerminalAppearanceSettingsSampleRoundTrips() throws {
        let data = try fixtureData("valid/U13-shinphony.terminalAppearanceSettings.v1.json")
        let decoded = try JSONDecoder().decode(TerminalAppearanceSettings.self, from: data)
        XCTAssertTrue(SettingsTestHelpers.structurallyEqual(try SettingsTestHelpers.jsonObject(data), try SettingsTestHelpers.encode(decoded)))
    }

    func testU14TerminalAccessoryActionsSampleRoundTrips() throws {
        let data = try fixtureData("valid/U14-shinphony.terminalAccessoryActions.v1.json")
        let decoded = try JSONDecoder().decode([TerminalAccessoryAction].self, from: data)
        XCTAssertEqual(decoded, [.escape, .ctrlC, .arrowUp, .tab])
        XCTAssertTrue(SettingsTestHelpers.structurallyEqual(try SettingsTestHelpers.jsonObject(data), try SettingsTestHelpers.encode(decoded)))
    }

    func testU15TerminalCustomActionsSampleRoundTrips() throws {
        let data = try fixtureData("valid/U15-shinphony.terminalCustomActions.v1.json")
        let decoded = try JSONDecoder().decode([TerminalCustomAction].self, from: data)
        XCTAssertEqual(decoded.count, 2)
        XCTAssertTrue(SettingsTestHelpers.structurallyEqual(try SettingsTestHelpers.jsonObject(data), try SettingsTestHelpers.encode(decoded)))
    }

    func testU16BackgroundKeepAliveSettingsSampleRoundTrips() throws {
        let data = try fixtureData("valid/U16-shinphony.backgroundKeepAliveSettings.v1.json")
        let decoded = try JSONDecoder().decode(BackgroundKeepAliveSettings.self, from: data)
        XCTAssertTrue(SettingsTestHelpers.structurallyEqual(try SettingsTestHelpers.jsonObject(data), try SettingsTestHelpers.encode(decoded)))
    }

    func testU17FilesRootHistorySampleRoundTrips() throws {
        let data = try fixtureData("valid/U17-shinphony.filesRootHistory.v1.json")
        let decoded = try JSONDecoder().decode(FilesRootHistory.self, from: data)
        XCTAssertEqual(Set(decoded.rootsByServer.keys), ["00000000-0000-4000-8000-000000000001"])
        let roots = try XCTUnwrap(decoded.rootsByServer["00000000-0000-4000-8000-000000000001"])
        XCTAssertEqual(roots.count, 2)
        let home = try XCTUnwrap(roots.last)
        XCTAssertTrue(home.hasPrefix("/home/"))
        XCTAssertEqual(roots.first, home + "/work")
        XCTAssertTrue(SettingsTestHelpers.structurallyEqual(try SettingsTestHelpers.jsonObject(data), try SettingsTestHelpers.encode(decoded)))
    }

    func testU18AttachmentQualitySampleRoundTrips() throws {
        let data = try fixtureData("valid/U18-shinphony.attachmentQuality.v1.json")
        let stored = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let decoded = AttachmentQuality.byName(stored)
        XCTAssertEqual(decoded, .original)
        XCTAssertEqual(decoded.rawValue, stored)
        XCTAssertEqual(AttachmentQuality.byName("missing"), .smaller)
        XCTAssertEqual(AttachmentQuality.byName("original"), .original)
    }

    func testU19VoiceSettingsSampleRoundTrips() throws {
        let data = try fixtureData("valid/U19-voice_settings.v1.json")
        let decoded = try JSONDecoder().decode(VoiceSettings.self, from: data)
        XCTAssertTrue(SettingsTestHelpers.structurallyEqual(try SettingsTestHelpers.jsonObject(data), try SettingsTestHelpers.encode(decoded)))
    }
}
