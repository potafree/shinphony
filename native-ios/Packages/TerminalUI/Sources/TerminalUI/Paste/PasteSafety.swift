import Foundation
import ShinL10n
import TerminalCore

public enum PasteDecision: Equatable {
    case empty
    case send
    case needsConfirmation
}

public enum PasteSafety {
    public static var confirmationTitle: String { L10n.TerminalKit.pasteMultipleTitle }
    public static var confirmationAction: String { L10n.TerminalKit.pasteAnyway }

    public static func decide(text: String, bracketed: Bool) -> PasteDecision {
        if text.isEmpty { return .empty }
        if bracketed { return .send }
        if text.unicodeScalars.contains(where: { $0 == "\n" || $0 == "\r" }) { return .needsConfirmation }
        return .send
    }

    public static func bytes(text: String, bracketed: Bool) throws -> [UInt8] {
        if needsXtermRules(text) {
            return Array(xtermPaste(text, bracketed: bracketed).utf8)
        }
        return try encodePaste(text, bracketed: bracketed)
    }

    public static func needsXtermRules(_ text: String) -> Bool {
        if text.contains("\r\n") { return true }
        for scalar in text.unicodeScalars {
            let value = scalar.value
            if value <= 0x08 || value == 0x0B || value == 0x0C || (0x0E ... 0x1F).contains(value) || (0x7F ... 0x9F).contains(value) {
                return true
            }
        }
        return false
    }

    public static func xtermPaste(_ text: String, bracketed: Bool) -> String {
        if bracketed {
            let stripped = text.unicodeScalars.filter { $0.value != 0x1B && !(0x80 ... 0x9F).contains($0.value) }
            return "\u{1b}[200~" + String(String.UnicodeScalarView(stripped)) + "\u{1b}[201~"
        }
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        var result = ""
        result.reserveCapacity(normalized.count)
        for scalar in normalized.unicodeScalars {
            result.unicodeScalars.append(scalar.value == 0x0A ? "\r" : scalar)
        }
        return result
    }
}
