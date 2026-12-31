import XCTest
@testable import ShinModels

final class VoiceAndMiscSettingsTests: XCTestCase {
    func testVoiceSettingsDefaultsAndPublicJSONExcludeKeys() throws {
        let settings = VoiceSettings(openAiKey: "secret-openai", bailianKey: "secret-bailian")
        XCTAssertEqual(settings.engine, .apple)
        XCTAssertEqual(settings.language, "auto")
        XCTAssertEqual(settings.defaultStyleId, "raw")
        XCTAssertEqual(settings.defaultStyle.id, "raw")
        XCTAssertFalse(settings.engineConfigured && settings.openAiKey.isEmpty)
        let encoded = try SettingsTestHelpers.encode(settings) as! NSDictionary
        XCTAssertEqual(encoded["v"] as? NSNumber, 1)
        XCTAssertEqual(encoded["engine"] as? String, "apple")
        XCTAssertNil(encoded["openAiKey"])
        XCTAssertNil(encoded["bailianKey"])
        XCTAssertNil(encoded["sonioxKey"])
        XCTAssertNil(encoded["postKey"])
        XCTAssertEqual(settings.secretKeys, ["openAi": "secret-openai", "bailian": "secret-bailian", "soniox": "", "post": ""])
    }

    func testVoiceSettingsFromStoredFallsBackAndFiltersStyles() throws {
        let json = "{\"engine\":\"missing\",\"language\":\"xx-YY\",\"openAiBaseUrl\":\" \",\"customStyles\":[{\"id\":\"\",\"name\":\"Bad\",\"prompt\":\"x\"},{\"id\":\"ok\",\"name\":\"  Neat  \",\"prompt\":\"p\"},{\"id\":\"noname\",\"name\":\"\",\"prompt\":\"p\"}],\"postEnabled\":true,\"skipPreview\":true}"
        let decoded = try SettingsTestHelpers.decode(VoiceSettings.self, json)
        XCTAssertEqual(decoded.engine, .apple)
        XCTAssertEqual(decoded.language, "auto")
        XCTAssertEqual(decoded.openAiBaseUrl, VoiceSettings.defaultOpenAiBaseUrl)
        XCTAssertEqual(decoded.customStyles.map(\.id), ["ok"])
        XCTAssertEqual(decoded.customStyles.first?.name, "Neat")
        XCTAssertTrue(decoded.postEnabled)
        XCTAssertTrue(decoded.skipPreview)
        XCTAssertEqual(decoded.styles.count, VoiceSettings.builtInStyles.count + 1)
        XCTAssertEqual(decoded.availableStyles.map(\.id), ["raw"])
    }

    func testVoiceSettingsConfiguredChecks() {
        XCTAssertTrue(VoiceSettings().engineConfigured)
        XCTAssertFalse(VoiceSettings(engine: .openAiCompatible).engineConfigured)
        XCTAssertTrue(VoiceSettings(engine: .openAiCompatible, openAiKey: "k").engineConfigured)
        XCTAssertTrue(VoiceSettings(engine: .bailian, bailianKey: "k").engineConfigured)
        XCTAssertTrue(VoiceSettings(engine: .soniox, sonioxKey: "k").engineConfigured)
        XCTAssertFalse(VoiceSettings(postEnabled: true).postConfigured)
        XCTAssertTrue(VoiceSettings(postEnabled: true, postKey: "k").postConfigured)
        XCTAssertEqual(VoiceEngine.openAiCompatible.label, "OpenAI compatible")
        XCTAssertTrue(VoiceEngine.soniox.needsKey)
        XCTAssertFalse(VoiceEngine.apple.needsKey)
    }

    func testFilesRootHistoryNormalizesAndRecordsMostRecentFirst() {
        var history = FilesRootHistory(rootsByServer: ["  server-1  ": ["/home/alice/work/", "/home/alice/work", "/home/alice/"], " ": ["/ignored"], "server-2": []])
        XCTAssertEqual(history.rootsByServer, ["server-1": ["/home/alice/work", "/home/alice"]])
        history = history.recording(serverId: "server-1", rootPath: "/srv/new/")
        XCTAssertEqual(history.rootsByServer["server-1"], ["/srv/new", "/home/alice/work", "/home/alice"])
        XCTAssertEqual(history.mostRecentRoot(forServer: "server-1"), "/srv/new")
        XCTAssertEqual(history.roots(forServer: "missing"), [])
        XCTAssertEqual(history.mostRecentRoot(forServer: "missing"), nil)
        let capped = FilesRootHistory(rootsByServer: ["s": ["/1", "/2", "/3", "/4", "/5", "/6", "/7"]]).normalized()
        XCTAssertEqual(capped.rootsByServer["s"]?.count, FilesRootHistory.maxRootsPerServer)
        let dot = FilesRootHistory(rootsByServer: ["s": ["."]]).normalized()
        XCTAssertEqual(dot.rootsByServer["s"], ["."])
    }

    func testSystemWorkspaceThemesNormalizedKeepsDarkOutOfLightSlot() {
        let swapped = SystemWorkspaceThemes(enabled: false, light: .nord, dark: .solarizedLight).normalized()
        XCTAssertEqual(swapped.light, .solarizedLight)
        XCTAssertEqual(swapped.dark, .shinphonyDark)
        XCTAssertEqual(WorkspaceTheme.lightModern.label, "VS Code Light Modern")
        XCTAssertTrue(WorkspaceTheme.shinphonyDark.isBuiltIn)
        XCTAssertFalse(WorkspaceTheme.lightModern.isBuiltIn)
        XCTAssertEqual(AppColorMode.byName("light"), .light)
        XCTAssertEqual(AppColorMode.byName("dark"), .dark)
    }

    func testTerminalShortcutKeySequencesAndModifierCodes() {
        XCTAssertEqual(TerminalShortcutModifiers(control: true, alt: true, shift: true, meta: true).xtermModifierCode, 16)
        XCTAssertEqual(TerminalShortcutModifiers().displayLabel("R"), "R")
        XCTAssertEqual(TerminalShortcutModifiers(control: true).displayLabel("R"), "Ctrl+R")
        XCTAssertEqual(TerminalShortcutKey.digit1.sequence(TerminalShortcutModifiers(shift: true)), "!")
        XCTAssertEqual(TerminalShortcutKey.space.sequence(TerminalShortcutModifiers(control: true)), "\u{00}")
        XCTAssertEqual(TerminalShortcutKey.arrowUp.sequence(TerminalShortcutModifiers(control: true)), "\u{1b}[1;5A")
        XCTAssertEqual(TerminalShortcutKey.f1.sequence(TerminalShortcutModifiers(alt: true)), "\u{1b}[1;3P")
        XCTAssertEqual(TerminalShortcutKey.tab.sequence(TerminalShortcutModifiers(shift: true)), "\u{1b}[Z")
        XCTAssertEqual(TerminalShortcutKey.byName("backquote"), .backtick)
        XCTAssertEqual(TerminalShortcutKey.byName("missing"), nil)
        XCTAssertEqual(TerminalCustomActionKind.text.label, "Text Macro")
        XCTAssertEqual(TerminalCustomActionKind.byName("paste"), .paste)
    }
}
