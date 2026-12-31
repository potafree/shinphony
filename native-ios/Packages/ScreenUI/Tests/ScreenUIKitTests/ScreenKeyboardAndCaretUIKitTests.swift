#if canImport(UIKit)
import CoreGraphics
import Foundation
import HostRender
import ShinDesign
import ShinphonyRemoteScreen
import UIKit
import XCTest
@testable import ScreenUI

/// L1-C (`iter-20261221-131` PR-A2): soft keyboard / IME composition, sticky-modifier chords, hardware keyboard
/// chords and function keys, and caret auto-lift while the iOS keyboard is up.
@MainActor
final class ScreenKeyboardAndCaretUIKitTests: XCTestCase {
    private let opaqueGlass = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)

    // MARK: - Helpers

    private func waitUntil(
        timeout: TimeInterval = 3.0,
        _ condition: @escaping @MainActor () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline {
                XCTFail("Timed out waiting for UIKit condition")
                return
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    private func makeConnectedScreenVC() async throws -> (L1CFakeTransport, ScreenSessionController, ScreenViewController) {
        let transport = L1CFakeTransport()
        let controller = ScreenSessionController(
            serverName: "Studio Mac",
            maxScreenSidePixels: 1704,
            networkMonitor: ManualScreenNetworkMonitor(),
            dialer: { ScreenDialEndpoint(transport: transport, token: "tok-l1c") }
        )
        let vc = ScreenViewController(
            controller: controller,
            theme: .appDark,
            glassEnvironment: opaqueGlass,
            initialInputMode: .trackpad
        )
        controller.connect()
        try await waitUntil { !transport.sentMessages.isEmpty }
        transport.push(.welcome(version: 1, width: 1440, height: 900, codec: .hevc))
        try await waitUntil { controller.state == .connected }
        if let frame = ScreenPixelFrame.makeSyntheticDesktop(width: 1440, height: 900) {
            controller.presentSyntheticFrame(frame, cursor: ScreenCursorState(x: 720, y: 450, isVisible: true))
        }
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        return (transport, controller, vc)
    }

    /// Only key / text wire messages (drops hello, settings, pings, pointer, caretWatch).
    private func inputMessages(_ transport: L1CFakeTransport, after baseline: Int) -> [ScreenHostMessage] {
        transport.sentMessages.dropFirst(baseline).filter {
            switch $0 {
            case .key, .text: return true
            default: return false
            }
        }
    }

    private func chord(_ mods: [UInt32], _ keysym: UInt32) -> [ScreenHostMessage] {
        ScreenKeyChordBuilder.chord(modifiers: mods, keysym: keysym).map { .key(keysym: $0.keysym, down: $0.down) }
    }

    private func postKeyboard(_ name: Notification.Name, frame: CGRect) {
        NotificationCenter.default.post(
            name: name,
            object: nil,
            userInfo: [
                UIResponder.keyboardFrameEndUserInfoKey: NSValue(cgRect: frame),
                UIResponder.keyboardAnimationDurationUserInfoKey: NSNumber(value: 0.0)
            ]
        )
    }

    // MARK: - 1. IME composition

    func testIMECompositionHoldsMarkedTextAndSendsOnlyCommittedUnicode() async throws {
        let (transport, _, vc) = try await makeConnectedScreenVC()
        let bridge = vc.keyboardBridgeView
        XCTAssertTrue(bridge.isDescendant(of: vc.view), "Keyboard bridge is hosted inside ScreenViewController")
        XCTAssertTrue(bridge.canBecomeFirstResponder)
        XCTAssertEqual(bridge.autocorrectionType, .no)
        XCTAssertEqual(bridge.autocapitalizationType, UITextAutocapitalizationType.none)
        XCTAssertEqual(bridge.smartQuotesType, .no)
        XCTAssertEqual(bridge.smartDashesType, .no)
        XCTAssertEqual(bridge.spellCheckingType, .no)

        // The toolbar keyboard button asks for the real soft keyboard together with the key strip.
        XCTAssertFalse(vc.isSoftKeyboardRequested)
        vc.controlsController.toggleKeyStrip()
        XCTAssertTrue(vc.isSoftKeyboardRequested, "Keyboard toggle requests the soft keyboard")
        XCTAssertTrue(vc.controlsController.isKeyStripVisible)
        vc.controlsController.toggleKeyStrip()
        XCTAssertFalse(vc.isSoftKeyboardRequested)

        let baseline = transport.sentMessages.count

        // Pinyin: ni'hao -> backspace inside the IME -> nihao -> commit.
        bridge.setMarkedText("ni'hao", selectedRange: NSRange(location: 6, length: 0))
        XCTAssertNotNil(bridge.markedTextRange)
        bridge.deleteBackward()
        XCTAssertEqual(bridge.currentMarkedText, "ni'ha", "Backspace during composition stays inside the IME")
        bridge.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0))
        XCTAssertEqual(bridge.currentMarkedText, "nihao")
        try await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(inputMessages(transport, after: baseline), [], "0 wire messages while text is marked")

        bridge.insertText("你好👋🏽")
        XCTAssertNil(bridge.markedTextRange, "Commit clears the marked range")
        try await waitUntil { self.inputMessages(transport, after: baseline).count >= 1 }
        XCTAssertEqual(inputMessages(transport, after: baseline), [.text("你好👋🏽")], "exactly 1 Text on commit")

        // unmarkText commits the composed text.
        var mark = transport.sentMessages.count
        bridge.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0))
        bridge.unmarkText()
        try await waitUntil { self.inputMessages(transport, after: mark).count >= 1 }
        XCTAssertEqual(inputMessages(transport, after: mark), [.text("かな")])

        // Plain ASCII, backspace and return outside composition.
        mark = transport.sentMessages.count
        bridge.insertText("a")
        bridge.deleteBackward()
        bridge.insertText("\n")
        let expected: [ScreenHostMessage] = [.text("a")]
            + chord([], ScreenKeysym.backspace)
            + chord([], ScreenKeysym.enter)
        try await waitUntil { self.inputMessages(transport, after: mark).count >= expected.count }
        XCTAssertEqual(inputMessages(transport, after: mark), expected)

        // Long commits are chunked to <= 200 UTF-16 units without splitting grapheme clusters.
        mark = transport.sentMessages.count
        let long = String(repeating: "👋🏽", count: 60) + String(repeating: "x", count: 150)
        bridge.insertText(long)
        let chunks = ScreenTextChunker.chunk(long, maxUTF16Units: 200)
        try await waitUntil { self.inputMessages(transport, after: mark).count >= chunks.count }
        let sent = inputMessages(transport, after: mark)
        XCTAssertEqual(sent, chunks.map { .text($0) })
        for case let .text(piece) in sent {
            XCTAssertLessThanOrEqual(piece.utf16.count, 200)
        }
        XCTAssertFalse(bridge.hasText, "Committed text never lingers in the bridge document")
    }

    // MARK: - 2. Sticky modifier + typed character

    func testStickyModifierConvertsTypedCharacterIntoKeyChordAndConsumesOnce() async throws {
        let (transport, _, vc) = try await makeConnectedScreenVC()
        let bridge = vc.keyboardBridgeView
        let controls = vc.controlsController

        var mark = transport.sentMessages.count
        controls.tapSpecialKey(.command)
        XCTAssertEqual(controls.stickyModifiers.state(of: ScreenKeysym.command), .once)
        bridge.insertText("c")
        let cmdC = chord([ScreenKeysym.command], 0x63)
        try await waitUntil { self.inputMessages(transport, after: mark).count >= cmdC.count }
        XCTAssertEqual(inputMessages(transport, after: mark), cmdC, "[Cmd↓, c↓, c↑, Cmd↑]")
        XCTAssertEqual(controls.stickyModifiers.state(of: ScreenKeysym.command), .off, "once modifier consumed")

        mark = transport.sentMessages.count
        controls.longPressSpecialKey(.control)
        bridge.insertText("a")
        bridge.insertText("e")
        let ctrlAE = chord([ScreenKeysym.control], 0x61) + chord([ScreenKeysym.control], 0x65)
        try await waitUntil { self.inputMessages(transport, after: mark).count >= ctrlAE.count }
        XCTAssertEqual(inputMessages(transport, after: mark), ctrlAE)
        XCTAssertEqual(controls.stickyModifiers.state(of: ScreenKeysym.control), .locked, "locked modifier stays")

        // Uppercase letters become Shift + lowercase keysym; backspace becomes a chord too.
        mark = transport.sentMessages.count
        bridge.insertText("Z")
        bridge.deleteBackward()
        let upper = chord([ScreenKeysym.control, ScreenKeysym.shift], 0x7A) + chord([ScreenKeysym.control], ScreenKeysym.backspace)
        try await waitUntil { self.inputMessages(transport, after: mark).count >= upper.count }
        XCTAssertEqual(inputMessages(transport, after: mark), upper)

        // Unlock: plain typing returns to Text.
        controls.tapSpecialKey(.control)
        XCTAssertTrue(controls.stickyModifiers.isEmpty)
        mark = transport.sentMessages.count
        bridge.insertText("ok")
        try await waitUntil { self.inputMessages(transport, after: mark).count >= 1 }
        XCTAssertEqual(inputMessages(transport, after: mark), [.text("ok")])
        XCTAssertEqual(vc.keyStripView.accessibilityIdentifier, "screen.keyStrip")
    }

    // MARK: - 3. Hardware keyboard

    func testHardwareKeyboardShortcutsAndFunctionKeysDispatchCorrectKeysyms() async throws {
        let (transport, _, vc) = try await makeConnectedScreenVC()

        func press(_ code: UIKeyboardHIDUsage, _ chars: String, _ flags: UIKeyModifierFlags = []) -> L1CFakePress {
            L1CFakePress(key: L1CFakeKey(keyCode: code, characters: chars, modifierFlags: flags))
        }
        func tap(_ p: L1CFakePress) {
            vc.pressesBegan([p], with: nil)
            vc.pressesEnded([p], with: nil)
        }

        let mark = transport.sentMessages.count
        tap(press(.keyboardP, "p", [.command, .shift]))
        tap(press(.keyboardC, "c", [.control]))
        tap(press(.keyboardC, "c", [.command]))
        tap(press(.keyboardF5, ""))
        tap(press(.keyboardF1, ""))
        tap(press(.keyboardF12, ""))
        tap(press(.keyboardPageDown, ""))
        tap(press(.keyboardPageUp, ""))
        tap(press(.keyboardEscape, ""))
        tap(press(.keyboardTab, "\t", [.shift]))
        tap(press(.keyboardLeftArrow, ""))
        tap(press(.keyboardRightArrow, ""))
        tap(press(.keyboardUpArrow, ""))
        tap(press(.keyboardDownArrow, ""))
        tap(press(.keyboardHome, ""))
        tap(press(.keyboardEnd, ""))
        tap(press(.keyboardReturnOrEnter, "\r"))
        tap(press(.keyboardDeleteOrBackspace, ""))
        tap(press(.keyboardDeleteForward, ""))

        let expected: [ScreenHostMessage] =
            chord([ScreenKeysym.shift, ScreenKeysym.command], 0x70)
            + chord([ScreenKeysym.control], 0x63)
            + chord([ScreenKeysym.command], 0x63)
            + chord([], 0xFFC2)
            + chord([], 0xFFBE)
            + chord([], 0xFFC9)
            + chord([], 0xFF56)
            + chord([], 0xFF55)
            + chord([], 0xFF1B)
            + chord([ScreenKeysym.shift], 0xFF09)
            + chord([], 0xFF51)
            + chord([], 0xFF53)
            + chord([], 0xFF52)
            + chord([], 0xFF54)
            + chord([], 0xFF50)
            + chord([], 0xFF57)
            + chord([], 0xFF0D)
            + chord([], 0xFF08)
            + chord([], 0xFFFF)
        try await waitUntil { self.inputMessages(transport, after: mark).count >= expected.count }
        XCTAssertEqual(inputMessages(transport, after: mark), expected)

        // Key repeat: down is sent on began, the matching up only on ended.
        var m2 = transport.sentMessages.count
        let held = press(.keyboardRightArrow, "")
        vc.pressesBegan([held], with: nil)
        try await waitUntil { self.inputMessages(transport, after: m2).count >= 1 }
        XCTAssertEqual(inputMessages(transport, after: m2), [.key(keysym: 0xFF53, down: true)])
        vc.pressesEnded([held], with: nil)
        try await waitUntil { self.inputMessages(transport, after: m2).count >= 2 }
        XCTAssertEqual(inputMessages(transport, after: m2).last, .key(keysym: 0xFF53, down: false))

        // Plain and Option characters and system shortcuts fall through (text system / iOS keep them).
        m2 = transport.sentMessages.count
        XCTAssertNil(ScreenHardwareKeyMapper.chord(keyCode: .keyboard2, charactersIgnoringModifiers: "é", modifierFlags: []))
        XCTAssertNil(ScreenHardwareKeyMapper.chord(keyCode: .keyboardE, charactersIgnoringModifiers: "e", modifierFlags: [.alternate]))
        XCTAssertNil(ScreenHardwareKeyMapper.chord(keyCode: .keyboardA, charactersIgnoringModifiers: "a", modifierFlags: [.shift]))
        XCTAssertNil(ScreenHardwareKeyMapper.chord(keyCode: .keyboardTab, charactersIgnoringModifiers: "\t", modifierFlags: [.command]))
        XCTAssertNil(ScreenHardwareKeyMapper.chord(keyCode: .keyboardSpacebar, charactersIgnoringModifiers: " ", modifierFlags: [.command]))
        XCTAssertNil(ScreenHardwareKeyMapper.chord(keyCode: .keyboardLeftShift, charactersIgnoringModifiers: "", modifierFlags: [.shift]))
        tap(press(.keyboard2, "é"))
        tap(press(.keyboardTab, "\t", [.command]))
        vc.keyboardBridgeView.insertText("é")
        try await waitUntil { self.inputMessages(transport, after: m2).count >= 1 }
        XCTAssertEqual(inputMessages(transport, after: m2), [.text("é")], "\"é\" goes via Text, Cmd+Tab is not swallowed")

        // The bridge (first responder while typing) routes the same chords.
        m2 = transport.sentMessages.count
        let esc = press(.keyboardEscape, "")
        vc.keyboardBridgeView.pressesBegan([esc], with: nil)
        vc.keyboardBridgeView.pressesEnded([esc], with: nil)
        try await waitUntil { self.inputMessages(transport, after: m2).count >= 2 }
        XCTAssertEqual(inputMessages(transport, after: m2), chord([], ScreenKeysym.escape))
    }

    // MARK: - 4. Caret auto-lift

    func testCaretWatchAutoZoomsAndLiftsCaretAboveKeyboardThenRestores() async throws {
        let (transport, controller, vc) = try await makeConnectedScreenVC()
        let size = HostRender.Device.iPhone.size
        let before = vc.videoView.viewport
        XCTAssertEqual(before.zoom, 1.0, accuracy: 0.001)

        var mark = transport.sentMessages.count
        let keyboardFrame = CGRect(x: 0, y: size.height - 300, width: size.width, height: 300)
        postKeyboard(UIResponder.keyboardWillShowNotification, frame: keyboardFrame)
        try await waitUntil { transport.sentMessages.dropFirst(mark).contains(.caretWatch(true)) }
        XCTAssertTrue(vc.isKeyboardOverlapActive)

        transport.push(.caret(x: 400, y: 820, width: 2, height: 14, source: 1))
        try await waitUntil { controller.caret != nil }
        vc.view.layoutIfNeeded()

        let caretRect = try XCTUnwrap(vc.caretRectInView())
        let keyboardTop = keyboardFrame.minY
        XCTAssertLessThanOrEqual(caretRect.maxY, keyboardTop - 24 + 0.5, "caret sits >= 24 pt above the keyboard")
        XCTAssertGreaterThanOrEqual(caretRect.minY, 0, "caret stays on screen")
        XCTAssertGreaterThanOrEqual(vc.videoView.viewport.zoom, 1.5, "a < 9 pt caret zooms to >= 1.5x")
        XCTAssertGreaterThanOrEqual(caretRect.height, 9.0 - 0.01, "caret reads >= 9 pt tall")

        // A caret that is already visible and tall enough does not move the picture again.
        let settled = vc.videoView.viewport
        let settledLift = vc.caretLift
        transport.push(.caret(x: 402, y: 820, width: 2, height: 14, source: 1))
        try await waitUntil { controller.caret?.rect.minX == 402 }
        XCTAssertEqual(vc.videoView.viewport.zoom, settled.zoom, accuracy: 0.001)
        XCTAssertEqual(vc.caretLift, settledLift, accuracy: 0.5)

        mark = transport.sentMessages.count
        postKeyboard(UIResponder.keyboardWillHideNotification, frame: keyboardFrame.offsetBy(dx: 0, dy: 300))
        try await waitUntil { transport.sentMessages.dropFirst(mark).contains(.caretWatch(false)) }
        XCTAssertFalse(vc.isKeyboardOverlapActive)
        let after = vc.videoView.viewport
        XCTAssertEqual(after.zoom, before.zoom, accuracy: 0.001, "zoom restored on hide")
        XCTAssertEqual(after.frameRect.origin.x, before.frameRect.origin.x, accuracy: 0.5)
        XCTAssertEqual(after.frameRect.origin.y, before.frameRect.origin.y, accuracy: 0.5)
        XCTAssertEqual(vc.caretLift, 0, "lift removed on hide")
        XCTAssertTrue(vc.videoView.transform.isIdentity)
        XCTAssertNil(controller.caret)
    }

    func testScreenViewControllerDeallocatesAfterKeyboardAndCaretSession() async throws {
        weak var weakVC: ScreenViewController?
        weak var weakBridge: ScreenKeyboardBridgeView?
        do {
            let (transport, controller, vc) = try await makeConnectedScreenVC()
            weakVC = vc
            weakBridge = vc.keyboardBridgeView
            let size = HostRender.Device.iPhone.size
            let frame = CGRect(x: 0, y: size.height - 300, width: size.width, height: 300)
            vc.controlsController.toggleKeyStrip()
            postKeyboard(UIResponder.keyboardWillShowNotification, frame: frame)
            transport.push(.caret(x: 400, y: 820, width: 2, height: 14, source: 1))
            try await waitUntil { controller.caret != nil }
            vc.keyboardBridgeView.insertText("x")
            let p = L1CFakePress(key: L1CFakeKey(keyCode: .keyboardEscape, characters: "", modifierFlags: []))
            vc.pressesBegan([p], with: nil)
            vc.pressesEnded([p], with: nil)
            postKeyboard(UIResponder.keyboardWillHideNotification, frame: frame.offsetBy(dx: 0, dy: 300))
            controller.close()
        }
        // Let the 16 ms gesture tick / region settle tasks drain.
        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertNil(weakVC, "ScreenViewController deallocates: zero retain cycles")
        XCTAssertNil(weakBridge, "Keyboard bridge deallocates with its controller")
    }
}

// MARK: - Fakes

private final class L1CFakeKey: UIKey {
    private let fakeCode: UIKeyboardHIDUsage
    private let fakeChars: String
    private let fakeFlags: UIKeyModifierFlags

    init(keyCode: UIKeyboardHIDUsage, characters: String, modifierFlags: UIKeyModifierFlags) {
        fakeCode = keyCode
        fakeChars = characters
        fakeFlags = modifierFlags
        super.init()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var keyCode: UIKeyboardHIDUsage { fakeCode }
    override var characters: String { fakeChars }
    override var charactersIgnoringModifiers: String { fakeChars }
    override var modifierFlags: UIKeyModifierFlags { fakeFlags }
}

private final class L1CFakePress: UIPress {
    private let fakeKey: UIKey

    init(key: UIKey) {
        fakeKey = key
        super.init()
    }

    override var key: UIKey? { fakeKey }
    override var phase: UIPress.Phase { .began }
}

private final class L1CFakeTransport: ScreenByteTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var onReceive: (@Sendable (Data) -> Void)?
    private var onClose: (@Sendable (String?) -> Void)?
    private let reader = ScreenHostReader()
    private var decoded: [ScreenHostMessage] = []
    private var closed = false

    var sentMessages: [ScreenHostMessage] { lock.withLock { decoded } }

    func start(
        onReceive: @escaping @Sendable (Data) -> Void,
        onClose: @escaping @Sendable (String?) -> Void
    ) {
        lock.withLock {
            self.onReceive = onReceive
            self.onClose = onClose
        }
    }

    func send(_ data: Data) {
        lock.withLock {
            guard !closed else { return }
            if let messages = try? reader.feed(data) {
                decoded.append(contentsOf: messages)
            }
        }
    }

    func close() {
        lock.withLock {
            closed = true
            onReceive = nil
            onClose = nil
        }
    }

    func push(_ message: ScreenHostMessage) {
        let cb = lock.withLock { closed ? nil : onReceive }
        cb?(message.encoded())
    }
}
#endif
