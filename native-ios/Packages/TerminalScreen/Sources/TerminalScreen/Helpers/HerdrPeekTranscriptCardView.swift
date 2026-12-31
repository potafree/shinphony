#if canImport(UIKit)
import Sessions
import ShinDesign
import ShinL10n
import UIKit

/// The helper's `terminal.read` tail (#913 §2.5): a read-only, selectable monospaced `UITextView` on the opaque
/// terminal surface (content layer, never glass). It always renders the raw transcript directly (no formatted
/// reader mode) and follows the bottom while the reader is there; once they scroll more than 24 pt up, new output
/// keeps their place and a glass `↓ Latest` pill takes them back.
@MainActor
public final class HerdrPeekTranscriptCardView: UIView, UITextViewDelegate {
    /// Scrolled further than this above the bottom shows `↓ Latest` and stops auto-follow.
    public static let followThreshold: CGFloat = 24

    /// TextKit 1: exact content height, so following the bottom lands on the last line.
    public let textView = UITextView(usingTextLayoutManager: false)
    public let latestButton: ShinGlassButton
    public let footnoteLabel = UILabel()
    public let placeholderLabel = UILabel()

    private let theme: ShinTheme
    private var category: UIContentSizeCategory = .large
    private var rawText = ""
    private var followsBottom = true
    private var pendingScrollToBottom = false
    private var formattedColumns = 0
    private var isUpdatingLayout = false
    private var isRestoringPosition = false
    private var isRenderingText = false
    private var currentLayoutDepth = 0
    private(set) var maxLayoutDepth = 0
    private(set) var renderCallCount = 0
    public private(set) var isShowingPlaceholder = true

    func applyLanguage() {
        latestButton.setTitleText(L10n.Terminal.latest)
        textView.accessibilityLabel = L10n.Terminal.helperOutput
    }

    init(theme: ShinTheme, glassEnvironment: ShinGlassEnvironment?) {
        self.theme = theme
        latestButton = ShinGlassButton(theme: theme, title: L10n.Terminal.latest, systemImage: "arrow.down", prominent: false,
                                       environment: glassEnvironment)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityIdentifier = "helpers-transcript-card"
        backgroundColor = theme.terminal.background.uiColor
        ShinGlass.applyContinuousCorners(to: self, radius: ShinRadius.cardContinuous)
        layer.borderWidth = 0.5
        layer.borderColor = theme.hairline.uiColor.cgColor

        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.backgroundColor = theme.terminal.background.uiColor
        textView.textColor = theme.terminal.foreground.uiColor
        textView.textContainerInset = UIEdgeInsets(top: CGFloat(ShinSpacing.md), left: CGFloat(ShinSpacing.sm),
                                                   bottom: CGFloat(ShinSpacing.md), right: CGFloat(ShinSpacing.sm))
        textView.textContainer.lineFragmentPadding = 0
        textView.alwaysBounceVertical = true
        textView.accessibilityIdentifier = "helpers-transcript"
        textView.accessibilityLabel = L10n.Terminal.helperOutput
        textView.delegate = self
        textView.dataDetectorTypes = []
        addSubview(textView)

        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        placeholderLabel.numberOfLines = 0
        placeholderLabel.textAlignment = .center
        placeholderLabel.accessibilityIdentifier = "helpers-transcript-placeholder"
        addSubview(placeholderLabel)

        footnoteLabel.translatesAutoresizingMaskIntoConstraints = false
        footnoteLabel.numberOfLines = 0
        footnoteLabel.isHidden = true
        footnoteLabel.accessibilityIdentifier = "helpers-transcript-footnote"

        latestButton.accessibilityIdentifier = "helpers-latest"
        latestButton.accessibilityLabel = L10n.Terminal.jumpToLatest
        latestButton.translatesAutoresizingMaskIntoConstraints = false
        latestButton.isHidden = true
        latestButton.onTap = { [weak self] in self?.jumpToLatest(animated: true) }
        addSubview(latestButton)

        let column = UIStackView(arrangedSubviews: [footnoteLabel])
        column.translatesAutoresizingMaskIntoConstraints = false
        column.isLayoutMarginsRelativeArrangement = true
        column.directionalLayoutMargins = NSDirectionalEdgeInsets(
            top: 0, leading: CGFloat(ShinSpacing.md), bottom: CGFloat(ShinSpacing.sm), trailing: CGFloat(ShinSpacing.md))
        addSubview(column)
        NSLayoutConstraint.activate([
            textView.leadingAnchor.constraint(equalTo: leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: trailingAnchor),
            textView.topAnchor.constraint(equalTo: topAnchor),
            textView.bottomAnchor.constraint(equalTo: column.topAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
            placeholderLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
            placeholderLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
            placeholderLabel.centerYAnchor.constraint(equalTo: textView.centerYAnchor),
            latestButton.trailingAnchor.constraint(equalTo: textView.trailingAnchor, constant: -CGFloat(ShinSpacing.sm)),
            latestButton.bottomAnchor.constraint(equalTo: textView.bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
            latestButton.topAnchor.constraint(greaterThanOrEqualTo: textView.topAnchor, constant: CGFloat(ShinSpacing.sm)),
            latestButton.leadingAnchor.constraint(greaterThanOrEqualTo: textView.leadingAnchor,
                                                  constant: CGFloat(ShinSpacing.sm))
        ])
        applyCategory()
        showPlaceholder(L10n.Terminal.loadingOutput)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public var text: String { textView.text ?? "" }
    public var footnoteText: String? { footnoteLabel.isHidden ? nil : footnoteLabel.text }

    /// Shows a raw transcript. `reset` (a different helper) starts at the bottom; otherwise the reader's place and
    /// selection are kept unless they were already following the bottom with no active selection.
    func setTranscript(_ read: HcReadResult, reset: Bool) {
        let offset = textView.contentOffset
        let selection = textView.selectedRange
        let wasFollowing = reset || (followsBottom && selection.length == 0)
        rawText = read.text
        isShowingPlaceholder = false
        placeholderLabel.isHidden = true
        textView.isHidden = false
        footnoteLabel.text = read.isLiveScreenOnly ? L10n.Terminal.showingLiveScreen : nil
        footnoteLabel.isHidden = !read.isLiveScreenOnly

        let previousRestoring = isRestoringPosition
        isRestoringPosition = true
        renderText(restorePositionAfterChange: false)
        if wasFollowing {
            followsBottom = true
            pendingScrollToBottom = true
            if reset, selection.length > 0 {
                let end = (textView.text as NSString).length
                textView.selectedRange = NSRange(location: end, length: 0)
            }
            setNeedsLayout()
        } else {
            pendingScrollToBottom = false
            restorePosition(offset, selection: selection)
        }
        isRestoringPosition = previousRestoring
        refreshLatestButton()
    }

    func showPlaceholder(_ message: String) {
        rawText = ""
        followsBottom = true
        pendingScrollToBottom = false
        isShowingPlaceholder = true
        let previousRestoring = isRestoringPosition
        isRestoringPosition = true
        textView.text = ""
        isRestoringPosition = previousRestoring
        placeholderLabel.text = message
        placeholderLabel.isHidden = false
        footnoteLabel.text = nil
        footnoteLabel.isHidden = true
        setLatestHidden(true)
    }

    func setContentSizeCategory(_ category: UIContentSizeCategory) {
        guard category != self.category else { return }
        self.category = category
        applyCategory()
        if !rawText.isEmpty {
            renderText(restorePositionAfterChange: true)
        }
    }

    /// Whole monospaced columns that fit the text view, for clamping 200-column rules.
    var visibleColumns: Int {
        let font = textView.font ?? ShinTypography.font(for: .monoMeta, category: category)
        let advance = ("0" as NSString).size(withAttributes: [.font: font]).width
        let width = textView.bounds.width - textView.textContainerInset.left - textView.textContainerInset.right
        guard advance > 0, width > 0 else { return 48 }
        return max(8, Int(width / advance))
    }

    override public func layoutSubviews() {
        currentLayoutDepth += 1
        maxLayoutDepth = max(maxLayoutDepth, currentLayoutDepth)
        defer { currentLayoutDepth -= 1 }
        guard !isUpdatingLayout else { return }
        isUpdatingLayout = true
        defer { isUpdatingLayout = false }

        super.layoutSubviews()
        if !rawText.isEmpty, visibleColumns != formattedColumns {
            renderText(restorePositionAfterChange: !pendingScrollToBottom)
        }
        if pendingScrollToBottom, textView.bounds.height > 0 {
            pendingScrollToBottom = false
            scrollToBottom(animated: false)
        }
        refreshLatestButton()
    }

    /// Shows `↓ Latest` only while the reader is more than 24 pt above the bottom.
    public func refreshLatestButton() {
        guard !isRestoringPosition else { return }
        guard !isShowingPlaceholder else {
            setLatestHidden(true)
            return
        }
        guard !pendingScrollToBottom else {
            setLatestHidden(true)
            return
        }
        let distance = bottomOffset(ensureLayout: false) - textView.contentOffset.y
        followsBottom = distance <= Self.followThreshold && textView.selectedRange.length == 0
        setLatestHidden(followsBottom)
    }

    public func jumpToLatest(animated: Bool) {
        followsBottom = true
        pendingScrollToBottom = false
        scrollToBottom(animated: animated)
        setLatestHidden(true)
    }

    public func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isRestoringPosition, !isUpdatingLayout else { return }
        refreshLatestButton()
    }

    private func setLatestHidden(_ hidden: Bool) {
        if latestButton.isHidden != hidden {
            latestButton.isHidden = hidden
        }
    }

    /// Computes bottom offset without ever calling `textView.layoutIfNeeded()`, so it is safe from both
    /// `layoutSubviews()` and `scrollViewDidScroll(_:)`.
    private func bottomOffset(ensureLayout: Bool) -> CGFloat {
        let inset = textView.adjustedContentInset
        var contentHeight = textView.contentSize.height
        if ensureLayout, textView.bounds.width > 0 {
            textView.layoutManager.ensureLayout(for: textView.textContainer)
            let used = textView.layoutManager.usedRect(for: textView.textContainer)
            let measured = used.height + textView.textContainerInset.top + textView.textContainerInset.bottom
            contentHeight = max(contentHeight, measured)
        }
        return max(-inset.top, contentHeight - textView.bounds.height + inset.bottom)
    }

    private func scrollToBottom(animated: Bool) {
        let previousRestoring = isRestoringPosition
        isRestoringPosition = true
        textView.setContentOffset(CGPoint(x: 0, y: bottomOffset(ensureLayout: true)), animated: animated)
        isRestoringPosition = previousRestoring
    }

    private func renderText(restorePositionAfterChange: Bool) {
        guard !isRenderingText else { return }
        isRenderingText = true
        defer { isRenderingText = false }

        formattedColumns = visibleColumns
        let rendered = HerdrTranscriptFormatter.format(rawText, maxRuleColumns: formattedColumns)
        guard textView.text != rendered else { return }
        renderCallCount += 1

        let previousRestoring = isRestoringPosition
        isRestoringPosition = true
        let previousSelection = textView.selectedRange
        let offset = textView.contentOffset
        textView.text = rendered
        if restorePositionAfterChange {
            restorePosition(offset, selection: previousSelection)
        }
        isRestoringPosition = previousRestoring
    }

    private func restorePosition(_ offset: CGPoint, selection: NSRange) {
        if let safeSelection = Self.clampedSelection(selection, in: textView.text ?? ""),
           textView.selectedRange != safeSelection {
            textView.selectedRange = safeSelection
        }
        if !isUpdatingLayout, textView.bounds.width > 0 {
            textView.layoutManager.ensureLayout(for: textView.textContainer)
        }
        textView.setContentOffset(offset, animated: false)
    }

    /// Returns a UTF-16 range guaranteed to be inside `text` and aligned to composed character boundaries,
    /// so emoji surrogate pairs and CJK sequences are never split.
    static func clampedSelection(_ selection: NSRange, in text: String) -> NSRange? {
        let nsText = text as NSString
        let length = nsText.length
        guard selection.location != NSNotFound,
              selection.location <= length,
              selection.length <= length - selection.location else { return nil }
        if selection.length == 0 {
            guard selection.location < length else { return NSRange(location: length, length: 0) }
            let composed = nsText.rangeOfComposedCharacterSequence(at: selection.location)
            return selection.location == composed.location
                ? selection
                : NSRange(location: composed.location, length: 0)
        }
        return nsText.rangeOfComposedCharacterSequences(for: selection)
    }

    private func applyCategory() {
        let mono = ShinTypography.font(for: .monoMeta, category: category)
        textView.font = mono
        textView.textColor = theme.terminal.foreground.uiColor
        placeholderLabel.font = ShinTypography.font(for: .subheadline, category: category)
        placeholderLabel.textColor = theme.terminal.foreground.uiColor.withAlphaComponent(0.7)
        footnoteLabel.font = mono
        footnoteLabel.textColor = theme.terminal.foreground.uiColor.withAlphaComponent(0.7)
        latestButton.setContentSizeCategory(category)
    }
}
#endif
