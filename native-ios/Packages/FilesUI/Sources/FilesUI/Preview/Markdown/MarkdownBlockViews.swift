import ShinL10n
#if canImport(UIKit)
import Foundation
import ShinDesign
import ShinMarkdown
import UIKit

@MainActor
struct MarkdownRenderContext {
    let theme: ShinTheme
    let category: UIContentSizeCategory
    var textColor: ShinColor
    var openLink: (URL) -> Void
    var copyCode: (String) -> Void
    var mermaidLayout: (String) -> Result<MermaidDiagram, MermaidLayoutError>? = { _ in nil }
    var expandMermaid: (String, MermaidDiagram) -> Void = { _, _ in }

    var inline: MarkdownInlineRenderer { MarkdownInlineRenderer(theme: theme, category: category) }

    var codeSurface: ShinColor { theme.text.withAlpha(theme.isDark ? 0.05 : 0.035).composited(over: theme.raised) }
    var tableHeaderSurface: ShinColor { theme.text.withAlpha(theme.isDark ? 0.07 : 0.045).composited(over: theme.raised) }

    func calloutColor(_ kind: MarkdownCalloutKind) -> ShinColor {
        switch kind {
        case .note: theme.info
        case .tip: theme.success
        case .important: theme.conflict
        case .warning: theme.warning
        case .caution: theme.danger
        }
    }

    func calloutSurface(_ kind: MarkdownCalloutKind) -> ShinColor {
        calloutColor(kind).withAlpha(theme.isDark ? 0.10 : 0.06).composited(over: theme.raised)
    }

    static func headingRole(_ level: Int) -> ShinTextRole {
        switch level {
        case 1: .title1
        case 2: .title2
        case 3: .title3
        case 4: .headline
        case 5: .subheadline
        default: .footnote
        }
    }

    func heading(level: Int, inlines: [MarkdownInline]) -> NSAttributedString {
        inline.render(
            inlines, role: Self.headingRole(level), color: level >= 6 ? theme.textSecondary : textColor, bold: true)
    }

    func paragraph(_ inlines: [MarkdownInline]) -> NSAttributedString {
        inline.render(inlines, role: .body, color: textColor)
    }
}

@MainActor
enum MarkdownBlockViewFactory {
    static func makeView(for block: MDBlock, context: MarkdownRenderContext, depth: Int) -> UIView {
        switch block {
        case .heading(let level, let inlines):
            let view = MarkdownTextView()
            view.configure(context.heading(level: level, inlines: inlines), theme: context.theme, openLink: context.openLink)
            return view
        case .paragraph(let inlines):
            let view = MarkdownTextView()
            view.configure(context.paragraph(inlines), theme: context.theme, openLink: context.openLink)
            return view
        case .codeBlock(let language, let code):
            let view = MarkdownCodeBlockView(theme: context.theme)
            view.configure(language: language, code: code, isMermaid: block.isMermaid, context: context)
            return view
        case .blockquote(let children):
            let view = MarkdownQuoteView()
            view.configure(kind: nil, blocks: children, context: context, depth: depth)
            return view
        case .callout(let kind, let children):
            let view = MarkdownQuoteView()
            view.configure(kind: kind, blocks: children, context: context, depth: depth)
            return view
        case .list(let ordered, let start, let items):
            let view = MarkdownListView()
            let digits = String(start + max(0, items.count - 1)).count
            view.configure(ordered: ordered, start: start, items: items, depth: depth, digits: digits, context: context)
            return view
        case .table(let alignments, let headers, let rows):
            let view = MarkdownTableView()
            view.configure(alignments: alignments, headers: headers, rows: rows, context: context)
            return view
        case .thematicBreak:
            let view = MarkdownRuleView()
            view.configure(theme: context.theme)
            return view
        }
    }

    static func stack(_ blocks: [MDBlock], context: MarkdownRenderContext, depth: Int) -> [UIView] {
        blocks.map { makeView(for: $0, context: context, depth: depth) }
    }
}

func markdownHairline(_ view: UIView) -> CGFloat {
    1 / max(1, view.traitCollection.displayScale)
}

func markdownPin(_ child: UIView, in parent: UIView, insets: NSDirectionalEdgeInsets = .zero) -> [NSLayoutConstraint] {
    child.translatesAutoresizingMaskIntoConstraints = false
    parent.addSubview(child)
    return [
        child.topAnchor.constraint(equalTo: parent.topAnchor, constant: insets.top),
        child.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: insets.leading),
        child.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -insets.trailing),
        child.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -insets.bottom),
    ]
}

/// Selectable, non-scrolling rich text; link taps go to `onOpenLink`.
final class MarkdownTextView: UITextView, UITextViewDelegate {
    var onOpenLink: ((URL) -> Void)?

    init() {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        super.init(frame: .zero, textContainer: container)
        isEditable = false
        isSelectable = true
        isScrollEnabled = false
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        backgroundColor = .clear
        adjustsFontForContentSizeCategory = false
        dataDetectorTypes = []
        delegate = self
        setContentCompressionResistancePriority(.required, for: .vertical)
        setContentHuggingPriority(.required, for: .vertical)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(_ text: NSAttributedString, theme: ShinTheme, openLink: @escaping (URL) -> Void) {
        linkTextAttributes = [
            .foregroundColor: theme.accent.uiColor, .underlineStyle: NSUnderlineStyle.single.rawValue,
        ]
        attributedText = text
        accessibilityLabel = text.string
        onOpenLink = openLink
        invalidateIntrinsicContentSize()
    }

    @discardableResult
    func activateLink(at location: Int) -> Bool {
        guard location >= 0, location < attributedText.length,
              let url = attributedText.attribute(.link, at: location, effectiveRange: nil) as? URL else { return false }
        onOpenLink?(url)
        return true
    }

    func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
        guard case .link(let url) = textItem.content else { return defaultAction }
        return UIAction { [weak self] _ in self?.onOpenLink?(url) }
    }
}

/// Bulleted, numbered and task list items; nested lists indent under their item's text.
final class MarkdownListView: UIView {
    private(set) var depth = 0
    private(set) var taskStates: [Bool] = []
    private(set) var checkboxViews: [UIImageView] = []
    private(set) var checkboxSymbolNames: [String] = []
    private(set) var markerTexts: [String] = []
    private(set) var nestedListCount = 0
    private let stack = UIStackView()

    init() {
        super.init(frame: .zero)
        stack.axis = .vertical
        stack.spacing = CGFloat(ShinSpacing.xs)
        NSLayoutConstraint.activate(markdownPin(stack, in: self))
    }

    required init?(coder: NSCoder) { fatalError() }

    static func bullet(depth: Int) -> String {
        ["\u{2022}", "\u{25E6}", "\u{25AA}"][depth % 3]
    }

    func configure(
        ordered: Bool, start: Int, items: [MarkdownListItem], depth: Int, digits: Int, context: MarkdownRenderContext
    ) {
        self.depth = depth
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        taskStates = []
        checkboxViews = []
        checkboxSymbolNames = []
        markerTexts = []
        nestedListCount = 0
        let body = context.inline.baseFont(.body)
        let lineHeight = ceil(body.lineHeight)
        let numberWidth = ceil((String(repeating: "8", count: max(1, digits)) + ".").size(withAttributes: [.font: body]).width)
        let compact = context.category.isAccessibilityCategory
        let bulletWidth = ceil(body.pointSize * (compact ? 0.5 : 0.9))
        for (index, item) in items.enumerated() {
            let marker: UIView
            if let checked = item.taskChecked {
                let symbol = checked ? "checkmark.square.fill" : "square"
                let image = UIImageView(image: UIImage(
                    systemName: symbol,
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: body.pointSize * 0.95, weight: .regular)))
                image.tintColor = checked ? context.theme.accent.uiColor : context.theme.textTertiary.uiColor
                image.contentMode = .center
                let box = UIView()
                image.translatesAutoresizingMaskIntoConstraints = false
                box.addSubview(image)
                NSLayoutConstraint.activate([
                    box.heightAnchor.constraint(equalToConstant: lineHeight),
                    box.widthAnchor.constraint(equalToConstant: ceil(body.pointSize * 1.15)),
                    image.centerXAnchor.constraint(equalTo: box.centerXAnchor),
                    image.centerYAnchor.constraint(equalTo: box.centerYAnchor),
                ])
                taskStates.append(checked)
                checkboxViews.append(image)
                checkboxSymbolNames.append(symbol)
                marker = box
            } else {
                let label = UILabel()
                label.font = body
                label.textColor = context.theme.textSecondary.uiColor
                label.text = ordered ? "\(start + index)." : Self.bullet(depth: depth)
                label.textAlignment = ordered ? .right : .center
                label.widthAnchor.constraint(equalToConstant: ordered ? numberWidth : bulletWidth).isActive = true
                markerTexts.append(label.text ?? "")
                marker = label
            }
            marker.setContentHuggingPriority(.required, for: .horizontal)
            marker.setContentCompressionResistancePriority(.required, for: .horizontal)
            let content = UIStackView()
            content.axis = .vertical
            content.spacing = CGFloat(ShinSpacing.xs)
            let children = item.blocks.isEmpty ? [MDBlock.paragraph([])] : item.blocks
            for view in MarkdownBlockViewFactory.stack(children, context: context, depth: depth + 1) {
                if view is MarkdownListView { nestedListCount += 1 }
                content.addArrangedSubview(view)
            }
            let row = UIStackView(arrangedSubviews: [marker, content])
            row.axis = .horizontal
            row.alignment = .top
            row.spacing = CGFloat(compact && !ordered ? ShinSpacing.xs : ShinSpacing.sm)
            stack.addArrangedSubview(row)
        }
    }
}

/// Blockquotes (neutral rail) and GitHub callouts (semantic rail, tinted surface, titled).
final class MarkdownQuoteView: UIView {
    static let railWidth: CGFloat = 3
    private(set) var kind: MarkdownCalloutKind?
    let rail = UIView()
    let titleLabel = UILabel()
    private let icon = UIImageView()
    private let titleRow = UIStackView()
    private let content = UIStackView()
    private var verticalPadding: [NSLayoutConstraint] = []
    private var trailingPadding: NSLayoutConstraint?

    init() {
        super.init(frame: .zero)
        layer.cornerCurve = .continuous
        rail.translatesAutoresizingMaskIntoConstraints = false
        rail.layer.cornerRadius = Self.railWidth / 2
        addSubview(rail)
        titleLabel.numberOfLines = 0
        titleLabel.adjustsFontForContentSizeCategory = false
        icon.contentMode = .center
        icon.setContentHuggingPriority(.required, for: .horizontal)
        titleRow.addArrangedSubview(icon)
        titleRow.addArrangedSubview(titleLabel)
        titleRow.axis = .horizontal
        titleRow.alignment = .center
        titleRow.spacing = CGFloat(ShinSpacing.xs)
        content.axis = .vertical
        content.spacing = CGFloat(ShinSpacing.sm)
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        let top = content.topAnchor.constraint(equalTo: topAnchor)
        let bottom = bottomAnchor.constraint(equalTo: content.bottomAnchor)
        let trailing = trailingAnchor.constraint(equalTo: content.trailingAnchor)
        verticalPadding = [top, bottom]
        trailingPadding = trailing
        NSLayoutConstraint.activate([
            rail.leadingAnchor.constraint(equalTo: leadingAnchor),
            rail.topAnchor.constraint(equalTo: topAnchor),
            rail.bottomAnchor.constraint(equalTo: bottomAnchor),
            rail.widthAnchor.constraint(equalToConstant: Self.railWidth),
            content.leadingAnchor.constraint(equalTo: rail.trailingAnchor, constant: ShinSpacing.md),
            top, bottom, trailing,
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    static func title(_ kind: MarkdownCalloutKind) -> String {
        switch kind {
        case .note: L10n.Files.markdownCalloutNote
        case .tip: L10n.Files.markdownCalloutTip
        case .important: L10n.Files.markdownCalloutImportant
        case .warning: L10n.Files.markdownCalloutWarning
        case .caution: L10n.Files.markdownCalloutCaution
        }
    }

    static func symbol(_ kind: MarkdownCalloutKind) -> String {
        switch kind {
        case .note: "info.circle"
        case .tip: "lightbulb"
        case .important: "exclamationmark.bubble"
        case .warning: "exclamationmark.triangle"
        case .caution: "exclamationmark.octagon"
        }
    }

    func configure(kind: MarkdownCalloutKind?, blocks: [MDBlock], context: MarkdownRenderContext, depth: Int) {
        self.kind = kind
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        var inner = context
        let padding: CGFloat
        if let kind {
            let color = context.calloutColor(kind)
            backgroundColor = context.calloutSurface(kind).uiColor
            layer.cornerRadius = ShinRadius.controlContinuous
            clipsToBounds = true
            rail.backgroundColor = color.uiColor
            let font = context.inline.baseFont(.subheadline)
            titleLabel.font = UIFont(
                descriptor: font.fontDescriptor.withSymbolicTraits(.traitBold) ?? font.fontDescriptor, size: font.pointSize)
            titleLabel.textColor = color.uiColor
            titleLabel.text = Self.title(kind)
            icon.image = UIImage(
                systemName: Self.symbol(kind),
                withConfiguration: UIImage.SymbolConfiguration(pointSize: font.pointSize, weight: .semibold))
            icon.tintColor = color.uiColor
            titleLabel.isHidden = false
            content.addArrangedSubview(titleRow)
            titleRow.isHidden = false
            padding = CGFloat(ShinSpacing.md)
        } else {
            backgroundColor = .clear
            layer.cornerRadius = .zero
            clipsToBounds = false
            rail.backgroundColor = context.theme.border.uiColor
            titleLabel.isHidden = true
            titleLabel.text = nil
            titleRow.isHidden = true
            inner.textColor = context.theme.textSecondary
            padding = 0
        }
        verticalPadding.forEach { $0.constant = padding }
        trailingPadding?.constant = padding
        for view in MarkdownBlockViewFactory.stack(blocks, context: inner, depth: depth) {
            content.addArrangedSubview(view)
        }
    }
}

/// A capsule label (the Mermaid language pill).
final class MarkdownPillLabel: UILabel {
    private let insets = UIEdgeInsets(top: 2, left: CGFloat(ShinSpacing.sm), bottom: 2, right: CGFloat(ShinSpacing.sm))

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + insets.left + insets.right, height: size.height + insets.top + insets.bottom)
    }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: insets))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = min(CGFloat(ShinRadius.pill), bounds.height / 2)
    }
}

/// Fenced code: a language (or Mermaid) header with Copy, and horizontally scrolling highlighted code.
final class MarkdownCodeBlockView: UIView {
    private(set) var isMermaid = false
    private(set) var isShowingCopied = false
    let languageLabel = UILabel()
    let mermaidPill = MarkdownPillLabel()
    let scrollView = UIScrollView()
    let copyButton: ShinIconButton
    let sourceToggleButton: ShinIconButton
    let expandButton: ShinIconButton
    let diagramScrollView = UIScrollView()
    let diagramView: MermaidDiagramView
    private(set) var hasDiagram = false
    private(set) var isShowingDiagram = false
    private let codeLabel = UILabel()
    private let divider = UIView()
    private var dividerHeight: NSLayoutConstraint?
    private var diagramHeight: NSLayoutConstraint?
    private var code = ""
    private var copyCode: ((String) -> Void)?
    private var expandMermaid: ((String, MermaidDiagram) -> Void)?
    private var maxDiagramHeight: CGFloat = 420
    private var fittedWidth: CGFloat = 0
    private var copiedToken = 0

    init(theme: ShinTheme) {
        copyButton = ShinIconButton(theme: theme, systemImage: "doc.on.doc", label: L10n.Common.copy)
        sourceToggleButton = ShinIconButton(theme: theme, systemImage: "chevron.left.forwardslash.chevron.right", label: L10n.Files.mermaidShowSource)
        expandButton = ShinIconButton(theme: theme, systemImage: "arrow.up.left.and.arrow.down.right", label: L10n.Files.mermaidExpand)
        diagramView = MermaidDiagramView(theme: theme)
        super.init(frame: .zero)
        copyButton.onTap = { [weak self] in self?.copyTapped() }
        copyButton.accessibilityIdentifier = "preview.markdown.copyCode"
        sourceToggleButton.onTap = { [weak self] in self?.toggleTapped() }
        sourceToggleButton.accessibilityIdentifier = "preview.markdown.mermaid.toggle"
        expandButton.onTap = { [weak self] in self?.expandTapped() }
        expandButton.accessibilityIdentifier = "preview.markdown.mermaid.expand"
        layer.cornerRadius = ShinRadius.controlContinuous
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        clipsToBounds = true

        languageLabel.numberOfLines = 1
        languageLabel.adjustsFontForContentSizeCategory = false
        mermaidPill.textAlignment = .center
        mermaidPill.layer.borderWidth = 0.5
        mermaidPill.clipsToBounds = true
        mermaidPill.text = "Mermaid"
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let header = UIStackView(arrangedSubviews: [
            languageLabel, mermaidPill, spacer, sourceToggleButton, expandButton, copyButton,
        ])
        header.axis = .horizontal
        header.alignment = .center
        header.spacing = CGFloat(ShinSpacing.sm)
        header.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)
        for button in [sourceToggleButton, expandButton, copyButton] {
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        header.setCustomSpacing(0, after: sourceToggleButton)
        header.setCustomSpacing(0, after: expandButton)
        languageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        divider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(divider)

        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceVertical = false
        diagramScrollView.showsVerticalScrollIndicator = false
        diagramScrollView.alwaysBounceVertical = false
        diagramScrollView.addSubview(diagramView)
        let tap = UITapGestureRecognizer(target: self, action: #selector(diagramTapped))
        diagramView.addGestureRecognizer(tap)
        diagramView.isUserInteractionEnabled = true
        let body = UIStackView(arrangedSubviews: [scrollView, diagramScrollView])
        body.axis = .vertical
        body.translatesAutoresizingMaskIntoConstraints = false
        addSubview(body)
        codeLabel.numberOfLines = 0
        codeLabel.lineBreakMode = .byClipping
        codeLabel.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(codeLabel)
        let pad = CGFloat(ShinSpacing.md)
        let height = divider.heightAnchor.constraint(equalToConstant: 0.5)
        dividerHeight = height
        let codeHeight = scrollView.frameLayoutGuide.heightAnchor.constraint(equalTo: codeLabel.heightAnchor, constant: 2 * pad)
        codeHeight.priority = .required - 1
        let diagramHeight = diagramScrollView.heightAnchor.constraint(equalToConstant: 0)
        diagramHeight.priority = .required - 1
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -CGFloat(ShinSpacing.xs)),
            divider.topAnchor.constraint(equalTo: header.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor),
            height,
            body.topAnchor.constraint(equalTo: divider.bottomAnchor),
            body.leadingAnchor.constraint(equalTo: leadingAnchor),
            body.trailingAnchor.constraint(equalTo: trailingAnchor),
            body.bottomAnchor.constraint(equalTo: bottomAnchor),
            codeLabel.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: pad),
            codeLabel.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: pad),
            codeLabel.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -pad),
            codeLabel.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -pad),
            codeHeight,
            diagramHeight,
        ])
        self.diagramHeight = diagramHeight
        diagramScrollView.isHidden = true
        sourceToggleButton.isHidden = true
        expandButton.isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        if hasDiagram, abs(bounds.width - fittedWidth) > 0.5 { fitDiagram(toWidth: bounds.width) }
        super.layoutSubviews()
        dividerHeight?.constant = markdownHairline(self)
        layoutDiagram()
    }

    /// The inline diagram scale: tall diagrams shrink to the height cap, wide ones shrink to fit the width down to
    /// `minimumFitScale` and scroll horizontally beyond it.
    static let minimumFitScale: CGFloat = 0.75
    static let minimumHeightScale: CGFloat = 0.35

    static func inlineScale(natural: CGSize, width: CGFloat, maxHeight: CGFloat) -> CGFloat {
        guard natural.width > 0, natural.height > 0 else { return 1 }
        let heightScale = max(minimumHeightScale, min(1, maxHeight / natural.height))
        let widthScale = width > 0 ? width / natural.width : 1
        return min(heightScale, max(widthScale, minimumFitScale))
    }

    private var diagramInset: CGFloat { CGFloat(ShinSpacing.sm) }

    /// Sizes the diagram row for a card `width`; the cell calls it before self-sizing.
    func fitDiagram(toWidth width: CGFloat) {
        guard hasDiagram, width > 0 else { return }
        fittedWidth = width
        let natural = diagramView.naturalSize
        let scale = Self.inlineScale(natural: natural, width: width - 2 * diagramInset, maxHeight: maxDiagramHeight)
        diagramHeight?.constant = ceil(natural.height * scale) + 2 * diagramInset
        setNeedsLayout()
    }

    private func layoutDiagram() {
        guard hasDiagram, !diagramScrollView.isHidden else { return }
        let natural = diagramView.naturalSize
        let inner = max(0, bounds.width - 2 * diagramInset)
        let scale = Self.inlineScale(natural: natural, width: inner, maxHeight: maxDiagramHeight)
        let size = CGSize(width: ceil(natural.width * scale), height: ceil(natural.height * scale))
        let contentWidth = max(bounds.width, size.width + 2 * diagramInset)
        diagramView.frame = CGRect(
            x: max(diagramInset, (contentWidth - size.width) / 2), y: diagramInset, width: size.width, height: size.height)
        diagramScrollView.contentSize = CGSize(width: contentWidth, height: size.height + 2 * diagramInset)
    }

    static func languageTitle(_ language: String) -> String {
        let pretty = CodePreviewFormatter.languageLabel(for: "code.\(language)")
        return pretty == language.uppercased() ? language : pretty
    }

    func configure(language: String?, code: String, isMermaid: Bool, context: MarkdownRenderContext) {
        let theme = context.theme
        self.code = code
        self.isMermaid = isMermaid
        copyCode = context.copyCode
        backgroundColor = context.codeSurface.uiColor
        layer.borderColor = theme.hairline.uiColor.cgColor
        divider.backgroundColor = theme.hairline.uiColor
        languageLabel.font = context.inline.baseFont(.footnote)
        languageLabel.textColor = theme.textSecondary.uiColor
        let trimmed = language?.trimmingCharacters(in: .whitespaces) ?? ""
        languageLabel.text = isMermaid || trimmed.isEmpty ? nil : Self.languageTitle(trimmed)
        languageLabel.isHidden = languageLabel.text == nil
        let layout = isMermaid ? context.mermaidLayout(code) : nil
        let diagramHeader = if case .success? = layout { true } else { false }
        let pillCategory = diagramHeader && context.category.isAccessibilityCategory
            ? UIContentSizeCategory.extraExtraExtraLarge : context.category
        let pillFont = ShinTypography.font(for: .caption, category: pillCategory)
        mermaidPill.font = UIFont(
            descriptor: pillFont.fontDescriptor.withSymbolicTraits(.traitBold) ?? pillFont.fontDescriptor,
            size: pillFont.pointSize)
        mermaidPill.textColor = theme.text.uiColor
        mermaidPill.backgroundColor = theme.accentSubtle.uiColor
        mermaidPill.layer.borderColor = theme.hairline.uiColor.cgColor
        mermaidPill.isHidden = !isMermaid
        copyButton.applyContentSizeCategory(pillCategory)
        sourceToggleButton.applyContentSizeCategory(pillCategory)
        expandButton.applyContentSizeCategory(pillCategory)
        codeLabel.attributedText = CodePreviewFormatter.attributed(
            text: code, name: "", theme: theme, category: context.category, lineNumbers: false)
        expandMermaid = context.expandMermaid
        let bodyScale = context.inline.baseFont(.body).pointSize / CGFloat(ShinTypography.spec(.body).baseSize)
        maxDiagramHeight = 420 * min(2, max(1, bodyScale))
        diagramView.theme = theme
        if case .success(let diagram)? = layout {
            diagramView.diagram = diagram
            hasDiagram = true
        } else {
            diagramView.diagram = nil
            hasDiagram = false
        }
        fittedWidth = 0
        sourceToggleButton.isHidden = !hasDiagram
        expandButton.isHidden = !hasDiagram
        setShowsDiagram(hasDiagram)
        if bounds.width > 0 { fitDiagram(toWidth: bounds.width) }
        setCopied(false)
    }

    func setShowsDiagram(_ shows: Bool) {
        isShowingDiagram = shows && hasDiagram
        diagramScrollView.isHidden = !isShowingDiagram
        scrollView.isHidden = isShowingDiagram
        let label = isShowingDiagram ? L10n.Files.mermaidShowSource : L10n.Files.mermaidShowDiagram
        sourceToggleButton.accessibilityLabel = label
        if var configuration = sourceToggleButton.configuration {
            let symbol = isShowingDiagram ? "chevron.left.forwardslash.chevron.right" : "point.3.connected.trianglepath.dotted"
            configuration.image = UIImage(systemName: symbol, withConfiguration: configuration.image?.symbolConfiguration)
            sourceToggleButton.configuration = configuration
        }
        setNeedsLayout()
    }

    private func toggleTapped() {
        setShowsDiagram(!isShowingDiagram)
        invalidateCollectionLayout()
    }

    private func invalidateCollectionLayout() {
        var view: UIView? = superview
        while let current = view, !(current is UICollectionView) { view = current.superview }
        guard let collection = view as? UICollectionView, window != nil else { return }
        collection.collectionViewLayout.invalidateLayout()
    }

    @objc private func diagramTapped() { expandTapped() }

    func diagramTapForTesting() { diagramTapped() }

    private func expandTapped() {
        guard let diagram = diagramView.diagram, hasDiagram else { return }
        expandMermaid?(code, diagram)
    }

    private func copyTapped() {
        copyCode?(code)
        setCopied(true)
        copiedToken += 1
        let token = copiedToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.copiedToken == token else { return }
            self.setCopied(false)
        }
    }

    private func setCopied(_ copied: Bool) {
        isShowingCopied = copied
        copyButton.accessibilityLabel = copied ? L10n.Common.copied : L10n.Common.copy
        guard var configuration = copyButton.configuration else { return }
        let symbolConfiguration = configuration.image?.symbolConfiguration
        configuration.image = UIImage(systemName: copied ? "checkmark" : "doc.on.doc", withConfiguration: symbolConfiguration)
        copyButton.configuration = configuration
    }
}

/// A horizontally scrolling grid: semibold tinted header, per-column alignment, hairline borders.
final class MarkdownTableView: UIView {
    private(set) var cellLabels: [[UILabel]] = []
    private(set) var headerBackground: UIColor?
    private(set) var bodyBackground: UIColor?
    private let scrollView = UIScrollView()
    private let grid = UIView()
    private var cellViews: [[UIView]] = []
    private var columnWidths: [CGFloat] = []
    private var rowHeights: [CGFloat] = []
    private var gridSize = CGSize.zero
    private let padH = CGFloat(ShinSpacing.md)
    private let padV = CGFloat(ShinSpacing.sm)

    init() {
        super.init(frame: .zero)
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceVertical = false
        NSLayoutConstraint.activate(markdownPin(scrollView, in: self))
        grid.layer.cornerRadius = ShinRadius.controlContinuous
        grid.layer.cornerCurve = .continuous
        grid.clipsToBounds = true
        scrollView.addSubview(grid)
    }

    required init?(coder: NSCoder) { fatalError() }

    static func textAlignment(_ alignment: MarkdownAlignment) -> NSTextAlignment {
        switch alignment {
        case .none: .natural
        case .left: .left
        case .center: .center
        case .right: .right
        }
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: gridSize.height)
    }

    func configure(
        alignments: [MarkdownAlignment], headers: [[MarkdownInline]], rows: [[[MarkdownInline]]],
        context: MarkdownRenderContext
    ) {
        grid.subviews.forEach { $0.removeFromSuperview() }
        cellLabels = []
        cellViews = []
        let theme = context.theme
        grid.backgroundColor = theme.hairline.uiColor
        grid.layer.borderColor = theme.hairline.uiColor.cgColor
        headerBackground = context.tableHeaderSurface.uiColor
        bodyBackground = theme.raised.uiColor
        let columns = max(headers.count, rows.map(\.count).max() ?? 0, alignments.count)
        columnWidths = []
        rowHeights = []
        defer { updateGridSize() }
        guard columns > 0 else { return }
        let texts: [[NSAttributedString]] = ([headers] + rows).enumerated().map { rowIndex, row in
            (0 ..< columns).map { column in
                let alignment = Self.textAlignment(column < alignments.count ? alignments[column] : .none)
                let inlines = column < row.count ? row[column] : []
                return context.inline.render(
                    inlines, role: .subheadline, color: theme.text, bold: rowIndex == 0, alignment: alignment)
            }
        }
        let font = context.inline.baseFont(.subheadline)
        let maxWidth = ceil(font.pointSize * 16)
        let minWidth = ceil(font.pointSize * 2)
        func measure(_ text: NSAttributedString, width: CGFloat) -> CGSize {
            let rect = text.boundingRect(
                with: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            return CGSize(width: ceil(rect.width), height: ceil(max(rect.height, font.lineHeight)))
        }
        columnWidths = (0 ..< columns).map { column in
            let natural = texts.map { measure($0[column], width: CGFloat.greatestFiniteMagnitude).width }.max() ?? 0
            return min(maxWidth, max(minWidth, natural))
        }
        for (rowIndex, rowTexts) in texts.enumerated() {
            var labels: [UILabel] = []
            var views: [UIView] = []
            var height: CGFloat = 0
            for (column, text) in rowTexts.enumerated() {
                let cell = UIView()
                cell.backgroundColor = rowIndex == 0 ? headerBackground : bodyBackground
                let label = UILabel()
                label.numberOfLines = 0
                label.adjustsFontForContentSizeCategory = false
                label.attributedText = text
                label.textAlignment = Self.textAlignment(column < alignments.count ? alignments[column] : .none)
                cell.addSubview(label)
                grid.addSubview(cell)
                height = max(height, measure(text, width: columnWidths[column]).height)
                labels.append(label)
                views.append(cell)
            }
            rowHeights.append(height + 2 * padV)
            cellLabels.append(labels)
            cellViews.append(views)
        }
    }

    private func updateGridSize() {
        let line = markdownHairline(self)
        let width = columnWidths.isEmpty ? 0 : columnWidths.reduce(line) { $0 + $1 + 2 * padH + line }
        let height = rowHeights.isEmpty ? 0 : rowHeights.reduce(line) { $0 + $1 + line }
        let size = CGSize(width: width, height: height)
        guard size != gridSize else { return }
        gridSize = size
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        updateGridSize()
        super.layoutSubviews()
        let line = markdownHairline(self)
        grid.frame = CGRect(origin: .zero, size: gridSize)
        grid.layer.borderWidth = line
        scrollView.contentSize = gridSize
        var y = line
        for (rowIndex, views) in cellViews.enumerated() {
            var x = line
            for (column, cell) in views.enumerated() {
                let width = columnWidths[column] + 2 * padH
                cell.frame = CGRect(x: x, y: y, width: width, height: rowHeights[rowIndex])
                cellLabels[rowIndex][column].frame = CGRect(
                    x: padH, y: padV, width: columnWidths[column], height: rowHeights[rowIndex] - 2 * padV)
                x += width + line
            }
            y += rowHeights[rowIndex] + line
        }
    }
}

/// A one-pixel hairline separator.
final class MarkdownRuleView: UIView {
    let line = UIView()
    private var height: NSLayoutConstraint?

    init() {
        super.init(frame: .zero)
        line.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)
        let height = line.heightAnchor.constraint(equalToConstant: 0.5)
        self.height = height
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.topAnchor.constraint(equalTo: topAnchor, constant: ShinSpacing.sm),
            line.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -ShinSpacing.sm),
            height,
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(theme: ShinTheme) {
        line.backgroundColor = theme.hairline.uiColor
        height?.constant = markdownHairline(self)
    }

    override func layoutSubviews() {
        height?.constant = markdownHairline(self)
        super.layoutSubviews()
    }
}
#endif
