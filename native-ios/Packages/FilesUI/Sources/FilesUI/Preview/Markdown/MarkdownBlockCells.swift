#if canImport(UIKit)
import Foundation
import ShinDesign
import ShinMarkdown
import UIKit

/// A top-level Markdown row: `spacingBefore` separates it from the previous row.
class MarkdownBlockCell: UICollectionViewCell {
    private var topSpacing: NSLayoutConstraint?

    func host(_ content: UIView) {
        backgroundConfiguration = UIBackgroundConfiguration.clear()
        var constraints = markdownPin(content, in: contentView)
        topSpacing = constraints[0]
        constraints[3].priority = .required - 1
        NSLayoutConstraint.activate(constraints)
    }

    func setSpacingBefore(_ spacing: CGFloat) {
        topSpacing?.constant = spacing
    }
}

final class MarkdownHeadingCell: MarkdownBlockCell {
    let textView = MarkdownTextView()
    let divider = UIView()
    private(set) var level = 0
    private var dividerHeight: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        let stack = UIStackView(arrangedSubviews: [textView, divider])
        stack.axis = .vertical
        stack.spacing = CGFloat(ShinSpacing.sm)
        let height = divider.heightAnchor.constraint(equalToConstant: 0.5)
        dividerHeight = height
        height.isActive = true
        host(stack)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(level: Int, inlines: [MarkdownInline], context: MarkdownRenderContext) {
        self.level = level
        textView.configure(context.heading(level: level, inlines: inlines), theme: context.theme, openLink: context.openLink)
        textView.accessibilityTraits = .header
        divider.backgroundColor = context.theme.hairline.uiColor
        divider.isHidden = level > 2
    }

    override func layoutSubviews() {
        dividerHeight?.constant = markdownHairline(self)
        super.layoutSubviews()
    }
}

final class MarkdownParagraphCell: MarkdownBlockCell {
    let textView = MarkdownTextView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        host(textView)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(_ inlines: [MarkdownInline], context: MarkdownRenderContext) {
        textView.configure(context.paragraph(inlines), theme: context.theme, openLink: context.openLink)
    }
}

final class MarkdownListCell: MarkdownBlockCell {
    let listView = MarkdownListView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        host(listView)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(ordered: Bool, start: Int, items: [MarkdownListItem], digits: Int, context: MarkdownRenderContext) {
        listView.configure(ordered: ordered, start: start, items: items, depth: 0, digits: digits, context: context)
    }
}

final class MarkdownQuoteCalloutCell: MarkdownBlockCell {
    let quoteView = MarkdownQuoteView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        host(quoteView)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(kind: MarkdownCalloutKind?, blocks: [MDBlock], context: MarkdownRenderContext) {
        quoteView.configure(kind: kind, blocks: blocks, context: context, depth: 0)
    }
}

final class MarkdownCodeBlockCell: MarkdownBlockCell {
    private(set) var codeView: MarkdownCodeBlockView!

    func configure(language: String?, code: String, isMermaid: Bool, context: MarkdownRenderContext) {
        if codeView == nil {
            let view = MarkdownCodeBlockView(theme: context.theme)
            codeView = view
            host(view)
        }
        codeView.configure(language: language, code: code, isMermaid: isMermaid, context: context)
    }

    override func systemLayoutSizeFitting(
        _ targetSize: CGSize, withHorizontalFittingPriority horizontal: UILayoutPriority,
        verticalFittingPriority vertical: UILayoutPriority
    ) -> CGSize {
        codeView?.fitDiagram(toWidth: targetSize.width)
        return super.systemLayoutSizeFitting(
            targetSize, withHorizontalFittingPriority: horizontal, verticalFittingPriority: vertical)
    }
}

final class MarkdownTableCell: MarkdownBlockCell {
    let tableView = MarkdownTableView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        host(tableView)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(
        alignments: [MarkdownAlignment], headers: [[MarkdownInline]], rows: [[[MarkdownInline]]],
        context: MarkdownRenderContext
    ) {
        tableView.configure(alignments: alignments, headers: headers, rows: rows, context: context)
    }
}

final class MarkdownRuleCell: MarkdownBlockCell {
    private let rule = MarkdownRuleView()
    var line: UIView { rule.line }

    override init(frame: CGRect) {
        super.init(frame: frame)
        host(rule)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(context: MarkdownRenderContext) {
        rule.configure(theme: context.theme)
    }
}
#endif
