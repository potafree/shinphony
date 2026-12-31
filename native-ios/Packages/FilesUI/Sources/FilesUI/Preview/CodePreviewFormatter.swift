import ShinL10n
#if canImport(UIKit)
import Foundation
import ShinDesign
import UIKit

/// Monospaced, line-numbered code rendering for the preview. Colours come
/// from ShinDesign tokens only.
enum CodePreviewFormatter {
    static func languageLabel(for name: String) -> String {
        let lower = name.lowercased()
        let ext = lower.contains(".") ? String(lower.split(separator: ".").last ?? "") : ""
        switch ext {
        case "dart": return "Dart"
        case "js", "jsx": return "JavaScript"
        case "ts", "tsx": return "TypeScript"
        case "py": return "Python"
        case "rb": return "Ruby"
        case "go": return "Go"
        case "rs": return "Rust"
        case "java": return "Java"
        case "kt": return "Kotlin"
        case "swift": return "Swift"
        case "c", "h": return "C"
        case "cc", "cpp", "hpp": return "C++"
        case "sh", "bash", "zsh": return "Shell"
        case "json": return "JSON"
        case "yaml", "yml": return "YAML"
        case "toml": return "TOML"
        case "xml": return "XML"
        case "svg": return "SVG"
        case "html": return "HTML"
        case "css": return "CSS"
        case "sql": return "SQL"
        case "log": return L10n.Files.languageLog
        case "txt": return L10n.Files.languageText
        default: return ext.isEmpty ? L10n.Files.languageSource : ext.uppercased()
        }
    }

    static func attributed(
        text: String, name: String, theme: ShinTheme, category: UIContentSizeCategory = .large,
        lineNumbers: Bool = true
    ) -> NSAttributedString {
        _ = name
        let base = NSMutableParagraphStyle()
        base.lineSpacing = 2
        // 13 pt at the default text size; it follows the text size like the editor does (F4, B10).
        let baseFont = FilePreviewViewController.markdownCodeFont(category: category, weight: .regular)
        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: theme.text.uiColor,
            .paragraphStyle: base,
        ]
        let lineNumberAttributes: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: theme.textTertiary.uiColor,
            .paragraphStyle: base,
        ]
        let keywordAttributes: [NSAttributedString.Key: Any] = [
            .font: FilePreviewViewController.markdownCodeFont(category: category, weight: .semibold),
            .foregroundColor: theme.text.uiColor,
            .paragraphStyle: base,
        ]
        let stringAttributes: [NSAttributedString.Key: Any] = [
            .font: baseFont, .foregroundColor: theme.textSecondary.uiColor, .paragraphStyle: base,
        ]
        let commentAttributes: [NSAttributedString.Key: Any] = [
            .font: baseFont, .foregroundColor: theme.textTertiary.uiColor, .paragraphStyle: base,
        ]
        let numberAttributes: [NSAttributedString.Key: Any] = [
            .font: baseFont, .foregroundColor: theme.textSecondary.uiColor, .paragraphStyle: base,
        ]

        let keywords: Set<String> = [
            "abstract", "as", "async", "await", "break", "case", "catch", "class", "const",
            "continue", "def", "default", "do", "else", "enum", "export", "extends", "false",
            "final", "finally", "for", "from", "func", "function", "if", "import", "in",
            "interface", "let", "match", "new", "nil", "null", "return", "static", "struct",
            "switch", "this", "throw", "throws", "true", "try", "var", "void", "while",
        ]
        let lines = text.components(separatedBy: "\n")
        let width = String(lines.count).count
        let result = NSMutableAttributedString()
        for (offset, line) in lines.enumerated() {
            if lineNumbers {
                let number = String(offset + 1)
                let padded = String(repeating: " ", count: max(0, width - number.count)) + number + "  "
                result.append(NSAttributedString(string: padded, attributes: lineNumberAttributes))
            }
            result.append(highlight(line, base: baseAttributes, keyword: keywordAttributes,
                                    string: stringAttributes, comment: commentAttributes,
                                    number: numberAttributes, keywords: keywords))
            if offset < lines.count - 1 {
                result.append(NSAttributedString(string: "\n", attributes: baseAttributes))
            }
        }
        return result
    }

    private static func highlight(
        _ line: String, base: [NSAttributedString.Key: Any], keyword: [NSAttributedString.Key: Any],
        string: [NSAttributedString.Key: Any], comment: [NSAttributedString.Key: Any],
        number: [NSAttributedString.Key: Any], keywords: Set<String>
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let chars = Array(line)
        var index = 0
        while index < chars.count {
            let character = chars[index]
            if character == "\"" || character == "'" {
                let start = index
                index += 1
                var escaped = false
                while index < chars.count {
                    if escaped {
                        escaped = false
                    } else if chars[index] == "\\" {
                        escaped = true
                    } else if chars[index] == character {
                        index += 1
                        break
                    }
                    index += 1
                }
                result.append(NSAttributedString(
                    string: String(chars[start..<min(index, chars.count)]), attributes: string))
                continue
            }
            if index == 0, character == "#" {
                result.append(NSAttributedString(string: String(chars[index...]), attributes: comment))
                break
            }
            if character == "/", index + 1 < chars.count, chars[index + 1] == "/" {
                result.append(NSAttributedString(string: String(chars[index...]), attributes: comment))
                break
            }
            if character.isLetter || character == "_" {
                let start = index
                index += 1
                while index < chars.count, chars[index].isLetter || chars[index].isNumber || chars[index] == "_" {
                    index += 1
                }
                let word = String(chars[start..<index])
                result.append(NSAttributedString(
                    string: word, attributes: keywords.contains(word) ? keyword : base))
                continue
            }
            if character.isNumber {
                let start = index
                index += 1
                while index < chars.count, chars[index].isNumber || chars[index] == "." { index += 1 }
                result.append(NSAttributedString(string: String(chars[start..<index]), attributes: number))
                continue
            }
            result.append(NSAttributedString(string: String(character), attributes: base))
            index += 1
        }
        return result
    }
}
#endif
