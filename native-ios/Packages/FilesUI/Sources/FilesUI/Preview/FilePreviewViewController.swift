import ShinL10n
#if canImport(UIKit)
import Foundation
import ShinDesign
import ShinFiles
import ShinMarkdown
import UIKit

@MainActor
public final class FilePreviewViewController: UIViewController {
    public let model: FilePreviewModel
    public let theme: ShinTheme

    public var onEdit: (() -> Void)?
    public var onShare: ((RemoteEntry) -> Void)?
    public var onOpenInTerminal: ((RemoteEntry) -> Void)?
    public var onOpenLocally: ((URL) -> Void)?
    public var glassEnvironment: ShinGlassEnvironment?
    public var onOpenMarkdownLink: ((URL) -> Void)?
    /// Markdown up to this size parses on the main thread so the first frame is complete; larger files parse off it.
    static let markdownSyncParseLimit = 64 * 1024
    private(set) lazy var markdownDocumentView = MarkdownDocumentView(theme: theme)
    var parseMarkdown: @Sendable (String) -> MarkdownDocument = { MarkdownParser.parse($0) }
    private(set) var markdownGeneration = 0
    private(set) var isParsingMarkdown = false
    private var markdownSource: String?

    private let kindLabel = UILabel()
    private let headerStack = UIStackView()
    private let metadataScroll = UIScrollView()
    private let metadataStack = UIStackView()
    private let pathLabel = UILabel()
    private let errorLabel = UILabel()
    private let contentContainer = UIView()
    private let codeView = UITextView()
    private let imageView = UIImageView()
    private let placeholderIcon = UIImageView()
    private let placeholderTitle = UILabel()
    private let placeholderMessage = UILabel()
    private var openLocallyButton: UIButton!
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var metadataHeight: NSLayoutConstraint?
    private var previousOnChange: (() -> Void)?

    private(set) var actionBar: UIVisualEffectView!
    private let actionStack = UIStackView()
    // F4 (B10): plain text actions inside the one glass bar. They were glass buttons, i.e. glass on glass (D2).
    var shareButton: ShinTextAction!
    var openTerminalButton: ShinTextAction!
    var editButton: ShinTextAction!
    private(set) var copyButton: ShinIconButton!
    /// Where Copy writes; the general pasteboard unless a test replaces it.
    var copyText: (String) -> Void = { UIPasteboard.general.string = $0 }
    var presentMermaid: ((UIViewController) -> Void)?
    private var lastActionStacked: Bool?
    private var placeholderStackRef: UIStackView?
    /// #958: the link's line still has to be scrolled into view once the text view has a size.
    private var pendingLineScroll = false
    /// The UTF-16 range of the highlighted target line(s) in the code view (tests).
    private(set) var highlightedLineRange: NSRange?
    /// The code view (tests check that the target line is inside its bounds).
    var codeTextView: UITextView { codeView }

    public init(model: FilePreviewModel, theme: ShinTheme) {
        self.model = model
        self.theme = theme
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.canvas.uiColor
        view.layoutMargins = UIEdgeInsets(top: 0, left: ShinSpacing.lg, bottom: 0, right: ShinSpacing.lg)
        buildHeader()
        buildContent()
        buildActionBar()
        observeModel()
        reload()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.reload()
            self.updateActionLayout(force: true)
        }
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateActionLayout()
        scrollToLineIfNeeded()
    }

    /// Callers that own the model lifetime can restore its previous observer.
    public func stopObserving() {
        if let previousOnChange {
            model.onChange = previousOnChange
            self.previousOnChange = nil
        }
    }

    public func reload() {
        guard isViewLoaded else { return }
        let category = traitCollection.preferredContentSizeCategory
        kindLabel.text = model.current?.name ?? L10n.Files.previewTitleFallback
        kindLabel.font = ShinTypography.font(for: .headline, category: category)
        errorLabel.font = ShinTypography.font(for: .subheadline, category: category)
        let language = CodePreviewFormatter.languageLabel(for: model.current?.name ?? "")
        _ = language

        editButton?.isHidden = !model.isEditable
        editButton?.isEnabled = model.isEditable && !model.isLoading
        shareButton?.isEnabled = model.current != nil
        openTerminalButton?.isEnabled = model.current != nil

        rebuildMetadata(category: category)
        let message = model.errorMessage
        errorLabel.text = message
        errorLabel.isHidden = message == nil || model.notFoundPath != nil

        show(kind: model.kind, language: language, loaded: !model.isLoading && message == nil)
        updateSpinner()
    }

    /// Relabels the page for an in-app language switch (#906): the action bar, the placeholder and the accessibility
    /// text. The previewed file name, path and contents come from the server and stay as they are.
    public func applyLanguage() {
        guard isViewLoaded else { return }
        copyButton?.accessibilityLabel = L10n.Common.copy
        openLocallyButton?.accessibilityLabel = L10n.Files.openLocally
        (openLocallyButton as? ShinButtonBase)?.setTitleText(L10n.Files.openLocally)
        shareButton?.setTitleText(L10n.Common.share)
        openTerminalButton?.setTitleText(L10n.Files.openInTerminal)
        editButton?.setTitleText(L10n.Common.edit)
        codeView.accessibilityLabel = L10n.Files.fileContents
        markdownDocumentView.accessibilityLabel = L10n.Files.markdownPreview
        reload()
    }

    private func buildHeader() {
        kindLabel.font = ShinTypography.font(for: .headline)
        kindLabel.textColor = theme.text.uiColor
        kindLabel.numberOfLines = 0
        kindLabel.lineBreakMode = .byWordWrapping
        kindLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        kindLabel.accessibilityIdentifier = "preview.kind"

        metadataScroll.showsHorizontalScrollIndicator = false
        metadataScroll.accessibilityIdentifier = "preview.metadata"
        metadataScroll.translatesAutoresizingMaskIntoConstraints = false
        metadataStack.axis = .horizontal
        metadataStack.alignment = .center
        metadataStack.spacing = CGFloat(ShinSpacing.md)
        metadataStack.translatesAutoresizingMaskIntoConstraints = false
        metadataScroll.addSubview(metadataStack)
        let metaHeight = metadataScroll.heightAnchor.constraint(equalToConstant: 24)
        metadataHeight = metaHeight
        NSLayoutConstraint.activate([
            metaHeight,
            metadataStack.leadingAnchor.constraint(equalTo: metadataScroll.contentLayoutGuide.leadingAnchor),
            metadataStack.trailingAnchor.constraint(equalTo: metadataScroll.contentLayoutGuide.trailingAnchor),
            metadataStack.topAnchor.constraint(equalTo: metadataScroll.contentLayoutGuide.topAnchor),
            metadataStack.bottomAnchor.constraint(equalTo: metadataScroll.contentLayoutGuide.bottomAnchor),
            metadataStack.heightAnchor.constraint(equalTo: metadataScroll.frameLayoutGuide.heightAnchor),
        ])

        pathLabel.font = ShinTypography.font(for: .monoMeta)
        pathLabel.textColor = theme.textSecondary.uiColor
        pathLabel.numberOfLines = 1
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        pathLabel.accessibilityIdentifier = "preview.path"
        pathLabel.isHidden = true

        errorLabel.font = ShinTypography.font(for: .subheadline)
        errorLabel.textColor = theme.error.uiColor
        errorLabel.numberOfLines = 0
        errorLabel.lineBreakMode = .byWordWrapping
        errorLabel.isHidden = true
        errorLabel.accessibilityIdentifier = "preview.error"

        headerStack.axis = .vertical
        headerStack.alignment = .fill
        headerStack.spacing = CGFloat(ShinSpacing.xs)
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        // F4 (B10): Copy for text the page shows (code, text, Markdown); hidden for everything else.
        copyButton = ShinIconButton(theme: theme, systemImage: "doc.on.doc", label: L10n.Common.copy) { [weak self] in
            guard let self else { return }
            self.copyText(self.model.draft)
        }
        copyButton.accessibilityIdentifier = "preview.copy"
        copyButton.isHidden = true
        copyButton.setContentHuggingPriority(.required, for: .horizontal)
        copyButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            copyButton.widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            copyButton.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
        ])
        let titleRow = UIStackView(arrangedSubviews: [kindLabel, copyButton])
        titleRow.axis = .horizontal
        titleRow.alignment = .center
        titleRow.spacing = CGFloat(ShinSpacing.sm)
        headerStack.addArrangedSubview(titleRow)
        headerStack.addArrangedSubview(metadataScroll)
        headerStack.addArrangedSubview(pathLabel)
        headerStack.addArrangedSubview(errorLabel)
        view.addSubview(headerStack)

        NSLayoutConstraint.activate([
            headerStack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: ShinSpacing.sm),
            headerStack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            headerStack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])
    }

    private func buildContent() {
        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(contentContainer)
        NSLayoutConstraint.activate([
            contentContainer.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: ShinSpacing.sm),
            contentContainer.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])

        configureTextView(codeView, identifier: "preview.code")
        markdownDocumentView.translatesAutoresizingMaskIntoConstraints = false
        markdownDocumentView.onCopyCode = { [weak self] code in self?.copyText(code) }
        markdownDocumentView.onOpenLink = { [weak self] url in self?.openMarkdownLink(url) }
        markdownDocumentView.onExpandMermaid = { [weak self] source, diagram in
            self?.expandMermaid(source: source, diagram: diagram)
        }
        contentContainer.addSubview(markdownDocumentView)
        NSLayoutConstraint.activate([
            markdownDocumentView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            markdownDocumentView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            markdownDocumentView.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            markdownDocumentView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
        ])
        imageView.contentMode = .scaleAspectFit
        imageView.accessibilityIdentifier = "preview.image"
        imageView.layer.cornerRadius = ShinRadius.cardContinuous
        imageView.layer.cornerCurve = .continuous
        imageView.layer.borderWidth = 0.5
        imageView.layer.borderColor = theme.cardBorder.uiColor.cgColor
        imageView.layer.masksToBounds = true
        imageView.backgroundColor = theme.raised.uiColor
        imageView.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(imageView)

        placeholderIcon.tintColor = theme.textTertiary.uiColor
        placeholderIcon.contentMode = .scaleAspectFit
        placeholderIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 32, weight: .regular)
        placeholderTitle.font = ShinTypography.font(for: .title2)
        placeholderTitle.textColor = theme.text.uiColor
        placeholderTitle.textAlignment = .center
        placeholderTitle.numberOfLines = 0
        placeholderTitle.lineBreakMode = .byWordWrapping
        placeholderMessage.font = ShinTypography.font(for: .subheadline)
        placeholderMessage.textColor = theme.textSecondary.uiColor
        placeholderMessage.textAlignment = .center
        placeholderMessage.numberOfLines = 0
        placeholderMessage.lineBreakMode = .byWordWrapping
        let open = ShinTextAction(theme: theme, title: L10n.Files.openLocally, link: true) { [weak self] in
            self?.openLocallyTapped()
        }
        open.accessibilityIdentifier = "preview.openLocally"
        openLocallyButton = open

        let placeholderStack = UIStackView(arrangedSubviews: [
            placeholderIcon, placeholderTitle, placeholderMessage, openLocallyButton,
        ])
        placeholderStack.axis = .vertical
        placeholderStack.alignment = .center
        placeholderStack.spacing = CGFloat(ShinSpacing.md)
        placeholderStack.translatesAutoresizingMaskIntoConstraints = false
        placeholderStack.accessibilityIdentifier = "preview.placeholder"
        contentContainer.addSubview(placeholderStack)
        placeholderStackRef = placeholderStack

        spinner.color = theme.textSecondary.uiColor
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(spinner)

        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            imageView.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
            placeholderStack.centerXAnchor.constraint(equalTo: contentContainer.centerXAnchor),
            placeholderStack.centerYAnchor.constraint(equalTo: contentContainer.centerYAnchor),
            placeholderStack.leadingAnchor.constraint(greaterThanOrEqualTo: contentContainer.leadingAnchor, constant: ShinSpacing.lg),
            placeholderStack.trailingAnchor.constraint(lessThanOrEqualTo: contentContainer.trailingAnchor, constant: -ShinSpacing.lg),
            placeholderIcon.heightAnchor.constraint(equalToConstant: 44),
            placeholderIcon.widthAnchor.constraint(equalToConstant: 44),
            spinner.centerXAnchor.constraint(equalTo: contentContainer.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: contentContainer.centerYAnchor),
        ])
    }

    private func configureTextView(_ textView: UITextView, identifier: String) {
        textView.isEditable = false
        textView.isSelectable = true
        textView.alwaysBounceVertical = true
        textView.backgroundColor = theme.raised.uiColor
        textView.textContainerInset = UIEdgeInsets(
            top: ShinSpacing.md, left: ShinSpacing.md,
            bottom: ShinSpacing.md, right: ShinSpacing.md)
        textView.layer.cornerRadius = ShinRadius.cardContinuous
        textView.layer.cornerCurve = .continuous
        textView.layer.borderWidth = 0.5
        textView.layer.borderColor = theme.cardBorder.uiColor.cgColor
        textView.accessibilityIdentifier = identifier
        textView.accessibilityLabel = L10n.Files.fileContents
        textView.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(textView)
        NSLayoutConstraint.activate([
            textView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            textView.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            textView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
        ])
    }

    private func buildActionBar() {
        let env = glassEnvironment
        actionBar = ShinGlass.makeGlassView(
            style: .regular, theme: theme, radius: 20, shape: .capsuleMax(20), environment: env)
        actionBar.accessibilityIdentifier = "preview.actionBar"
        view.addSubview(actionBar)

        shareButton = ShinTextAction(theme: theme, title: L10n.Common.share) { [weak self] in self?.shareTapped() }
        shareButton.accessibilityIdentifier = "preview.share"

        openTerminalButton = ShinTextAction(theme: theme, title: L10n.Files.openInTerminal) { [weak self] in
            self?.openTerminalTapped()
        }
        openTerminalButton.accessibilityIdentifier = "preview.openTerminal"

        editButton = ShinTextAction(theme: theme, title: L10n.Common.edit, confirm: true) { [weak self] in self?.onEdit?() }
        editButton.accessibilityIdentifier = "preview.edit"
        for button in [shareButton!, openTerminalButton!, editButton!] {
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true
        }

        actionStack.axis = .horizontal
        actionStack.alignment = .fill
        actionStack.distribution = .fillProportionally
        actionStack.spacing = CGFloat(ShinSpacing.sm)
        actionStack.translatesAutoresizingMaskIntoConstraints = false
        for button in [shareButton!, openTerminalButton!, editButton!] {
            button.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            button.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            actionStack.addArrangedSubview(button)
        }
        actionBar.contentView.addSubview(actionStack)
        let pad = CGFloat(ShinSpacing.sm)
        NSLayoutConstraint.activate([
            actionStack.topAnchor.constraint(equalTo: actionBar.contentView.topAnchor, constant: pad),
            actionStack.bottomAnchor.constraint(equalTo: actionBar.contentView.bottomAnchor, constant: -pad),
            actionStack.leadingAnchor.constraint(equalTo: actionBar.contentView.leadingAnchor, constant: pad),
            actionStack.trailingAnchor.constraint(equalTo: actionBar.contentView.trailingAnchor, constant: -pad),
            actionBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: ShinSpacing.lg),
            actionBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -ShinSpacing.lg),
            actionBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -ShinSpacing.sm),
            contentContainer.bottomAnchor.constraint(equalTo: actionBar.topAnchor, constant: -ShinSpacing.md),
        ])
        updateActionLayout(force: true)
    }

    private func updateActionLayout(force: Bool = false) {
        guard isViewLoaded, actionStack.arrangedSubviews.count > 0 else { return }
        let category = traitCollection.preferredContentSizeCategory
        let narrow = view.bounds.width > 0 && view.bounds.width < 370
        let scaledBody = ShinTypography.font(for: .body, category: category).pointSize
        let stacked = category.isAccessibilityCategory || narrow || scaledBody > 21
        if !force, lastActionStacked == stacked { return }
        lastActionStacked = stacked
        actionStack.axis = stacked ? .vertical : .horizontal
        actionStack.alignment = .fill
        actionStack.distribution = stacked ? .fill : .fillProportionally
        if stacked {
            for button in [shareButton!, openTerminalButton!, editButton!] {
                button.setContentHuggingPriority(.defaultLow, for: .horizontal)
                button.setContentCompressionResistancePriority(.required, for: .horizontal)
            }
        } else {
            for button in [shareButton!, openTerminalButton!, editButton!] {
                button.setContentHuggingPriority(.defaultHigh, for: .horizontal)
                button.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            }
        }
    }

    private func observeModel() {
        previousOnChange = model.onChange
        let previous = previousOnChange
        model.onChange = { [weak self] in
            self?.reload()
            previous?()
        }
    }

    private func rebuildMetadata(category: UIContentSizeCategory) {
        metadataStack.arrangedSubviews.forEach {
            metadataStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        let metaFont = ShinTypography.font(for: .monoMeta, category: category)
        metadataHeight?.constant = max(24, ceil(metaFont.lineHeight + 4))
        if let target = model.lineTarget, model.notFoundPath == nil {
            // #958: the link's line as a compact chip ("L42"); Markdown opens at the top with it.
            let chip = UILabel()
            chip.font = metaFont
            chip.textColor = theme.accent.uiColor
            chip.text = target.label
            chip.accessibilityIdentifier = "preview.lineChip"
            chip.setContentHuggingPriority(.required, for: .horizontal)
            chip.setContentCompressionResistancePriority(.required, for: .horizontal)
            metadataStack.addArrangedSubview(chip)
        }
        let metadataPath = model.metadata?.path
        let allRows = model.metadata?.rows ?? []
        let detailRows: [String]
        if let metadataPath, !metadataPath.isEmpty, allRows.last == metadataPath {
            detailRows = Array(allRows.dropLast())
        } else {
            detailRows = allRows
        }
        for row in detailRows {
            let label = UILabel()
            label.font = metaFont
            label.textColor = theme.textSecondary.uiColor
            label.text = row
            label.numberOfLines = 1
            label.lineBreakMode = .byTruncatingTail
            label.setContentHuggingPriority(.required, for: .horizontal)
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
            metadataStack.addArrangedSubview(label)
        }
        metadataScroll.isHidden = metadataStack.arrangedSubviews.isEmpty
        if let metadataPath, !metadataPath.isEmpty {
            pathLabel.isHidden = false
            pathLabel.font = metaFont
            pathLabel.text = metadataPath
            if category.isAccessibilityCategory {
                pathLabel.numberOfLines = 0
                pathLabel.lineBreakMode = .byCharWrapping
            } else {
                pathLabel.numberOfLines = 1
                pathLabel.lineBreakMode = .byTruncatingMiddle
            }
        } else {
            pathLabel.isHidden = true
            pathLabel.text = nil
        }
    }

    private func show(kind: FilePreviewKind?, language: String, loaded: Bool) {
        _ = language
        codeView.isHidden = true
        markdownDocumentView.isHidden = true
        imageView.isHidden = true
        placeholderStackRef?.isHidden = true
        if kind != .markdown { discardMarkdown() }

        copyButton.isHidden = true
        if model.notFoundPath != nil {
            highlightedLineRange = nil
            showPlaceholder(
                symbol: "questionmark.folder", title: L10n.Files.notFoundTitle,
                message: model.errorMessage ?? "", showsOpen: false)
            return
        }
        guard let kind else { return }
        switch kind {
        case .code, .text, .empty, .markdown: copyButton.isHidden = !loaded || model.draft.isEmpty
        default: break
        }
        switch kind {
        case .code:
            codeView.isHidden = false
            codeView.attributedText = CodePreviewFormatter.attributed(
                text: model.draft, name: model.current?.name ?? "", theme: theme,
                category: traitCollection.preferredContentSizeCategory)
        case .text, .empty:
            codeView.isHidden = false
            codeView.attributedText = NSAttributedString(
                string: model.draft,
                attributes: [
                    .font: ShinTypography.font(for: .monoMeta, category: traitCollection.preferredContentSizeCategory),
                    .foregroundColor: theme.text.uiColor,
                ])
        case .markdown:
            markdownDocumentView.isHidden = false
            if loaded { showMarkdown(model.draft) }
        case .image:
            imageView.isHidden = false
            if let data = model.imageData { imageView.image = UIImage(data: data) }
        case .video, .audio, .pdf, .archive, .media:
            showPlaceholder(
                symbol: kindSymbol(kind), title: kind.label(for: model.current?.name ?? ""),
                message: L10n.Files.downloadsTempCopy,
                showsOpen: true)
        case .binary:
            showPlaceholder(
                symbol: "doc.questionmark", title: kind.label(for: model.current?.name ?? ""),
                message: model.errorMessage ?? L10n.Files.cannotEditAsText,
                showsOpen: false)
        }
        switch kind {
        case .code, .text, .empty: highlightTargetLine(loaded: loaded)
        default: highlightedLineRange = nil
        }
        if !loaded, model.isLoading {
            codeView.isHidden = true
            markdownDocumentView.isHidden = true
            imageView.isHidden = true
            placeholderStackRef?.isHidden = true
        }
    }

    /// #958: tints the link's line(s) and asks for one scroll once the code view has a size.
    private func highlightTargetLine(loaded: Bool) {
        // The code view shows one row per source line (code rows carry a line-number prefix), so the range is taken
        // from the shown text: the whole row is tinted.
        guard loaded, let target = model.lineTarget, let text = codeView.attributedText,
              let range = target.utf16Range(in: text.string), NSMaxRange(range) <= text.length else {
            highlightedLineRange = nil
            return
        }
        let tinted = NSMutableAttributedString(attributedString: text)
        tinted.addAttribute(.backgroundColor, value: theme.accent.withAlpha(0.16).uiColor, range: range)
        codeView.attributedText = tinted
        if highlightedLineRange != range { pendingLineScroll = true }
        highlightedLineRange = range
        scrollToLineIfNeeded()
    }

    /// Centres the target line once, after layout (`codeView.bounds.height > 0`).
    private func scrollToLineIfNeeded() {
        guard pendingLineScroll, let range = highlightedLineRange, !codeView.isHidden,
              codeView.bounds.height > 0 else { return }
        codeView.layoutIfNeeded()
        guard let start = codeView.position(from: codeView.beginningOfDocument, offset: range.location),
              let end = codeView.position(from: start, offset: max(range.length, 0)),
              let textRange = codeView.textRange(from: start, to: end) else { return }
        let rect = codeView.firstRect(for: textRange)
        guard !rect.isNull, !rect.isInfinite else { return }
        pendingLineScroll = false
        let inset = codeView.adjustedContentInset
        let maxY = max(-inset.top, codeView.contentSize.height + inset.bottom - codeView.bounds.height)
        let target = min(max(rect.midY - codeView.bounds.height / 2, -inset.top), maxY)
        codeView.setContentOffset(CGPoint(x: codeView.contentOffset.x, y: target), animated: false)
    }

    private func showPlaceholder(symbol: String, title: String, message: String, showsOpen: Bool) {
        placeholderIcon.image = UIImage(systemName: symbol)
        placeholderTitle.text = title
        placeholderMessage.text = message
        openLocallyButton.isHidden = !showsOpen
        placeholderStackRef?.isHidden = false
    }

    private func kindSymbol(_ kind: FilePreviewKind) -> String {
        switch kind {
        case .video: return "play.rectangle"
        case .audio: return "waveform"
        case .pdf: return "doc.richtext"
        case .archive: return "archivebox"
        default: return "doc"
        }
    }

    /// Markdown code and tables: 13 pt monospaced at the default size, scaled with the text size (it was fixed).
    nonisolated static func markdownCodeFont(category: UIContentSizeCategory, weight: UIFont.Weight) -> UIFont {
        UIFontMetrics(forTextStyle: .footnote).scaledFont(
            for: UIFont.monospacedSystemFont(ofSize: 13, weight: weight),
            compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
    }

    private func showMarkdown(_ source: String) {
        let category = traitCollection.preferredContentSizeCategory
        if source == markdownSource {
            if !isParsingMarkdown, markdownDocumentView.category != category {
                markdownDocumentView.apply(markdownDocumentView.document, category: category)
            }
            return
        }
        markdownSource = source
        markdownGeneration += 1
        let generation = markdownGeneration
        if source.utf8.count <= Self.markdownSyncParseLimit {
            isParsingMarkdown = false
            markdownDocumentView.apply(parseMarkdown(source), category: category)
            return
        }
        isParsingMarkdown = true
        markdownDocumentView.apply(MarkdownDocument(), category: category)
        let parse = parseMarkdown
        Task { @MainActor [weak self] in
            let document = await Task.detached(priority: .userInitiated) { parse(source) }.value
            guard let self, self.markdownGeneration == generation else { return }
            self.isParsingMarkdown = false
            self.markdownDocumentView.apply(document, category: self.traitCollection.preferredContentSizeCategory)
            self.updateSpinner()
        }
    }

    private func discardMarkdown() {
        guard markdownSource != nil || isParsingMarkdown else { return }
        markdownGeneration += 1
        markdownSource = nil
        isParsingMarkdown = false
    }

    private func updateSpinner() {
        let busy = model.isLoading || isParsingMarkdown
        spinner.isHidden = !busy
        if busy { spinner.startAnimating() } else { spinner.stopAnimating() }
    }

    private func expandMermaid(source: String, diagram: MermaidDiagram) {
        let viewer = MermaidFullscreenViewController(source: source, diagram: diagram, theme: theme)
        viewer.copyText = { [weak self] text in self?.copyText(text) }
        if let presentMermaid {
            presentMermaid(viewer)
        } else {
            present(viewer, animated: true)
        }
    }

    private func openMarkdownLink(_ url: URL) {
        if let onOpenMarkdownLink {
            onOpenMarkdownLink(url)
        } else if url.scheme != nil {
            UIApplication.shared.open(url)
        }
    }

    private func shareTapped() {
        guard let entry = model.current else { return }
        if let onShare {
            onShare(entry)
            return
        }
        let kind = model.kind
        if kind?.opensLocally == true {
            Task { [weak self] in
                guard let self, let url = await self.model.openLocally() else { return }
                if self.presentedViewController == nil, self.view.window != nil {
                    let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                    self.present(sheet, animated: true)
                } else {
                    self.onOpenLocally?(url)
                }
            }
        } else if let data = model.imageData, let image = UIImage(data: data) {
            presentShareItems([image])
        } else {
            presentShareItems([model.draft])
        }
    }

    private func presentShareItems(_ items: [Any]) {
        guard presentedViewController == nil, view.window != nil else { return }
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        present(sheet, animated: true)
    }

    private func openTerminalTapped() {
        guard let entry = model.current else { return }
        onOpenInTerminal?(entry)
    }

    private func openLocallyTapped() {
        Task { [weak self] in
            guard let self, let url = await self.model.openLocally() else { return }
            self.onOpenLocally?(url)
        }
    }
}

extension FilePreviewViewController: ShinLanguageRefreshing {}
#endif
