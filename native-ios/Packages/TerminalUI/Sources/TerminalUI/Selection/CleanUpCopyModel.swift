import CoreGraphics
import Foundation
import ShinL10n

public final class CleanUpCopyModel {
    public let source: String
    public var draft: String
    public private(set) var undoText: String?
    public private(set) var errorMessage: String?
    public var joinParagraphs = true
    public var removeQuotePrefix = false
    public var repairLinks = false

    /// `source` is the exact selection, so Restore original always gets it. `reflowed` (the #772 agent reflow)
    /// is the basis of the first draft when the caller has it, so a hard-wrapped agent answer opens without the
    /// quote gutter; otherwise the draft is tidy(`source`), as before.
    public init(source: String, reflowed: String? = nil) {
        self.source = source
        let basis = reflowed ?? source
        let initial = (try? CanvasCopy.tidy(basis)) ?? basis
        draft = initial
        undoText = initial != source ? source : nil
    }

    public var canCopy: Bool { !draft.isEmpty }
    public var offersAIAction: Bool { false }

    public var options: TerminalCopyOptions {
        TerminalCopyOptions(joinParagraphs: joinParagraphs, removeQuotePrefix: removeQuotePrefix, repairLinks: repairLinks)
    }

    public func applyCleanup() {
        do {
            replaceDraft(try CanvasCopy.tidy(draft, options: options))
        } catch {
            errorMessage = L10n.Terminal.cleanUpTooLong
        }
    }

    public func restoreOriginal() {
        replaceDraft(source)
    }

    public func undoChange() {
        guard let undoText else { return }
        draft = undoText
        self.undoText = nil
        errorMessage = nil
    }

    public func cancel() {
        errorMessage = nil
    }

    @discardableResult
    public func copyDraft(write: (String) -> Bool) -> Bool {
        guard canCopy else { return false }
        if write(draft) {
            errorMessage = nil
            return true
        }
        errorMessage = L10n.Terminal.cleanUpClipboardFailed
        return false
    }

    private func replaceDraft(_ text: String) {
        if draft == text { return }
        undoText = draft
        draft = text
        errorMessage = nil
    }
}

public enum CleanUpCopyPanelLayout {
    public static func smallPhonePreviewHeight(containerHeight: Double, keyboardHeight: Double) -> Double {
        max(containerHeight - keyboardHeight, 0)
    }
}
