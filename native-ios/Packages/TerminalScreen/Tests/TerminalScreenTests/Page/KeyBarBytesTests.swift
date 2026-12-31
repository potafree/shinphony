import Foundation
import ShinModels
import TerminalCore
import TerminalUI
import XCTest
@testable import TerminalScreen

@MainActor
final class KeyBarBytesTests: XCTestCase {
    private static let goldenKey: [TerminalAccessoryAction: (key: String, mods: Int)] = [
        .escape: ("escape", 0), .tab: ("tab", 0), .shiftTab: ("tab", 1), .enter: ("enter", 0),
        .backspace: ("backspace", 0), .delete: ("delete", 0), .insert: ("insert", 0), .home: ("home", 0),
        .end: ("end", 0), .pageUp: ("pageUp", 0), .pageDown: ("pageDown", 0), .arrowUp: ("arrowUp", 0),
        .arrowDown: ("arrowDown", 0), .arrowLeft: ("arrowLeft", 0), .arrowRight: ("arrowRight", 0),
        .f1: ("f1", 0), .f2: ("f2", 0), .f3: ("f3", 0), .f4: ("f4", 0), .f5: ("f5", 0), .f6: ("f6", 0),
        .f7: ("f7", 0), .f8: ("f8", 0), .f9: ("f9", 0), .f10: ("f10", 0), .f11: ("f11", 0), .f12: ("f12", 0),
        .ctrlA: ("keyA", 2), .ctrlC: ("keyC", 2), .ctrlZ: ("keyZ", 2),
    ]
    private static let tableOnly: [TerminalAccessoryAction] = [.ctrlD, .ctrlL, .ctrlE, .ctrlK, .ctrlU]
    private static let appActions: [TerminalAccessoryAction] = [.paste, .tmux, .space]

    private static let latches: [(mods: Int, items: [LockableModifier])] = [
        (0, []), (2, [.control]), (4, [.alt]), (6, [.control, .alt]),
    ]

    private func pageBytes(_ action: TerminalAccessoryAction, latched: [LockableModifier], mode: String) throws -> [UInt8] {
        let controller = try makeController(cols: 80, rows: 24)
        controller.feed(Data(try XCTUnwrap(KeyFixtures.modeSetup[mode]).utf8))
        let sent = SentBytes()
        controller.onSend = { sent.writes.append($0) }
        let keys = KeyBarInput(controller: controller)
        var now: TimeInterval = 100
        keys.clock = {
            now += 1
            return now
        }
        for modifier in latched { keys.press(.modifier(modifier)) }
        keys.press(.action(action))
        return sent.bytes
    }

    func testEveryKeyBarKeyMatchesTheXtermGoldenOrItsRecordedLibghosttyDifference() throws {
        let golden = try KeyFixtures.golden()
        let differences = Set(String(decoding: try KeyFixtures.data("key_differences.txt"), as: UTF8.self)
            .split(separator: "\n").map(String.init))
        var compared = 0
        var unexplained: [String] = []
        for entry in try XCTUnwrap(golden["keys"] as? [[String: Any]]) {
            let name = entry["key"] as! String
            let mode = entry["mode"] as! String
            let outputs = entry["out"] as! [String?]
            for (action, golden) in Self.goldenKey where golden.key == name {
                for latch in Self.latches {
                    let mods = golden.mods | latch.mods
                    let ghostty = KeyFixtures.hex(try pageBytes(action, latched: latch.items, mode: mode))
                    let xterm = outputs[mods]
                    compared += 1
                    if (xterm ?? "") == ghostty { continue }
                    let modNames = [mods & 1 != 0 ? "shift" : nil, mods & 2 != 0 ? "ctrl" : nil, mods & 4 != 0 ? "alt" : nil]
                        .compactMap { $0 }.joined(separator: "+")
                    let line = "\(entry["platform"]!) \(mode) \(name)\(modNames.isEmpty ? "" : "+\(modNames)"): xterm \(KeyFixtures.show(xterm)) ghostty \(KeyFixtures.show(ghostty.isEmpty ? nil : ghostty))"
                    if !differences.contains(line) { unexplained.append("\(action.rawValue): \(line)") }
                }
            }
        }
        XCTAssertEqual(compared, Self.goldenKey.count * 6 * 2 * Self.latches.count)
        XCTAssertEqual(unexplained, [])
    }

    func testControlLettersOutsideTheGoldenSendTheKeyTableBytes() throws {
        for action in Self.tableOnly {
            let plain = try pageBytes(action, latched: [], mode: "default")
            XCTAssertEqual(String(decoding: plain, as: UTF8.self), action.sequence(), action.rawValue)
            let withControl = try pageBytes(action, latched: [.control], mode: "default")
            XCTAssertEqual(String(decoding: withControl, as: UTF8.self), action.sequence(), action.rawValue)
            let withAlt = try pageBytes(action, latched: [.alt], mode: "default")
            XCTAssertEqual(String(decoding: withAlt, as: UTF8.self),
                           action.modifiedSequence(TerminalShortcutModifiers(alt: true)), action.rawValue)
        }
    }

    func testEveryKeyOfTheFullSetIsCoveredByABytesCase() {
        let covered = Set(Self.goldenKey.keys).union(Self.tableOnly).union(Self.appActions)
        let actions = KeyBarItem.fullSet.compactMap { item -> TerminalAccessoryAction? in
            if case let .action(action) = item { return action }
            return nil
        }
        XCTAssertEqual(actions.count, TerminalAccessoryAction.allCases.filter { $0 != .commandModifier && !$0.isToolAction }.count)
        XCTAssertEqual(Set(actions), covered)
        XCTAssertEqual(KeyBarItem.fullSet.filter { if case .modifier = $0 { return true } else { return false } }.count, 2)
    }

    func testTmuxSendsThePrefixAndCopyModeKey() throws {
        let controller = try makeController()
        let sent = SentBytes()
        controller.onSend = { sent.writes.append($0) }
        let keys = KeyBarInput(controller: controller)
        keys.press(.action(.tmux))
        keys.tmuxPrefix = "C-a"
        keys.press(.action(.tmux))
        XCTAssertEqual(sent.bytes, [0x02, 0x5B, 0x01, 0x5B])
    }

    func testPasteIsBracketedWhenTheProgramAskedForIt() throws {
        let controller = try makeController()
        let sent = SentBytes()
        controller.onSend = { sent.writes.append($0) }
        let keys = KeyBarInput(controller: controller)
        keys.readPasteboard = { "a\nb" }
        keys.press(.action(.paste))
        XCTAssertEqual(String(decoding: sent.bytes, as: UTF8.self), "a\rb")
        sent.writes.removeAll()
        controller.feed(Data("\u{1B}[?2004h".utf8))
        keys.press(.action(.paste))
        XCTAssertEqual(String(decoding: sent.bytes, as: UTF8.self), "\u{1B}[200~a\nb\u{1B}[201~")
    }

    func testSpaceSendsPlainControlAltAndControlAltBytesAndReleasesSingleShotModifiers() throws {
        let space = try XCTUnwrap(TerminalAccessoryAction.byName("space"), "Issue #1039: TerminalAccessoryAction.space must exist")
        XCTAssertEqual(KeyBarInput.hidUsage(.space), 0x2C)

        func makeHarness() throws -> (TerminalController, KeyBarInput, SentBytes) {
            let controller = try makeController(cols: 80, rows: 24)
            let sent = SentBytes()
            controller.onSend = { sent.writes.append($0) }
            let keys = KeyBarInput(controller: controller)
            var now: TimeInterval = 100
            keys.clock = {
                now += 1
                return now
            }
            return (controller, keys, sent)
        }

        // Plain Space -> 0x20
        do {
            let (controller, keys, sent) = try makeHarness()
            keys.press(.action(space))
            XCTAssertEqual(sent.bytes, [0x20])
            XCTAssertTrue(keys.lock.held.isEmpty)
            XCTAssertTrue(controller.latchedModifiers.isEmpty)
        }

        // Single-shot Ctrl+Space -> 0x00, releases Ctrl
        do {
            let (controller, keys, sent) = try makeHarness()
            keys.press(.modifier(.control))
            XCTAssertEqual(controller.latchedModifiers, [.control])
            keys.press(.action(space))
            XCTAssertEqual(sent.bytes, [0x00])
            XCTAssertTrue(keys.lock.held.isEmpty)
            XCTAssertTrue(controller.latchedModifiers.isEmpty)
        }

        // Single-shot Alt+Space -> 0x1B 0x20, releases Alt
        do {
            let (controller, keys, sent) = try makeHarness()
            keys.press(.modifier(.alt))
            XCTAssertEqual(controller.latchedModifiers, [.alt])
            keys.press(.action(space))
            XCTAssertEqual(sent.bytes, [0x1B, 0x20])
            XCTAssertTrue(keys.lock.held.isEmpty)
            XCTAssertTrue(controller.latchedModifiers.isEmpty)
        }

        // Single-shot Ctrl+Alt+Space -> 0x1B 0x00, releases both
        do {
            let (controller, keys, sent) = try makeHarness()
            keys.press(.modifier(.control))
            keys.press(.modifier(.alt))
            keys.press(.action(space))
            XCTAssertEqual(sent.bytes, [0x1B, 0x00])
            XCTAssertTrue(keys.lock.held.isEmpty)
            XCTAssertTrue(controller.latchedModifiers.isEmpty)
        }

        // Locked Ctrl+Space -> 0x00, keeps Ctrl locked and re-latched
        do {
            let (controller, keys, sent) = try makeHarness()
            keys.longPress(.modifier(.control))
            keys.press(.action(space))
            XCTAssertEqual(sent.bytes, [0x00])
            XCTAssertEqual(keys.lock.hold(of: .control), .locked)
            XCTAssertEqual(controller.latchedModifiers, [.control])
        }

        // Plain Space during modifyOtherKeys2 still sends 0x20
        do {
            let (controller, keys, sent) = try makeHarness()
            controller.feed(Data("\u{1B}[>4;2m".utf8))
            keys.press(.action(space))
            XCTAssertEqual(sent.bytes, [0x20])
        }
    }
}
