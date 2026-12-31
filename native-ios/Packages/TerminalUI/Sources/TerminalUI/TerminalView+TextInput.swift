#if os(iOS)
import ShinL10n
import UIKit

/// Per-view state of the spacebar-trackpad (P2-1) floating-cursor gesture.
struct CursorTrackpadState {
    /// The keyboard was composing when the gesture began: send nothing.
    var suppressed = false
    /// The caret rect frozen for the gesture, so the remote echo of our own
    /// arrows cannot feed back into UIKit's next update.
    var frozenCaret: CGRect?
    var tracker = CursorTrackpadTracker()
    var haptics = UISelectionFeedbackGenerator()
    var lastHaptic = -Double.infinity
    /// Apple's floating cursor is active: it already sends arrows, so selection changes are ignored.
    var floatingActive = false
    /// A re-sync of the keyboard's document context is queued (#941 PR B).
    var selectionResyncPending = false

    mutating func reset() {
        floatingActive = false
        suppressed = false
        frozenCaret = nil
        tracker = CursorTrackpadTracker()
        lastHaptic = -Double.infinity
    }
}

extension TerminalView {
    /// #941 PR A: the newest zero-PII input-trace lines (for tests and G1).
    public var recentInputTraceLines: [String] { controller.inputTrace.lines }
}

/// A UTF-16 offset in `InputComposer.document`.
final class ComposerPosition: UITextPosition {
    let offset: Int
    init(_ offset: Int) { self.offset = offset }
}

final class ComposerRange: UITextRange {
    let range: NSRange
    init(_ range: NSRange) { self.range = range }
    convenience init(from: Int, to: Int) {
        self.init(NSRange(location: min(from, to), length: abs(to - from)))
    }
    override var start: UITextPosition { ComposerPosition(range.location) }
    override var end: UITextPosition { ComposerPosition(range.location + range.length) }
    override var isEmpty: Bool { range.length == 0 }
}

/// The system text-input protocol over `InputComposer` (research §1.2):
/// marked text for IMEs, `insertText`/`deleteBackward` for commits, direct
/// document edits (nine-key keyboards, M66) through `replace`. Geometry
/// points the IME at the terminal cursor.
extension TerminalView: UITextInput {
    private var composer: InputComposer { controller.composer }
    private var documentLength: Int { (composer.document as NSString).length }

    private func offset(_ position: UITextPosition) -> Int {
        min(max((position as? ComposerPosition)?.offset ?? documentLength, 0), documentLength)
    }

    private func nsRange(_ range: UITextRange) -> NSRange {
        (range as? ComposerRange)?.range ?? NSRange(location: documentLength, length: 0)
    }

    /// The document is reset after every commit; tell the keyboard so its
    /// context (and the next delete) starts from the placeholder again.
    private func notifyingDocumentChange(_ body: () -> Void) {
        textInputDelegate?.selectionWillChange(self)
        textInputDelegate?.textWillChange(self)
        body()
        textInputDelegate?.textDidChange(self)
        textInputDelegate?.selectionDidChange(self)
        afterTextInput()
    }

    // MARK: UIKeyInput

    public var hasText: Bool { composer.hasText }

    public func insertText(_ text: String) {
        reevaluatePresence()
        controller.insertText(text)
        afterTextInput()
    }

    public func deleteBackward() {
        controller.deleteBackward()
        afterTextInput()
    }

    // MARK: Document

    public func text(in range: UITextRange) -> String? {
        composer.text(in: nsRange(range))
    }

    public func replace(_ range: UITextRange, withText text: String) {
        notifyingDocumentChange { controller.replace(nsRange(range), with: text) }
    }

    public var selectedTextRange: UITextRange? {
        get { ComposerRange(composer.selectedRange) }
        set { applySelection(newValue) }
    }

    /// #941 PR B: third-party keyboards (Hisoyaka, WeType, Sogou, Baidu, Gboard) cannot call
    /// `beginFloatingCursor`; on a spacebar drag they call `adjustTextPosition(byCharacterOffset:)`, which UIKit
    /// turns into `position(from:offset:)` plus this setter. The offset from the anchor becomes arrow keys and
    /// the caret stays at the anchor, so the next drag step starts from the same place.
    private func applySelection(_ newValue: UITextRange?) {
        // A foreign UITextRange would fall back to the end of the document: eight stray right arrows.
        guard let newRange = (newValue as? ComposerRange)?.range else { return }
        if let marked = composer.markedRange {
            controller.composer.setMarkedSelection(
                NSRange(location: newRange.location - marked.location, length: newRange.length))
            return
        }
        guard !trackpad.floatingActive, newRange.length == 0 else { return }
        let delta = newRange.location - InputComposer.anchorOffset
        guard delta != 0 else { return }
        let steps = max(-8, min(8, delta))
        let sent = controller.sendCursorSteps(horizontal: steps, vertical: 0)
        controller.inputTrace.noteSelectionStep(delta: delta, steps: steps, sent: sent)
        if sent {
            let now = ProcessInfo.processInfo.systemUptime
            if now - trackpad.lastHaptic >= 0.040 {
                trackpad.lastHaptic = now
                trackpad.haptics.selectionChanged()
            }
        }
        scheduleSelectionResync()
    }

    /// Pushes a fresh before/after context to the keyboard so an unbounded drag keeps working.
    private func scheduleSelectionResync() {
        guard !trackpad.selectionResyncPending else { return }
        trackpad.selectionResyncPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.trackpad.selectionResyncPending = false
            guard self.controller.composer.markedRange == nil else { return }
            self.textInputDelegate?.selectionWillChange(self)
            self.textInputDelegate?.selectionDidChange(self)
        }
    }

    public var markedTextRange: UITextRange? {
        composer.markedRange.map(ComposerRange.init)
    }

    public var markedTextStyle: [NSAttributedString.Key: Any]? {
        get { nil }
        set {}
    }

    public func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        cancelCanvasSelectionDrag()
        controller.setMarkedText(markedText, selectedRange: selectedRange)
        afterTextInput()
    }

    public func unmarkText() {
        controller.unmarkText()
        afterTextInput()
    }

    public func insertDictationResult(_ dictationResult: [UIDictationPhrase]) {
        insertText(dictationResult.map(\.text).joined())
    }

    public var beginningOfDocument: UITextPosition { ComposerPosition(0) }
    public var endOfDocument: UITextPosition { ComposerPosition(documentLength) }

    public func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
        ComposerRange(from: offset(fromPosition), to: offset(toPosition))
    }

    public func position(from position: UITextPosition, offset delta: Int) -> UITextPosition? {
        let target = offset(position) + delta
        guard target >= 0, target <= documentLength else { return nil }
        return ComposerPosition(target)
    }

    public func position(from position: UITextPosition, in direction: UITextLayoutDirection,
                         offset delta: Int) -> UITextPosition? {
        switch direction {
        case .left, .up: return self.position(from: position, offset: -delta)
        default: return self.position(from: position, offset: delta)
        }
    }

    public func compare(_ position: UITextPosition, to other: UITextPosition) -> ComparisonResult {
        let a = offset(position), b = offset(other)
        return a < b ? .orderedAscending : (a > b ? .orderedDescending : .orderedSame)
    }

    public func offset(from: UITextPosition, to toPosition: UITextPosition) -> Int {
        offset(toPosition) - offset(from)
    }

    public var inputDelegate: UITextInputDelegate? {
        get { textInputDelegate }
        set { textInputDelegate = newValue }
    }

    public var tokenizer: UITextInputTokenizer { textTokenizer }

    public func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? {
        switch direction {
        case .left, .up: return range.start
        default: return range.end
        }
    }

    public func characterRange(byExtending position: UITextPosition,
                               in direction: UITextLayoutDirection) -> UITextRange? {
        let at = offset(position)
        switch direction {
        case .left, .up: return ComposerRange(from: max(at - 1, 0), to: at)
        default: return ComposerRange(from: at, to: min(at + 1, documentLength))
        }
    }

    public func baseWritingDirection(for position: UITextPosition,
                                     in direction: UITextStorageDirection) -> NSWritingDirection {
        .leftToRight
    }

    public func setBaseWritingDirection(_ writingDirection: NSWritingDirection, for range: UITextRange) {}

    // MARK: Geometry: everything sits at the terminal cursor

    public func firstRect(for range: UITextRange) -> CGRect {
        let caret = caretRectInView()
        // The cursor row is outside the shifted window: no IME anchor.
        guard !caret.isEmpty else { return .zero }
        let marked = composer.markedText as NSString
        let width = max(caret.width, CGFloat(marked.length) * caret.width)
        return CGRect(x: caret.minX, y: caret.minY, width: min(width, max(bounds.width - caret.minX, caret.width)),
                      height: caret.height)
    }

    public func caretRect(for position: UITextPosition) -> CGRect {
        // Frozen while the spacebar trackpad is active (P2-1): UIKit must not
        // chase the remote echo of our own arrows. A cursor outside the
        // shifted window has no rect: `.zero`, as in Build 248 (#941 PR A
        // reverts bedfb569's last-row fallback until Gate G1 decides).
        let caret = trackpad.frozenCaret ?? caretRectInView()
        let result = caret.isEmpty ? .zero : CGRect(x: caret.minX, y: caret.minY, width: 2, height: caret.height)
        controller.inputTrace.noteCaretQuery(
            result: result, caretIsEmpty: caret.isEmpty, bounds: bounds,
            windowShiftRows: controller.windowShiftRows, shownRows: controller.shownRows,
            scrollOffset: terminal.scrollbar().offset, isFollowing: controller.follow.isFollowing,
            isAltScreen: terminal.isAltScreen, cursorVisibleMode: terminal.cursorVisibleMode,
            cursorCol: terminal.cursorX, cursorScreenRow: terminal.cursorScreenRow)
        return result
    }

    // MARK: Floating cursor (spacebar trackpad, P2-1)

    /// The keyboard holds the space bar: freeze the caret rect UIKit uses for
    /// the gesture, so the remote echo of our own arrows cannot feed back
    /// into the next update. While an IME is composing this is a no-op.
    @objc public func beginFloatingCursor(at point: CGPoint) {
        cancelCanvasSelectionDrag()
        trackpad.floatingActive = true
        trackpad.suppressed = controller.composer.markedRange != nil
        let frozen = caretRectInView()
        trackpad.frozenCaret = frozen
        trackpad.tracker.begin(point)
        trackpad.haptics.prepare()
        controller.inputTrace.noteBegin(at: point, bounds: bounds, suppressed: trackpad.suppressed,
                                        frozenCaret: frozen)
    }

    /// Turn the drag into terminal arrow keys. `markedText` (Pinyin / nine-key)
    /// is a complete no-op so the composition is never disturbed.
    @objc public func updateFloatingCursor(at point: CGPoint) {
        guard !trackpad.suppressed, controller.composer.markedRange == nil else {
            controller.inputTrace.noteSuppressedUpdate()
            return
        }
        let cell = controller.cellSize
        let hStep = min(max(Double(cell.width), 6), 14)
        let vStep = min(max(Double(cell.height), 14), 24)
        let steps = trackpad.tracker.update(point, hStep: hStep, vStep: vStep,
                                            requireVerticalDominance: !terminal.isAltScreen)
        let sent = controller.sendCursorSteps(horizontal: steps.h, vertical: steps.v)
        controller.inputTrace.noteUpdate(at: point, bounds: bounds, steps: (steps.h, steps.v), sent: sent)
        guard sent else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - trackpad.lastHaptic >= 0.040 else { return }
        trackpad.lastHaptic = now
        trackpad.haptics.selectionChanged()
    }

    /// The gesture ended; the input document and `inputDelegate` are never
    /// touched by the trackpad.
    @objc public func endFloatingCursor() {
        trackpad.reset()
        controller.inputTrace.noteEnd()
    }

    public func selectionRects(for range: UITextRange) -> [UITextSelectionRect] { [] }

    /// The caret, not the end of the document: UIKit sets the answer back as the selection, and the end would
    /// read as eight steps to the right.
    public func closestPosition(to point: CGPoint) -> UITextPosition? {
        ComposerPosition(composer.selectedRange.location)
    }

    public func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? {
        let r = nsRange(range)
        return ComposerPosition(min(max(composer.selectedRange.location, r.location), r.location + r.length))
    }

    public func characterRange(at point: CGPoint) -> UITextRange? { nil }

    // MARK: Traits: a terminal wants exactly what was typed

    public var autocorrectionType: UITextAutocorrectionType { get { .no } set {} }
    public var autocapitalizationType: UITextAutocapitalizationType { get { .none } set {} }
    public var spellCheckingType: UITextSpellCheckingType { get { .no } set {} }
    public var smartQuotesType: UITextSmartQuotesType { get { .no } set {} }
    public var smartDashesType: UITextSmartDashesType { get { .no } set {} }
    public var smartInsertDeleteType: UITextSmartInsertDeleteType { get { .no } set {} }
    public var inlinePredictionType: UITextInlinePredictionType { get { .no } set {} }
    public var keyboardType: UIKeyboardType { get { .default } set {} }
    /// #906 §2.2: iOS keeps the terminal's keyboard language apart from the composer's. The keyboard is never
    /// `.asciiCapable`: CJK input must still reach remote TUIs.
    override public var textInputContextIdentifier: String? { ShinTextInputContext.terminalShell.rawValue }
    public var keyboardAppearance: UIKeyboardAppearance {
        get {
            updateTraitsIfNeeded()
            return traitCollection.userInterfaceStyle == .dark ? .dark : .light
        }
        set {}
    }
    public var returnKeyType: UIReturnKeyType { get { .default } set {} }
}
#endif
