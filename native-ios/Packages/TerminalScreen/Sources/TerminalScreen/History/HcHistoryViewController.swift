#if canImport(UIKit)
import Sessions
import ShinDesign
import ShinL10n
import UIKit

/// The lazy-history overlay for an hc terminal (#898): the scrollback fetched on demand, read-only, on the opaque
/// terminal surface (content layer, never glass). "Load older history" at the top pages further back; a floating
/// glass "↓ Back to Live" pill returns to the live terminal and carries a dot while live output has moved on.
/// It renders `HcHistoryState` and reports taps; it opens no connection.
@MainActor
public final class HcHistoryViewController: UIViewController {
    public let theme: ShinTheme
    /// TextKit 1: exact content height, so a prepend can keep the reader's row in place.
    public let textView = UITextView(usingTextLayoutManager: false)
    public let loadOlderButton: ShinGlassButton
    public let backToLiveButton: ShinGlassButton
    public let newOutputDot = HcHistoryDotView()

    public var onLoadOlder: (() -> Void)?
    public var onBackToLive: (() -> Void)?
    public private(set) var state = HcHistoryState()

    private var category: UIContentSizeCategory = .large
    private var rawText = ""
    private var formattedColumns = 0
    private var pendingScrollToBottom = true

    public init(theme: ShinTheme, glassEnvironment: ShinGlassEnvironment? = nil) {
        self.theme = theme
        loadOlderButton = ShinGlassButton(theme: theme, title: L10n.Terminal.loadOlderHistory, systemImage: "clock.arrow.circlepath",
                                          prominent: false, environment: glassEnvironment)
        backToLiveButton = ShinGlassButton(theme: theme, title: L10n.Terminal.backToLiveTitle, systemImage: "arrow.down",
                                           prominent: false, environment: glassEnvironment)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.terminal.background.uiColor
        view.accessibilityIdentifier = "hc-history"

        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.dataDetectorTypes = []
        textView.backgroundColor = theme.terminal.background.uiColor
        textView.textColor = theme.terminal.foreground.uiColor
        textView.textContainerInset = UIEdgeInsets(top: CGFloat(ShinSpacing.sm), left: CGFloat(ShinSpacing.md),
                                                   bottom: CGFloat(ShinSpacing.xl), right: CGFloat(ShinSpacing.md))
        textView.textContainer.lineFragmentPadding = 0
        textView.alwaysBounceVertical = true
        textView.accessibilityIdentifier = "hc-history-text"
        textView.accessibilityLabel = L10n.Terminal.scrollbackHistory
        view.addSubview(textView)

        loadOlderButton.translatesAutoresizingMaskIntoConstraints = false
        loadOlderButton.accessibilityIdentifier = "hc-history-load-older"
        loadOlderButton.onTap = { [weak self] in self?.onLoadOlder?() }
        view.addSubview(loadOlderButton)

        backToLiveButton.translatesAutoresizingMaskIntoConstraints = false
        backToLiveButton.accessibilityIdentifier = "hc-history-back-to-live"
        backToLiveButton.onTap = { [weak self] in self?.onBackToLive?() }
        view.addSubview(backToLiveButton)

        newOutputDot.translatesAutoresizingMaskIntoConstraints = false
        newOutputDot.backgroundColor = theme.accent.uiColor
        newOutputDot.layer.borderWidth = 1
        newOutputDot.layer.borderColor = theme.terminal.background.uiColor.cgColor
        newOutputDot.isUserInteractionEnabled = false
        newOutputDot.isAccessibilityElement = false
        newOutputDot.isHidden = true
        backToLiveButton.addSubview(newOutputDot)

        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            loadOlderButton.topAnchor.constraint(equalTo: guide.topAnchor, constant: CGFloat(ShinSpacing.sm)),
            loadOlderButton.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            loadOlderButton.leadingAnchor.constraint(greaterThanOrEqualTo: guide.leadingAnchor,
                                                     constant: CGFloat(ShinSpacing.md)),
            loadOlderButton.trailingAnchor.constraint(lessThanOrEqualTo: guide.trailingAnchor,
                                                      constant: -CGFloat(ShinSpacing.md)),
            textView.topAnchor.constraint(equalTo: loadOlderButton.bottomAnchor, constant: CGFloat(ShinSpacing.sm)),
            textView.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            textView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backToLiveButton.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -CGFloat(ShinSpacing.md)),
            backToLiveButton.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -CGFloat(ShinSpacing.md)),
            backToLiveButton.leadingAnchor.constraint(greaterThanOrEqualTo: guide.leadingAnchor,
                                                      constant: CGFloat(ShinSpacing.md)),
            newOutputDot.widthAnchor.constraint(equalToConstant: 8),
            newOutputDot.heightAnchor.constraint(equalToConstant: 8),
            newOutputDot.topAnchor.constraint(equalTo: backToLiveButton.topAnchor, constant: 4),
            newOutputDot.trailingAnchor.constraint(equalTo: backToLiveButton.trailingAnchor, constant: -4)
        ])
        applyCategory()
        render(previous: HcHistoryState())
    }

    override public func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        let new = traitCollection.preferredContentSizeCategory
        guard new != category else { return }
        category = new
        applyCategory()
        formattedColumns = 0
        renderText(keepPosition: true)
    }

    override public func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        clearBackToLivePill()
        if !rawText.isEmpty, visibleColumns != formattedColumns { renderText(keepPosition: true) }
        if pendingScrollToBottom, textView.bounds.height > 0, !rawText.isEmpty {
            pendingScrollToBottom = false
            textView.setContentOffset(CGPoint(x: 0, y: bottomOffset), animated: false)
        }
    }

    /// Shows a new state. Older rows prepended above keep the reader's place; the first text starts at the bottom.
    public func apply(_ new: HcHistoryState) {
        let previous = state
        state = new
        if isViewLoaded { render(previous: previous) }
    }

    // MARK: - rendering

    private func render(previous: HcHistoryState) {
        loadOlderButton.isHidden = !state.hasMore
        loadOlderButton.isEnabled = !state.isFetching
        loadOlderButton.configuration?.title = state.isFetching ? L10n.Common.loading : L10n.Terminal.loadOlderHistory
        newOutputDot.isHidden = !state.newOutput
        backToLiveButton.accessibilityLabel = state.newOutput ? L10n.Terminal.backToLiveNewOutput : L10n.Terminal.backToLive
        loadOlderButton.accessibilityLabel = state.isFetching ? L10n.Terminal.loadingOlderHistory : L10n.Terminal.loadOlderHistory
        guard state.text != rawText else { return }
        let hadText = !rawText.isEmpty
        rawText = state.text
        renderText(keepPosition: hadText)
        if !hadText { pendingScrollToBottom = true; view.setNeedsLayout() }
    }

    private func renderText(keepPosition: Bool) {
        guard !rawText.isEmpty else {
            textView.text = ""
            return
        }
        view.layoutIfNeeded()
        let offset = textView.contentOffset.y
        let height = textView.contentSize.height
        formattedColumns = visibleColumns
        textView.text = HerdrTranscriptFormatter.format(rawText, maxRuleColumns: formattedColumns)
        guard keepPosition, height > 0 else { return }
        textView.layoutManager.ensureLayout(for: textView.textContainer)
        textView.layoutIfNeeded()
        // Rows were added above (an older page): move by the growth so the same row stays under the finger.
        let grew = textView.contentSize.height - height
        textView.setContentOffset(CGPoint(x: 0, y: max(0, offset + grew)), animated: false)
    }

    private var visibleColumns: Int {
        let font = textView.font ?? ShinTypography.font(for: .monoMeta, category: category)
        let advance = ("0" as NSString).size(withAttributes: [.font: font]).width
        let width = textView.bounds.width - textView.textContainerInset.left - textView.textContainerInset.right
        guard advance > 0, width > 0 else { return 48 }
        return max(8, Int(width / advance))
    }

    /// Keeps the last history line and the scroll indicator above the floating "↓ Back to Live" pill: the text's
    /// bottom inset covers whatever part of the visible area the pill (plus a gap) sits over.
    private func clearBackToLivePill() {
        guard textView.bounds.height > 0, backToLiveButton.frame.height > 0 else { return }
        let visibleBottom = textView.frame.maxY - textView.adjustedContentInset.bottom
        let covered = max(0, visibleBottom - backToLiveButton.frame.minY + CGFloat(ShinSpacing.md))
        let bottom = max(CGFloat(ShinSpacing.xl), covered)
        if abs(textView.textContainerInset.bottom - bottom) > 0.5 {
            var inset = textView.textContainerInset
            inset.bottom = bottom
            textView.textContainerInset = inset
        }
        if abs(textView.verticalScrollIndicatorInsets.bottom - covered) > 0.5 {
            textView.verticalScrollIndicatorInsets.bottom = covered
        }
    }

    private var bottomOffset: CGFloat {
        textView.layoutManager.ensureLayout(for: textView.textContainer)
        textView.layoutIfNeeded()
        let inset = textView.adjustedContentInset
        return max(-inset.top, textView.contentSize.height - textView.bounds.height + inset.bottom)
    }

    private func applyCategory() {
        textView.font = ShinTypography.font(for: .monoMeta, category: category)
        textView.textColor = theme.terminal.foreground.uiColor
        loadOlderButton.setContentSizeCategory(category)
        backToLiveButton.setContentSizeCategory(category)
    }
}

/// The "new output" dot: a circle (half its own height, never a literal radius).
public final class HcHistoryDotView: UIView {
    override public func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }
}
#endif
