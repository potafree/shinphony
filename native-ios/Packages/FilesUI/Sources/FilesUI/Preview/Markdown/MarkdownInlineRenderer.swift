#if canImport(UIKit)
import Foundation
import ShinDesign
import ShinMarkdown
import UIKit

/// Converts Markdown inline spans to attributed text with ShinDesign type roles and theme colours.
@MainActor
struct MarkdownInlineRenderer {
    let theme: ShinTheme
    let category: UIContentSizeCategory

    private struct Style {
        var bold: Bool
        var italic = false
        var strike = false
        var link: URL?
    }

    func baseFont(_ role: ShinTextRole) -> UIFont {
        ShinTypography.font(for: role, category: category)
    }

    func render(
        _ inlines: [MarkdownInline], role: ShinTextRole, color: ShinColor, bold: Bool = false,
        alignment: NSTextAlignment = .natural
    ) -> NSAttributedString {
        let base = baseFont(role)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = ceil(base.pointSize * 0.18)
        paragraph.alignment = alignment
        let result = NSMutableAttributedString()
        append(inlines, to: result, style: Style(bold: bold), base: base, color: color, paragraph: paragraph)
        return result
    }

    static func url(from destination: String) -> URL? {
        let trimmed = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed) { return url }
        return trimmed.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init(string:))
    }

    private func font(_ base: UIFont, style: Style) -> UIFont {
        var traits = base.fontDescriptor.symbolicTraits
        if style.bold { traits.insert(.traitBold) }
        if style.italic { traits.insert(.traitItalic) }
        guard traits != base.fontDescriptor.symbolicTraits,
              let descriptor = base.fontDescriptor.withSymbolicTraits(traits) else { return base }
        return UIFont(descriptor: descriptor, size: base.pointSize)
    }

    private func attributes(
        _ style: Style, base: UIFont, color: ShinColor, paragraph: NSParagraphStyle
    ) -> [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font(base, style: style), .foregroundColor: color.uiColor, .paragraphStyle: paragraph,
        ]
        if style.strike { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if let link = style.link {
            attributes[.link] = link
            attributes[.foregroundColor] = theme.accent.uiColor
            attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        return attributes
    }

    private func append(
        _ inlines: [MarkdownInline], to result: NSMutableAttributedString, style: Style, base: UIFont,
        color: ShinColor, paragraph: NSParagraphStyle
    ) {
        for inline in inlines {
            switch inline {
            case .text(let text):
                result.append(NSAttributedString(string: text, attributes: attributes(style, base: base, color: color, paragraph: paragraph)))
            case .strong(let children):
                var inner = style
                inner.bold = true
                append(children, to: result, style: inner, base: base, color: color, paragraph: paragraph)
            case .emphasis(let children):
                var inner = style
                inner.italic = true
                append(children, to: result, style: inner, base: base, color: color, paragraph: paragraph)
            case .strikethrough(let children):
                var inner = style
                inner.strike = true
                append(children, to: result, style: inner, base: base, color: color, paragraph: paragraph)
            case .code(let code):
                var codeAttributes = attributes(style, base: base, color: color, paragraph: paragraph)
                codeAttributes[.font] = UIFont.monospacedSystemFont(
                    ofSize: base.pointSize * 0.88, weight: style.bold ? .semibold : .regular)
                codeAttributes[.backgroundColor] = theme.text.withAlpha(theme.isDark ? 0.12 : 0.07).uiColor
                result.append(NSAttributedString(string: code, attributes: codeAttributes))
            case .link(let destination, let children):
                var inner = style
                inner.link = Self.url(from: destination) ?? style.link
                append(children, to: result, style: inner, base: base, color: color, paragraph: paragraph)
            case .image(let source, let alt):
                appendImage(source: source, alt: alt, to: result, style: style, base: base, paragraph: paragraph)
            case .softBreak:
                result.append(NSAttributedString(string: " ", attributes: attributes(style, base: base, color: color, paragraph: paragraph)))
            case .hardBreak:
                result.append(NSAttributedString(string: "\u{2028}", attributes: attributes(style, base: base, color: color, paragraph: paragraph)))
            }
        }
    }

    private func appendImage(
        source: String, alt: String, to result: NSMutableAttributedString, style: Style, base: UIFont,
        paragraph: NSParagraphStyle
    ) {
        var imageStyle = style
        imageStyle.italic = true
        let textAttributes = attributes(imageStyle, base: base, color: theme.textSecondary, paragraph: paragraph)
        let configuration = UIImage.SymbolConfiguration(pointSize: base.pointSize * 0.9, weight: .regular)
        if let symbol = UIImage(systemName: "photo", withConfiguration: configuration)?
            .withTintColor(theme.textSecondary.uiColor, renderingMode: .alwaysOriginal) {
            let attachment = NSTextAttachment(image: symbol)
            let icon = NSMutableAttributedString(attachment: attachment)
            icon.addAttributes(textAttributes, range: NSRange(location: 0, length: icon.length))
            result.append(icon)
            result.append(NSAttributedString(string: "\u{00A0}", attributes: textAttributes))
        }
        let label = alt.isEmpty ? (source as NSString).lastPathComponent : alt
        result.append(NSAttributedString(string: label, attributes: textAttributes))
    }
}
#endif
