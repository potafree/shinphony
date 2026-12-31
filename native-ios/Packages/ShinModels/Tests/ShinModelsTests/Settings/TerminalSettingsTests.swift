import XCTest
@testable import ShinModels

final class TerminalSettingsTests: XCTestCase {
    func testMapsTerminalAccessoryActionsToEscapeSequences() {
        XCTAssertEqual(TerminalAccessoryAction.defaultActions.map(\.label), ["Esc", "Tab", "Paste", "Attach", "Up", "Down", "Left", "Right", "Ctrl+C", "Ctrl+D", "Ctrl+Z", "Ctrl+L", "Backspace", "Home", "End", "Page Up", "Page Down", "tmux"])
        XCTAssertEqual(TerminalAccessoryAction.defaultPinnedActions, [.switcher, .voice, .enter])
        XCTAssertEqual(TerminalAccessoryAction.maxPinnedItems, 3)
        // The order before F1 (#751), still what the Dart app writes on reset.
        XCTAssertEqual(TerminalAccessoryAction.legacyDefaultActions.map(\.label), ["tmux", "Page Up", "Page Down", "Esc", "Tab", "Up", "Down", "Left", "Right", "Backspace", "Ctrl+C", "Ctrl+D", "Ctrl+Z", "Paste", "Ctrl+L", "Home", "End"])
        XCTAssertEqual(TerminalAccessoryAction.withRequiredDefaults([.escape]), [.tmux, .pageUp, .pageDown, .escape])
        let capped = TerminalAccessoryAction.withRequiredDefaults(TerminalAccessoryAction.allCases)
        XCTAssertEqual(capped.count, TerminalAccessoryAction.maxActiveItems)
        for required in TerminalAccessoryAction.requiredDefaultActions {
            XCTAssertTrue(capped.contains(required))
        }
        XCTAssertEqual(TerminalAccessoryAction.escape.sequence(), "\u{1b}")
        XCTAssertEqual(TerminalAccessoryAction.shiftTab.sequence(), "\u{1b}[Z")
        XCTAssertEqual(TerminalAccessoryAction.arrowUp.sequence(), "\u{1b}[A")
        XCTAssertEqual(TerminalAccessoryAction.f5.sequence(), "\u{1b}[15~")
        XCTAssertEqual(TerminalAccessoryAction.ctrlU.sequence(), "\u{15}")
        XCTAssertEqual(TerminalAccessoryAction.tmux.sequence(), "\u{02}[")
        XCTAssertEqual(TerminalAccessoryAction.tmux.sequence(tmuxPrefix: "ctrl+a"), "\u{01}[")
        XCTAssertEqual(TerminalAccessoryAction.tmux.sequence(tmuxPrefix: "^A"), "\u{01}[")
        XCTAssertEqual(TerminalAccessoryAction.tmux.sequence(tmuxPrefix: "esc"), "\u{1b}[")
        XCTAssertEqual(TerminalAccessoryAction.tmux.sequence(tmuxPrefix: "tab"), "\t[")
        XCTAssertEqual(TerminalAccessoryAction.tmux.sequence(tmuxPrefix: "none"), "")
        XCTAssertEqual(TerminalAccessoryAction.tmuxPrefixSequence("ctrl+a"), "\u{01}")
        XCTAssertEqual(TerminalAccessoryAction.commandModifier.label, "Cmd")
        XCTAssertEqual(TerminalAccessoryAction.commandModifier.sequence(), "")
        XCTAssertEqual(TerminalAccessoryAction.paste.sequence(), "")
        XCTAssertEqual(TerminalAccessoryAction.arrowLeft.modifiedSequence(TerminalShortcutModifiers(control: true)), "\u{1b}[1;5D")
        XCTAssertEqual(TerminalAccessoryAction.pageUp.modifiedSequence(TerminalShortcutModifiers(alt: true)), "\u{1b}[5;3~")
        XCTAssertEqual(TerminalAccessoryAction.shiftTab.modifiedSequence(TerminalShortcutModifiers()), "\u{1b}[Z")
        XCTAssertEqual(TerminalAccessoryAction.paste.modifiedSequence(TerminalShortcutModifiers(control: true)), nil)
        XCTAssertEqual(TerminalAccessoryAction.commandModifier.modifiedSequence(TerminalShortcutModifiers(meta: true)), nil)
        XCTAssertEqual(TerminalAccessoryAction.byName("ctrlC"), .ctrlC)
        XCTAssertEqual(TerminalAccessoryAction.byName("missing"), nil)
    }

    func testSpaceActionMetadataAndDefaultsPreserved() throws {
        let space = try XCTUnwrap(TerminalAccessoryAction.byName("space"), "Issue #1039: TerminalAccessoryAction.space must exist")
        XCTAssertEqual(space.rawValue, "space")
        XCTAssertEqual(space.label, "Space")
        XCTAssertEqual(space.sequence(), " ")
        XCTAssertEqual(space.shortcutKey, .space)
        XCTAssertEqual(space.intrinsicModifiers, TerminalShortcutModifiers())
        XCTAssertEqual(space.modifiedSequence(TerminalShortcutModifiers()), " ")
        XCTAssertEqual(space.modifiedSequence(TerminalShortcutModifiers(control: true)), "\u{00}")
        XCTAssertEqual(space.modifiedSequence(TerminalShortcutModifiers(alt: true)), "\u{1b} ")
        XCTAssertEqual(space.modifiedSequence(TerminalShortcutModifiers(control: true, alt: true)), "\u{1b}\u{00}")
        XCTAssertFalse(TerminalAccessoryAction.defaultActions.contains(space))
        XCTAssertFalse(TerminalAccessoryAction.legacyDefaultActions.contains(space))
        XCTAssertFalse(TerminalAccessoryAction.defaultPinnedActions.contains(space))
        XCTAssertFalse(TerminalAccessoryAction.requiredDefaultActions.contains(space))
    }

    func testNormalizesTerminalCustomActions() throws {
        let action = TerminalCustomAction(id: "macro-1", label: "  Build and restart production service  ", text: "make deploy", appendEnter: true).normalized()
        XCTAssertEqual(action.id, "macro-1")
        XCTAssertEqual(action.label, "Build and restart produc")
        XCTAssertEqual(action.inputText, "make deploy\r")
        let decoded = try JSONDecoder().decode(TerminalCustomAction.self, from: JSONEncoder().encode(action))
        XCTAssertEqual(decoded, action)
        let longAction = TerminalCustomAction(label: "Long", text: String(repeating: "x", count: TerminalCustomAction.maxTextLength + 1)).normalized()
        XCTAssertEqual(longAction.text.count, TerminalCustomAction.maxTextLength)
    }

    func testNormalizesTerminalCustomShortcutActions() throws {
        let action = TerminalCustomAction(id: "shortcut-1", label: "", kind: .shortcut, shortcutKey: .r, shortcutModifiers: TerminalShortcutModifiers(control: true)).normalized()
        XCTAssertEqual(action.label, "Ctrl+R")
        XCTAssertEqual(action.detail, "Ctrl+R")
        XCTAssertEqual(action.inputText, "\u{12}")
        let decoded = try JSONDecoder().decode(TerminalCustomAction.self, from: JSONEncoder().encode(action))
        XCTAssertEqual(decoded, action)
        let altLeft = TerminalCustomAction(label: "Word left", kind: .shortcut, shortcutKey: .arrowLeft, shortcutModifiers: TerminalShortcutModifiers(alt: true))
        XCTAssertEqual(altLeft.inputText, "\u{1b}[1;3D")
        let commandReverseSearch = TerminalCustomAction(label: "", kind: .shortcut, shortcutKey: .r, shortcutModifiers: TerminalShortcutModifiers(meta: true)).normalized()
        XCTAssertEqual(commandReverseSearch.label, "Cmd+R")
        XCTAssertEqual(commandReverseSearch.detail, "Cmd+R")
        XCTAssertEqual(commandReverseSearch.inputText, "\u{1b}r")
        let f5 = TerminalCustomAction(label: "Refresh", kind: .shortcut, shortcutKey: .f5, shortcutModifiers: TerminalShortcutModifiers())
        XCTAssertEqual(f5.inputText, "\u{1b}[15~")
        let oldJson = try SettingsTestHelpers.decode(TerminalCustomAction.self, "{\"id\":\"old-macro\",\"label\":\"Deploy\",\"text\":\"make deploy\",\"appendEnter\":true}")
        XCTAssertEqual(oldJson.kind, .text)
        XCTAssertEqual(oldJson.inputText, "make deploy\r")
        let originalCommandJson = try SettingsTestHelpers.decode(TerminalCustomAction.self, "{\"id\":\"original-command\",\"title\":\"Restart\",\"kind\":\"command\",\"commandContent\":\"systemctl restart app\",\"commandSendMode\":\"insertAndEnter\"}")
        XCTAssertEqual(originalCommandJson.label, "Restart")
        XCTAssertEqual(originalCommandJson.kind, .text)
        XCTAssertEqual(originalCommandJson.inputText, "systemctl restart app\r")
        let originalShortcutJson = try SettingsTestHelpers.decode(TerminalCustomAction.self, "{\"id\":\"original-shortcut\",\"title\":\"Literal Backtick\",\"kind\":\"shortcut\",\"shortcutKey\":\"backquote\",\"shortcutModifiers\":{\"control\":false,\"alternate\":true,\"command\":true,\"shift\":true}}")
        XCTAssertEqual(originalShortcutJson.shortcutKey, .backtick)
        XCTAssertEqual(originalShortcutJson.shortcutModifiers, TerminalShortcutModifiers(alt: true, shift: true, meta: true))
        XCTAssertEqual(originalShortcutJson.inputText, "\u{1b}~")
    }

    func testNormalizesTerminalCustomPasteActions() throws {
        let action = TerminalCustomAction(id: "paste-1", label: "", kind: .paste, text: "ignored", appendEnter: true).normalized()
        XCTAssertEqual(action.label, "Paste")
        XCTAssertEqual(action.detail, "Paste clipboard text")
        XCTAssertEqual(action.inputText, "")
        XCTAssertTrue(action.isRunnable)
        XCTAssertEqual(action.text, "")
        XCTAssertEqual(action.appendEnter, false)
        let decoded = try JSONDecoder().decode(TerminalCustomAction.self, from: JSONEncoder().encode(action))
        XCTAssertEqual(decoded, action)
    }

    func testSerializesBackgroundKeepaliveSettings() throws {
        let settings = BackgroundKeepAliveSettings(strategy: .pauseReading, scope: .pinned, notificationsEnabled: true)
        let encoded = try SettingsTestHelpers.encode(settings) as! NSDictionary
        XCTAssertEqual(encoded, NSDictionary(dictionary: ["strategy": "pauseReading", "scope": "pinned", "notificationsEnabled": true, "reconnectOnReturn": true]))
        let decoded = try JSONDecoder().decode(BackgroundKeepAliveSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded.strategy, .pauseReading)
        XCTAssertEqual(decoded.scope, .pinned)
        XCTAssertTrue(decoded.notificationsEnabled)
        let empty = try SettingsTestHelpers.decode(BackgroundKeepAliveSettings.self, "{}")
        XCTAssertEqual(empty.notificationsEnabled, false)
        XCTAssertEqual(BackgroundTerminalStrategy.byName("missing"), .readAndBuffer)
        XCTAssertEqual(BackgroundKeepAliveScope.byName("missing"), .mostRecent)
    }

    func testBackgroundKeepAliveDefaultsMatchDartDefaults() {
        let defaults = BackgroundKeepAliveSettings()
        XCTAssertEqual(defaults.strategy, .readAndBuffer)
        XCTAssertEqual(defaults.scope, .mostRecent)
        XCTAssertEqual(defaults.notificationsEnabled, false)
        XCTAssertEqual(defaults.reconnectOnReturn, true)
    }

    func testSerializesTerminalAppearanceSettings() throws {
        let settings = TerminalAppearanceSettings(theme: .green, fontSize: 10, fontFamily: .firaCode, displayFrameRate: 15)
        let encoded = try SettingsTestHelpers.encode(settings) as! NSDictionary
        XCTAssertEqual(encoded, NSDictionary(dictionary: ["theme": "green", "fontSize": 10.0, "fontFamily": "firaCode", "displayFrameRate": 15]))
        let decoded = try SettingsTestHelpers.decode(TerminalAppearanceSettings.self, "{\"theme\":\"solarizedDark\",\"fontSize\":100,\"fontFamily\":\"jetBrainsMono\",\"displayFrameRate\":60}")
        XCTAssertEqual(decoded.theme, .solarizedDark)
        XCTAssertEqual(decoded.fontSize, TerminalAppearanceSettings.maxFontSize)
        XCTAssertEqual(decoded.fontFamily, .jetBrainsMono)
        XCTAssertEqual(decoded.displayFrameRate, 60)
        XCTAssertEqual(decoded.fontFamily.flutterFamily, "JetBrainsMonoNerd")
        XCTAssertEqual(TerminalColorTheme.byName("missing"), .system)
        XCTAssertEqual(TerminalFontFamily.byName("missing"), .system)
        XCTAssertEqual(TerminalAppearanceSettings(displayFrameRate: 17).normalized().displayFrameRate, TerminalAppearanceSettings.defaultDisplayFrameRate)
        XCTAssertEqual(TerminalAppearanceSettings().fontSize, 13.0)
        XCTAssertEqual(TerminalAppearanceSettings(fontSize: 1).normalized().fontSize, TerminalAppearanceSettings.minFontSize)
    }
}
