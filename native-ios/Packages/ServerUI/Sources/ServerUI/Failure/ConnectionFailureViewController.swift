import Foundation
import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit


@MainActor
private final class FailureMetricRow: UIStackView {
    let nameLabel: UILabel
    let valueLabel: UILabel
    private var lastCategory: UIContentSizeCategory?

    init(name: String, theme: ShinTheme, valueIdentifier: String) {
        nameLabel = ServerDesign.label(name, role: .footnote, color: theme.textSecondary)
        valueLabel = ServerDesign.label("", role: .subheadline, color: theme.text, id: valueIdentifier)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        axis = .horizontal
        alignment = .top
        spacing = CGFloat(ShinSpacing.sm)
        nameLabel.setContentHuggingPriority(.required, for: .horizontal)
        valueLabel.setContentHuggingPriority(.required, for: .horizontal)
        addArrangedSubview(nameLabel)
        addArrangedSubview(valueLabel)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.refreshAxis()
        }
    }

    required init(coder: NSCoder) { fatalError("not used") }

    private var effectiveCategory: UIContentSizeCategory {
        let own = traitCollection.preferredContentSizeCategory
        if own != .large { return own }
        var ancestor = superview
        while let view = ancestor {
            let category = view.traitCollection.preferredContentSizeCategory
            if category != .large { return category }
            ancestor = view.superview
        }
        return own
    }

    override func layoutSubviews() {
        refreshAxis()
        super.layoutSubviews()
    }

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        refreshAxis()
    }

    private func refreshAxis() {
        let category = effectiveCategory
        if lastCategory == category { return }
        lastCategory = category
        let ax = category.isAccessibilityCategory
        axis = ax ? .vertical : .horizontal
        alignment = .top
        spacing = ax ? CGFloat(ShinSpacing.xs) : CGFloat(ShinSpacing.sm)
        valueLabel.textAlignment = ax ? .natural : .right
        nameLabel.setContentHuggingPriority(ax ? .defaultLow : .required, for: .horizontal)
        valueLabel.setContentHuggingPriority(ax ? .defaultLow : .required, for: .horizontal)
    }
}

@MainActor
public final class ConnectionFailureViewController: UIViewController, SheetOwnsHeader {
    public let theme: ShinTheme
    public private(set) var model: ConnectionFailureModel
    private let onRetry: () async -> ConnectionFailureModel?
    private let onSetJumpPassword: () -> Void
    private let onReviewHostKey: () -> Void
    private let onEditSignIn: () -> Void
    private let onClose: () -> Void
    private let onShowDiagnostics: (() -> Void)?

    /// The page shows its own title and Close: no bar above it (#755).
    public var sheetOwnsHeader: Bool { true }

    private var symbolView: UIImageView!
    private var titleLabel: ServerLabel!
    private var explanationLabel: ServerLabel!
    private var hopValueLabel: UILabel!
    private var classValueLabel: UILabel!
    private var nextStepLabel: ServerLabel!
    private var codeLabel: UILabel!
    private var retryNoteLabel: ServerLabel!
    private var progressView: UIView!
    private var resultLabel: ServerLabel!
    private var primaryContainer: UIView!
    private var primaryButton: ShinGlassButton!
    private var retryTask: Task<Void, Never>?

    public init(
        theme: ShinTheme,
        model: ConnectionFailureModel,
        onRetry: @escaping () async -> ConnectionFailureModel? = { nil },
        onSetJumpPassword: @escaping () -> Void = {},
        onReviewHostKey: @escaping () -> Void = {},
        onEditSignIn: @escaping () -> Void = {},
        onClose: @escaping () -> Void = {},
        onShowDiagnostics: (() -> Void)? = nil
    ) {
        self.theme = theme
        self.model = model
        self.onShowDiagnostics = onShowDiagnostics
        self.onRetry = onRetry
        self.onSetJumpPassword = onSetJumpPassword
        self.onReviewHostKey = onReviewHostKey
        self.onEditSignIn = onEditSignIn
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func metricRow(label: String, valueIdentifier: String) -> (row: UIStackView, value: UILabel) {
        let row = FailureMetricRow(name: label, theme: theme, valueIdentifier: valueIdentifier)
        return (row, row.valueLabel)
    }

    override public func viewDidLoad() {
        super.viewDidLoad()
        let (_, stack) = ServerDesign.scrollStack(
            in: self, theme: theme, scrollID: "failure-page.scroll", spacing: CGFloat(ShinSpacing.lg), grouped: true)

        let header = UIStackView()
        header.axis = .vertical
        header.alignment = .fill
        header.spacing = CGFloat(ShinSpacing.sm)
        symbolView = ServerDesign.symbolView("exclamationmark.triangle", color: theme.danger, id: "failure-page.symbol", pointSize: 40)
        titleLabel = ServerDesign.label("", role: .title2, color: theme.text, id: "failure-page.title", alignment: .center)
        explanationLabel = ServerDesign.label(
            "", role: .body, color: theme.textSecondary, id: "failure-page.explanation", alignment: .center)
        let symbolRow = UIStackView(arrangedSubviews: [symbolView])
        symbolRow.axis = .horizontal
        symbolRow.alignment = .center
        symbolRow.distribution = .equalCentering
        header.addArrangedSubview(symbolRow)
        header.addArrangedSubview(titleLabel)
        header.addArrangedSubview(explanationLabel)
        stack.addArrangedSubview(header)

        let infoCard = ServerDesign.groupedCardView(theme: theme, id: "failure-page.info-card")
        let infoStack = UIStackView()
        infoStack.axis = .vertical
        infoStack.spacing = CGFloat(ShinSpacing.md)
        infoStack.translatesAutoresizingMaskIntoConstraints = false
        infoCard.addSubview(infoStack)
        NSLayoutConstraint.activate([
            infoStack.topAnchor.constraint(equalTo: infoCard.topAnchor, constant: CGFloat(ShinSpacing.lg)),
            infoStack.bottomAnchor.constraint(equalTo: infoCard.bottomAnchor, constant: -CGFloat(ShinSpacing.lg)),
            infoStack.leadingAnchor.constraint(equalTo: infoCard.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
            infoStack.trailingAnchor.constraint(equalTo: infoCard.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
        ])
        let hopRow = metricRow(label: L10n.Server.whichHop, valueIdentifier: "failure-page.hop")
        hopValueLabel = hopRow.value
        infoStack.addArrangedSubview(hopRow.row)
        let classRow = metricRow(label: L10n.Server.problem, valueIdentifier: "failure-page.class")
        classValueLabel = classRow.value
        infoStack.addArrangedSubview(classRow.row)
        let nextCaption = ServerDesign.label(
            L10n.Server.whatToDoNext, role: .footnote, color: theme.textSecondary, id: "failure-page.next-step-label")
        nextStepLabel = ServerDesign.label("", role: .body, color: theme.text, id: "failure-page.next-step")
        infoStack.addArrangedSubview(nextCaption)
        infoStack.addArrangedSubview(nextStepLabel)
        codeLabel = ServerDesign.label("", role: .monoMeta, color: theme.textSecondary, id: "failure-page.code")
        infoStack.addArrangedSubview(codeLabel)
        retryNoteLabel = ServerDesign.label(
            L10n.Server.alreadyRetriedOnce, role: .footnote, color: theme.textSecondary, id: "failure-page.retried")
        infoStack.addArrangedSubview(retryNoteLabel)
        stack.addArrangedSubview(infoCard)

        progressView = UIView()
        progressView.translatesAutoresizingMaskIntoConstraints = false
        progressView.accessibilityIdentifier = "failure-page.progress"
        progressView.isHidden = true
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.color = theme.text.uiColor
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.accessibilityIdentifier = "failure-page.progress-spinner"
        spinner.startAnimating()
        let progressLabel = ServerDesign.label(
            L10n.Server.retrying, role: .subheadline, color: theme.textSecondary, id: "failure-page.progress-label")
        let progressRow = UIStackView(arrangedSubviews: [spinner, progressLabel])
        progressRow.axis = .horizontal
        progressRow.spacing = CGFloat(ShinSpacing.sm)
        progressRow.alignment = .center
        progressRow.translatesAutoresizingMaskIntoConstraints = false
        progressView.addSubview(progressRow)
        NSLayoutConstraint.activate([
            progressRow.centerXAnchor.constraint(equalTo: progressView.centerXAnchor),
            progressRow.topAnchor.constraint(equalTo: progressView.topAnchor),
            progressRow.bottomAnchor.constraint(equalTo: progressView.bottomAnchor),
            spinner.widthAnchor.constraint(equalToConstant: 24),
            spinner.heightAnchor.constraint(equalToConstant: 24),
        ])
        stack.addArrangedSubview(progressView)

        resultLabel = ServerDesign.label(
            "", role: .subheadline, color: theme.textSecondary, id: "failure-page.result", alignment: .center)
        resultLabel.isHidden = true
        stack.addArrangedSubview(resultLabel)

        let primaryWrap = UIStackView()
        primaryWrap.axis = .vertical
        primaryWrap.translatesAutoresizingMaskIntoConstraints = false
        primaryWrap.accessibilityIdentifier = "failure-page.primary"
        primaryButton = ServerDesign.primaryButton(
            theme: theme, title: L10n.Common.retry, id: "failure-page.primary-button"
        ) { [weak self] in self?.primaryTapped() }
        primaryWrap.addArrangedSubview(primaryButton)
        primaryContainer = primaryWrap
        stack.addArrangedSubview(primaryWrap)

        let closeButton = ServerDesign.secondaryButton(theme: theme, title: L10n.Common.close, id: "failure-page.close") { [weak self] in
            self?.onClose()
        }
        stack.addArrangedSubview(closeButton)

        let diagnosticsButton = ShinTextAction(theme: theme, title: L10n.Server.diagnosticsSummary, link: true) { [weak self] in
            self?.showDiagnostics()
        }
        diagnosticsButton.accessibilityIdentifier = "failure-page.diagnostics"
        diagnosticsButton.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(diagnosticsButton)

        applyModel()
    }

    private func symbolName(for model: ConnectionFailureModel) -> String {
        switch model.failureClass {
        case .hostKey: return "key.slash"
        case .signIn: return "person.crop.circle.badge.exclamationmark"
        case .network: return "wifi.exclamationmark"
        case .onThisDevice: return "lock.trianglebadge.exclamationmark"
        case .afterSignIn: return "exclamationmark.triangle"
        }
    }

    private func applyModel() {
        symbolView.image = UIImage(
            systemName: symbolName(for: model),
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 40, weight: .regular))
        symbolView.tintColor = (model.failureClass == .hostKey ? theme.warning : theme.danger).uiColor
        titleLabel.text = model.title
        explanationLabel.text = model.explanation
        hopValueLabel.text = model.hopLabel
        classValueLabel.text = model.failureClass.label
        nextStepLabel.text = model.nextStep
        codeLabel.text = model.code
        retryNoteLabel.isHidden = !model.showsRetriedNote
        if let primaryAction = model.primaryAction {
            primaryContainer.isHidden = false
            primaryButton.accessibilityIdentifier = primaryAction.accessibilityIdentifier
            primaryButton.accessibilityLabel = primaryAction.title
            if var configuration = primaryButton.configuration {
                configuration.title = primaryAction.title
                primaryButton.configuration = configuration
            }
            primaryButton.setTitle(primaryAction.title, for: .normal)
        } else {
            primaryContainer.isHidden = true
        }
        view.accessibilityLabel = model.title
    }

    private func apply(model newModel: ConnectionFailureModel) {
        model = newModel
        applyModel()
    }

    private func primaryTapped() {
        switch model.primaryAction {
        case .retry:
            retryTask = Task { [weak self] in await self?.performRetry() }
        case .reviewHostKey:
            onReviewHostKey()
        case .editSignIn, .chooseJumpHostKey, .chooseServerKey:
            onEditSignIn()
        case .setJumpPassword:
            onSetJumpPassword()
        case nil:
            break
        }
    }

    public func retryForTesting() async {
        if let retryTask {
            await retryTask.value
            return
        }
        await performRetry()
    }

    private func performRetry() async {
        progressView.isHidden = false
        resultLabel.isHidden = true
        primaryButton.isEnabled = false
        let outcome = await onRetry()
        progressView.isHidden = true
        primaryButton.isEnabled = true
        retryTask = nil
        if let outcome {
            apply(model: outcome)
            resultLabel.text = L10n.Server.checkedAgainOutcome(outcome.title)
            resultLabel.isHidden = false
            retryTask = nil
        } else {
            resultLabel.text = L10n.Server.checkedAgain
            resultLabel.isHidden = false
            onClose()
        }
    }

    private func showDiagnostics() {
        // The app's one diagnostics page (Settings › Help) when the app wires it; the short summary otherwise.
        if let onShowDiagnostics { return onShowDiagnostics() }
        let text = model.diagnosticsSummary.isEmpty
            ? SafeDiagnosticSummary().summary(platform: "iOS", buildMode: "debug")
            : model.diagnosticsSummary
        let dialog = DiagnosticsSummaryViewController(theme: theme, summaryText: text, onCopy: nil) { [weak self] in
            self?.dismiss(animated: true)
        }
        present(dialog, animated: true)
    }
}

@MainActor
public final class DiagnosticsSummaryViewController: UIViewController {
    public let theme: ShinTheme
    public let summaryText: String
    private let onCopyHandler: ((String) -> Void)?
    private let onClose: () -> Void
    private var copiedLabel: ServerLabel!

    public init(
        theme: ShinTheme,
        summaryText: String,
        onCopy: ((String) -> Void)? = nil,
        onClose: @escaping () -> Void = {}
    ) {
        self.theme = theme
        self.summaryText = summaryText
        self.onCopyHandler = onCopy
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func viewDidLoad() {
        super.viewDidLoad()
        let (_, stack) = ServerDesign.scrollStack(
            in: self, theme: theme, scrollID: "diagnostics.scroll", spacing: CGFloat(ShinSpacing.lg), grouped: true)
        let title = ServerDesign.label(
            L10n.Server.safeDiagnosticSummary, role: .title2, color: theme.text, id: "diagnostics.title", alignment: .center)
        stack.addArrangedSubview(title)
        let note = ServerDesign.label(
            L10n.Server.diagnosticsPrivacy,
            role: .subheadline, color: theme.textSecondary, id: "diagnostics.note", alignment: .center)
        stack.addArrangedSubview(note)
        let card = ServerDesign.groupedCardView(theme: theme, id: "diagnostics.card")
        let body = ServerDesign.label(summaryText, role: .monoMeta, color: theme.text, id: "diagnostics.summary")
        body.isAccessibilityElement = true
        body.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(body)
        NSLayoutConstraint.activate([
            body.topAnchor.constraint(equalTo: card.topAnchor, constant: CGFloat(ShinSpacing.lg)),
            body.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -CGFloat(ShinSpacing.lg)),
            body.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
            body.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
        ])
        stack.addArrangedSubview(card)
        let copy = ServerDesign.primaryButton(theme: theme, title: L10n.Server.copySummary, id: "diagnostics.copy") { [weak self] in
            self?.copySummary()
        }
        stack.addArrangedSubview(copy)
        copiedLabel = ServerDesign.label(
            L10n.Common.copied, role: .subheadline, color: theme.textSecondary, id: "diagnostics.copied", alignment: .center)
        copiedLabel.isHidden = true
        stack.addArrangedSubview(copiedLabel)
        let close = ServerDesign.secondaryButton(theme: theme, title: L10n.Common.close, id: "diagnostics.close") { [weak self] in
            self?.onClose()
        }
        stack.addArrangedSubview(close)
    }

    private func copySummary() {
        if let onCopyHandler {
            onCopyHandler(summaryText)
        } else {
            UIPasteboard.general.string = summaryText
        }
        copiedLabel.isHidden = false
        UIAccessibility.post(notification: .announcement, argument: L10n.Common.copied)
    }
}

@MainActor
public final class BrowserFallbackViewController: UIViewController {
    public let theme: ShinTheme
    public let address: String
    private let onClose: () -> Void

    public init(theme: ShinTheme, address: String, onClose: @escaping () -> Void = {}) {
        self.theme = theme
        self.address = address
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.canvas.uiColor
        let (_, stack) = ServerDesign.scrollStack(
            in: self, theme: theme, scrollID: "diagnostics-fallback.scroll", spacing: CGFloat(ShinSpacing.lg))
        let header = UIStackView()
        header.axis = .vertical
        header.alignment = .center
        header.spacing = CGFloat(ShinSpacing.sm)
        header.addArrangedSubview(ServerDesign.symbolView("safari", color: theme.textSecondary, pointSize: 40))
        header.addArrangedSubview(ServerDesign.label(
            L10n.Server.openInBrowser, role: .title2, color: theme.text, id: "diagnostics-fallback.title", alignment: .center))
        header.addArrangedSubview(ServerDesign.label(
            L10n.Server.browserFallbackBody,
            role: .body, color: theme.textSecondary, alignment: .center))
        stack.addArrangedSubview(header)
        let card = ServerDesign.cardView(theme: theme)
        let addressLabel = ServerDesign.label(address, role: .monoMeta, color: theme.text, id: "diagnostics-fallback.address")
        addressLabel.isAccessibilityElement = true
        addressLabel.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(addressLabel)
        NSLayoutConstraint.activate([
            addressLabel.topAnchor.constraint(equalTo: card.topAnchor, constant: CGFloat(ShinSpacing.lg)),
            addressLabel.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -CGFloat(ShinSpacing.lg)),
            addressLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
            addressLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
        ])
        stack.addArrangedSubview(card)
        let close = ServerDesign.secondaryButton(theme: theme, title: L10n.Common.close, id: "diagnostics-fallback.close") { [weak self] in
            self?.onClose()
        }
        stack.addArrangedSubview(close)
    }
}
#endif
