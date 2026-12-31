import CoreGraphics
import Foundation
#if canImport(UIKit)
import ShinL10n
import UIKit
#endif

/// What one committed piece of soft-keyboard text becomes on the wire (`docs/screen-protocol.md` §Text input).
public enum ScreenTypedInput: Sendable, Equatable {
    /// `0x14 Text`, already chunked to `<= 200` UTF-16 units.
    case text(String)
    /// `0x12 Key` press/release events.
    case keys([ScreenKeyEvent])
}

/// Routes committed soft-keyboard text (L1-C): plain text goes out as `Text`; a single ASCII character typed while
/// sticky modifiers are held becomes a key chord; the Return key becomes the `Return` keysym.
public enum ScreenTypedInputRouter {
    public static let maxTextUTF16Units = 200

    /// `modifiers` are the sticky modifiers held at commit time. `usesModifiers` tells the caller whether they were
    /// consumed (so `.once` modifiers can be cleared).
    public static func route(committed text: String, modifiers: [UInt32]) -> (inputs: [ScreenTypedInput], usesModifiers: Bool) {
        guard !text.isEmpty else { return ([], false) }
        if text == "\n" || text == "\r" {
            return ([.keys(ScreenKeyChordBuilder.chord(modifiers: modifiers, keysym: ScreenKeysym.enter))], !modifiers.isEmpty)
        }
        if !modifiers.isEmpty, let (keysym, needsShift) = asciiKeysym(text) {
            var mods = modifiers
            if needsShift, !mods.contains(ScreenKeysym.shift) {
                mods.append(ScreenKeysym.shift)
            }
            return ([.keys(ScreenKeyChordBuilder.chord(modifiers: mods, keysym: keysym))], true)
        }
        let chunks = ScreenTextChunker.chunk(text, maxUTF16Units: maxTextUTF16Units)
        return (chunks.map { .text($0) }, false)
    }

    public static func backspace(modifiers: [UInt32]) -> [ScreenKeyEvent] {
        ScreenKeyChordBuilder.chord(modifiers: modifiers, keysym: ScreenKeysym.backspace)
    }

    /// X11 Latin-1 keysyms equal the code point for printable ASCII; letters map to the lowercase keysym plus Shift.
    static func asciiKeysym(_ text: String) -> (keysym: UInt32, needsShift: Bool)? {
        let scalars = text.unicodeScalars
        guard scalars.count == 1, let scalar = scalars.first, scalar.value >= 0x20, scalar.value <= 0x7E else {
            return nil
        }
        if scalar.value >= 0x41, scalar.value <= 0x5A {
            return (scalar.value + 0x20, true)
        }
        return (scalar.value, false)
    }
}

#if canImport(UIKit)
/// One hardware-keyboard chord: modifiers pressed in order, then the key.
public struct ScreenHardwareChord: Sendable, Equatable {
    public let modifiers: [UInt32]
    public let keysym: UInt32

    public var downEvents: [ScreenKeyEvent] {
        modifiers.map { ScreenKeyEvent(keysym: $0, down: true) } + [ScreenKeyEvent(keysym: keysym, down: true)]
    }

    public var upEvents: [ScreenKeyEvent] {
        [ScreenKeyEvent(keysym: keysym, down: false)] + modifiers.reversed().map { ScreenKeyEvent(keysym: $0, down: false) }
    }
}

/// Maps `UIKey` presses to X11 keysym chords (L1-C hardware keyboard rule).
///
/// - Non-character keys (Esc, Tab, Return, Delete, arrows, Home/End, PgUp/PgDn, F1–F12) always map, with any modifiers.
/// - Character keys map only with Command or Control (layout-aware lowercase keysym, HID-position fallback).
/// - Plain, Shift and Option characters return `nil` so the text system (hardware IMEs, dead keys) handles them.
/// - iOS-reserved shortcuts (Cmd+Tab, Cmd/Ctrl+Space, bare modifier keys) return `nil` and are never swallowed.
public enum ScreenHardwareKeyMapper {
    public static func chord(
        keyCode: UIKeyboardHIDUsage,
        charactersIgnoringModifiers: String,
        modifierFlags: UIKeyModifierFlags
    ) -> ScreenHardwareChord? {
        if isModifierKey(keyCode) { return nil }
        let mods = modifierKeysyms(modifierFlags)
        if let special = specialKeysym(keyCode) {
            if keyCode == .keyboardTab, modifierFlags.contains(.command) { return nil }
            return ScreenHardwareChord(modifiers: mods, keysym: special)
        }
        guard modifierFlags.contains(.command) || modifierFlags.contains(.control) else { return nil }
        if keyCode == .keyboardSpacebar { return nil }
        guard let keysym = characterKeysym(keyCode: keyCode, characters: charactersIgnoringModifiers) else { return nil }
        return ScreenHardwareChord(modifiers: mods, keysym: keysym)
    }

    /// Fixed modifier order: Control, Alt, Shift, Command.
    static func modifierKeysyms(_ flags: UIKeyModifierFlags) -> [UInt32] {
        var mods: [UInt32] = []
        if flags.contains(.control) { mods.append(ScreenKeysym.control) }
        if flags.contains(.alternate) { mods.append(ScreenKeysym.alt) }
        if flags.contains(.shift) { mods.append(ScreenKeysym.shift) }
        if flags.contains(.command) { mods.append(ScreenKeysym.command) }
        return mods
    }

    static func isModifierKey(_ code: UIKeyboardHIDUsage) -> Bool {
        switch code {
        case .keyboardLeftShift, .keyboardRightShift, .keyboardLeftControl, .keyboardRightControl,
             .keyboardLeftAlt, .keyboardRightAlt, .keyboardLeftGUI, .keyboardRightGUI, .keyboardCapsLock:
            return true
        default:
            return false
        }
    }

    static func specialKeysym(_ code: UIKeyboardHIDUsage) -> UInt32? {
        switch code {
        case .keyboardEscape: return ScreenKeysym.escape
        case .keyboardTab: return ScreenKeysym.tab
        case .keyboardReturnOrEnter, .keypadEnter, .keyboardReturn: return ScreenKeysym.enter
        case .keyboardDeleteOrBackspace: return ScreenKeysym.backspace
        case .keyboardDeleteForward: return ScreenKeysym.delete
        case .keyboardLeftArrow: return ScreenKeysym.left
        case .keyboardRightArrow: return ScreenKeysym.right
        case .keyboardUpArrow: return ScreenKeysym.up
        case .keyboardDownArrow: return ScreenKeysym.down
        case .keyboardHome: return ScreenKeysym.home
        case .keyboardEnd: return ScreenKeysym.end
        case .keyboardPageUp: return ScreenKeysym.pageUp
        case .keyboardPageDown: return ScreenKeysym.pageDown
        case .keyboardInsert: return ScreenKeysym.insert
        default: break
        }
        let raw = code.rawValue
        let f1 = UIKeyboardHIDUsage.keyboardF1.rawValue
        if raw >= f1, raw <= UIKeyboardHIDUsage.keyboardF12.rawValue {
            return ScreenKeysym.function(raw - f1 + 1)
        }
        return nil
    }

    static func characterKeysym(keyCode: UIKeyboardHIDUsage, characters: String) -> UInt32? {
        if let ascii = ScreenTypedInputRouter.asciiKeysym(characters.lowercased()), ascii.keysym != 0x20 {
            return ascii.keysym
        }
        // Non-Latin layouts (e.g. Cyrillic): fall back to the US position of the key.
        let raw = keyCode.rawValue
        let a = UIKeyboardHIDUsage.keyboardA.rawValue
        if raw >= a, raw <= UIKeyboardHIDUsage.keyboardZ.rawValue {
            return 0x61 + UInt32(raw - a)
        }
        let one = UIKeyboardHIDUsage.keyboard1.rawValue
        if raw >= one, raw <= UIKeyboardHIDUsage.keyboard9.rawValue {
            return 0x31 + UInt32(raw - one)
        }
        if keyCode == .keyboard0 { return 0x30 }
        return nil
    }
}

private final class ScreenBridgeTextPosition: UITextPosition {
    let offset: Int
    init(_ offset: Int) { self.offset = offset }
}

private final class ScreenBridgeTextRange: UITextRange {
    let range: NSRange
    init(_ range: NSRange) { self.range = range }
    override var start: UITextPosition { ScreenBridgeTextPosition(range.location) }
    override var end: UITextPosition { ScreenBridgeTextPosition(range.location + range.length) }
    override var isEmpty: Bool { range.length == 0 }
}

/// Zero-chrome first responder that brings up the iOS soft keyboard for the remote screen (L1-C).
///
/// The document only ever holds the IME's marked (composing) text: while `markedTextRange != nil`, characters and
/// Backspace stay inside the IME and nothing reaches the wire. Committed text is handed to `onCommitText` at once
/// and never kept, so `hasText` is `false` outside composition.
@MainActor
public final class ScreenKeyboardBridgeView: UIView, UITextInput {
    public var onCommitText: ((String) -> Void)?
    public var onDeleteBackward: (() -> Void)?
    /// Returns the presses it did not handle (they go on to the text system / next responder).
    public var onPresses: ((Set<UIPress>, _ began: Bool) -> Set<UIPress>)?

    public private(set) var currentMarkedText = ""
    private var markedSelection = NSRange(location: 0, length: 0)
    private var hasMarked = false

    public var hasMarkedText: Bool { hasMarked }

    // MARK: UITextInputTraits

    public var autocorrectionType: UITextAutocorrectionType = .no
    public var autocapitalizationType: UITextAutocapitalizationType = .none
    public var spellCheckingType: UITextSpellCheckingType = .no
    public var smartQuotesType: UITextSmartQuotesType = .no
    public var smartDashesType: UITextSmartDashesType = .no
    public var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    public var keyboardType: UIKeyboardType = .default
    /// #906 §2.2: the remote screen has its own keyboard-language memory. Never `.asciiCapable`: the remote
    /// desktop may take CJK input.
    override public var textInputContextIdentifier: String? { ShinTextInputContext.remoteScreen.rawValue }
    public var keyboardAppearance: UIKeyboardAppearance = .default
    public var returnKeyType: UIReturnKeyType = .default
    public var inlinePredictionType: UITextInlinePredictionType = .no

    public override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "screen.keyboardBridge"
        isAccessibilityElement = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override public var canBecomeFirstResponder: Bool { true }

    // MARK: Hardware keys

    override public func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = hasMarked ? presses : (onPresses?(presses, true) ?? presses)
        if !rest.isEmpty { super.pressesBegan(rest, with: event) }
    }

    override public func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = onPresses?(presses, false) ?? presses
        if !rest.isEmpty { super.pressesEnded(rest, with: event) }
    }

    override public func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = onPresses?(presses, false) ?? presses
        if !rest.isEmpty { super.pressesCancelled(rest, with: event) }
    }

    // MARK: UIKeyInput

    public var hasText: Bool { hasMarked && !currentMarkedText.isEmpty }

    public func insertText(_ text: String) {
        let wasMarked = hasMarked
        clearMarked(notify: wasMarked)
        guard !text.isEmpty else { return }
        onCommitText?(text)
    }

    public func deleteBackward() {
        if hasMarked {
            guard !currentMarkedText.isEmpty else { return }
            inputDelegate?.textWillChange(self)
            currentMarkedText.removeLast()
            let length = (currentMarkedText as NSString).length
            markedSelection = NSRange(location: length, length: 0)
            if currentMarkedText.isEmpty { hasMarked = false }
            inputDelegate?.textDidChange(self)
            return
        }
        onDeleteBackward?()
    }

    // MARK: Marked text

    public func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        inputDelegate?.textWillChange(self)
        let text = markedText ?? ""
        currentMarkedText = text
        hasMarked = !text.isEmpty
        let length = (text as NSString).length
        let location = min(max(0, selectedRange.location), length)
        markedSelection = NSRange(location: location, length: min(selectedRange.length, length - location))
        inputDelegate?.textDidChange(self)
    }

    public func setAttributedMarkedText(_ markedText: NSAttributedString?, selectedRange: NSRange) {
        setMarkedText(markedText?.string, selectedRange: selectedRange)
    }

    public func unmarkText() {
        guard hasMarked else { return }
        let committed = currentMarkedText
        clearMarked(notify: true)
        if !committed.isEmpty { onCommitText?(committed) }
    }

    /// Drops any composition without sending it (keyboard dismissed, session closed).
    public func cancelComposition() {
        clearMarked(notify: hasMarked)
    }

    private func clearMarked(notify: Bool) {
        if notify { inputDelegate?.textWillChange(self) }
        currentMarkedText = ""
        hasMarked = false
        markedSelection = NSRange(location: 0, length: 0)
        if notify { inputDelegate?.textDidChange(self) }
    }

    private var documentLength: Int { (currentMarkedText as NSString).length }

    public var markedTextRange: UITextRange? {
        hasMarked ? ScreenBridgeTextRange(NSRange(location: 0, length: documentLength)) : nil
    }

    public var markedTextStyle: [NSAttributedString.Key: Any]?

    public var selectedTextRange: UITextRange? {
        get { ScreenBridgeTextRange(hasMarked ? markedSelection : NSRange(location: 0, length: 0)) }
        set {
            guard let range = newValue as? ScreenBridgeTextRange, hasMarked else { return }
            let location = min(range.range.location, documentLength)
            markedSelection = NSRange(location: location, length: min(range.range.length, documentLength - location))
        }
    }

    // MARK: Document geometry (a one-line document holding only the marked text)

    public func text(in range: UITextRange) -> String? {
        guard let r = (range as? ScreenBridgeTextRange)?.range else { return nil }
        let ns = currentMarkedText as NSString
        let location = min(max(0, r.location), ns.length)
        let length = min(max(0, r.length), ns.length - location)
        return ns.substring(with: NSRange(location: location, length: length))
    }

    public func replace(_ range: UITextRange, withText text: String) {
        if hasMarked {
            setMarkedText(text, selectedRange: NSRange(location: (text as NSString).length, length: 0))
        } else {
            insertText(text)
        }
    }

    public var beginningOfDocument: UITextPosition { ScreenBridgeTextPosition(0) }
    public var endOfDocument: UITextPosition { ScreenBridgeTextPosition(documentLength) }

    public func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
        let a = offset(of: fromPosition)
        let b = offset(of: toPosition)
        return ScreenBridgeTextRange(NSRange(location: min(a, b), length: abs(b - a)))
    }

    public func position(from position: UITextPosition, offset: Int) -> UITextPosition? {
        let target = self.offset(of: position) + offset
        guard target >= 0, target <= documentLength else { return nil }
        return ScreenBridgeTextPosition(target)
    }

    public func position(from position: UITextPosition, in direction: UITextLayoutDirection, offset: Int) -> UITextPosition? {
        switch direction {
        case .left, .up: return self.position(from: position, offset: -offset)
        default: return self.position(from: position, offset: offset)
        }
    }

    public func compare(_ position: UITextPosition, to other: UITextPosition) -> ComparisonResult {
        let a = offset(of: position)
        let b = offset(of: other)
        return a < b ? .orderedAscending : (a > b ? .orderedDescending : .orderedSame)
    }

    public func offset(from: UITextPosition, to toPosition: UITextPosition) -> Int {
        offset(of: toPosition) - offset(of: from)
    }

    private func offset(of position: UITextPosition) -> Int {
        min(max(0, (position as? ScreenBridgeTextPosition)?.offset ?? 0), documentLength)
    }

    public weak var inputDelegate: UITextInputDelegate?

    public lazy var tokenizer: UITextInputTokenizer = UITextInputStringTokenizer(textInput: self)

    public func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? {
        switch direction {
        case .left, .up: return range.start
        default: return range.end
        }
    }

    public func characterRange(byExtending position: UITextPosition, in direction: UITextLayoutDirection) -> UITextRange? {
        switch direction {
        case .left, .up: return textRange(from: beginningOfDocument, to: position)
        default: return textRange(from: position, to: endOfDocument)
        }
    }

    public func baseWritingDirection(for position: UITextPosition, in direction: UITextStorageDirection) -> NSWritingDirection {
        .natural
    }

    public func setBaseWritingDirection(_ writingDirection: NSWritingDirection, for range: UITextRange) {}

    /// The IME candidate bar anchors to the bridge (bottom-leading, out of the way of the picture).
    public func firstRect(for range: UITextRange) -> CGRect { bounds }
    public func caretRect(for position: UITextPosition) -> CGRect { CGRect(x: 0, y: 0, width: 1, height: max(1, bounds.height)) }
    public func selectionRects(for range: UITextRange) -> [UITextSelectionRect] { [] }
    public func closestPosition(to point: CGPoint) -> UITextPosition? { endOfDocument }
    public func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? { range.end }
    public func characterRange(at point: CGPoint) -> UITextRange? { nil }
}
#endif
