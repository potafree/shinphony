import Foundation

/// A terminal-level result of a text-input call.
public enum InputEvent: Equatable {
    /// Committed text without newlines.
    case text(String)
    /// A carriage return in committed text: the Enter key (CR).
    case enter
    /// A line break in committed text, which is what the system keyboard's Return inserts: sent as LF, like the
    /// Dart app did, so it adds a line to an agent's prompt instead of submitting it. Enter is the key bar's key
    /// and a hardware keyboard's Return.
    case newline
    case backspace
}

/// The document the system keyboard sees through `UITextInput`.
///
/// It is `leadingPlaceholder + markedText + trailingPlaceholder`; the caret
/// sits at `anchorOffset` (or inside the marked text). The trailing
/// placeholder gives third-party keyboard extensions room to move the cursor
/// right with `adjustTextPosition(byCharacterOffset:)` (#941 PR B); the
/// leading one is what the keyboard deletes into. Nothing typed stays in the
/// document: commits and deletions become `InputEvent`s and the placeholders
/// are restored (M66: a keyboard that deletes by editing the document
/// directly produces exactly one backspace per deleted character).
///
/// All ranges are UTF-16 offsets, like `NSRange`/`UITextInput`.
public final class InputComposer {
    /// Eight zero-width spaces each side: a real space before the caret would arm the "double space -> period"
    /// shortcut on the first space typed. Eight is also the largest cursor jump forwarded per selection change.
    public static let leadingPlaceholder = String(repeating: "\u{200B}", count: 8)
    public static let trailingPlaceholder = String(repeating: "\u{200B}", count: 8)
    /// The idle document.
    public static let placeholder = leadingPlaceholder + trailingPlaceholder
    /// UTF-16 length of `leadingPlaceholder`: where the caret and the marked text start.
    public static let anchorOffset = (leadingPlaceholder as NSString).length
    private static let trailingLength = (trailingPlaceholder as NSString).length

    public private(set) var markedText = ""
    /// Selection inside the marked text, as the IME set it.
    private var markedSelection = NSRange(location: 0, length: 0)

    public init() {}

    private var markedLength: Int { (markedText as NSString).length }
    public var document: String { Self.leadingPlaceholder + markedText + Self.trailingPlaceholder }
    private var documentLength: Int { Self.anchorOffset + markedLength + Self.trailingLength }

    /// Always true: the placeholder is there, so backspace reaches us.
    public var hasText: Bool { true }

    public var markedRange: NSRange? {
        markedText.isEmpty ? nil : NSRange(location: Self.anchorOffset, length: markedLength)
    }

    public var selectedRange: NSRange {
        guard markedRange != nil else { return NSRange(location: Self.anchorOffset, length: 0) }
        return NSRange(location: Self.anchorOffset + markedSelection.location, length: markedSelection.length)
    }

    /// Moves the selection inside the composition. `range` is relative to the marked text and is clamped to it.
    /// Sends nothing; ignored when there is no composition.
    public func setMarkedSelection(_ range: NSRange) {
        guard markedRange != nil else { return }
        let length = markedLength
        let start = min(max(range.location, 0), length)
        let end = min(max(range.location + max(range.length, 0), start), length)
        markedSelection = NSRange(location: start, length: end - start)
    }

    public func text(in range: NSRange) -> String {
        let doc = document as NSString
        let clamped = clamp(range)
        return doc.substring(with: clamped)
    }

    private func clamp(_ range: NSRange) -> NSRange {
        let length = documentLength
        let start = min(max(range.location, 0), length)
        let end = min(max(range.location + max(range.length, 0), start), length)
        return NSRange(location: start, length: end - start)
    }

    // MARK: UIKeyInput / UITextInput entry points

    public func insertText(_ text: String) -> [InputEvent] {
        clearMarked()
        return Self.events(for: text)
    }

    public func setMarkedText(_ text: String?, selectedRange: NSRange) -> [InputEvent] {
        let text = text ?? ""
        markedText = text
        let length = (text as NSString).length
        let start = min(max(selectedRange.location, 0), length)
        markedSelection = NSRange(location: start, length: min(max(selectedRange.length, 0), length - start))
        return []
    }

    public func unmarkText() -> [InputEvent] {
        let committed = markedText
        clearMarked()
        return Self.events(for: committed)
    }

    public func deleteBackward() -> [InputEvent] {
        if !markedText.isEmpty {
            let ns = markedText as NSString
            let last = ns.rangeOfComposedCharacterSequence(at: ns.length - 1)
            markedText = ns.replacingCharacters(in: last, with: "")
            markedSelection = NSRange(location: (markedText as NSString).length, length: 0)
            return []
        }
        return [.backspace]
    }

    /// `replace(_:withText:)`. Edits inside the marked text stay there; an edit that starts in the leading
    /// placeholder becomes one backspace per deleted leading character plus the new text; an edit that starts in
    /// the trailing placeholder deletes nothing on the remote. The placeholders are whole again afterwards.
    public func replace(_ range: NSRange, with text: String) -> [InputEvent] {
        let target = clamp(range)
        if let marked = markedRange, target.location >= marked.location, target.location <= marked.location + marked.length {
            let local = NSRange(location: target.location - marked.location,
                                length: min(target.length, marked.length - (target.location - marked.location)))
            markedText = (markedText as NSString).replacingCharacters(in: local, with: text)
            markedSelection = NSRange(location: local.location + (text as NSString).length, length: 0)
            return []
        }
        // Each leading placeholder character in the range is one character deleted before the caret (one
        // backspace); marked characters in the range leave the composition without being sent; characters in
        // the trailing placeholder were never sent. Then the replacement is typed.
        let anchor = Self.anchorOffset
        let deletedLeading = max(0, min(target.location + target.length, anchor) - target.location)
        if let marked = markedRange, target.location + target.length > marked.location {
            let cut = target.location + target.length - marked.location
            markedText = (markedText as NSString).replacingCharacters(
                in: NSRange(location: 0, length: min(cut, marked.length)), with: "")
        }
        markedSelection = NSRange(location: markedLength, length: 0)
        return [InputEvent](repeating: .backspace, count: deletedLeading) + Self.events(for: text)
    }

    private func clearMarked() {
        markedText = ""
        markedSelection = NSRange(location: 0, length: 0)
    }

    static func events(for text: String) -> [InputEvent] {
        guard !text.isEmpty else { return [] }
        var events: [InputEvent] = []
        var current = ""
        // Swift folds "\r\n" into one Character, so each line break is one event; only a bare CR is Enter.
        for character in text {
            if character == "\r\n" || character == "\r" || character == "\n" {
                if !current.isEmpty { events.append(.text(current)); current = "" }
                events.append(character == "\r" ? .enter : .newline)
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { events.append(.text(current)) }
        return events
    }
}
