#if canImport(UIKit)
import Foundation
import ShinDesign
import ShinL10n
import UIKit

/// Host Monitor (#884 PR 2B): a live `top`-like sheet for one computer. Identity card, a 2×2 Bento grid (1 column at
/// AX Dynamic Type), Top Processes with a CPU | Memory switch, and the Host & Live Activity rows that Server info
/// had. 100 % UIKit. Polling lives and dies with the view: it starts when the view appears and stops, synchronously,
/// the moment it starts to disappear (`viewWillDisappear`), so a hidden sheet makes 0 collector calls.
@MainActor
public final class HostMonitorViewController: UIViewController {
    public let theme: ShinTheme
    public let poller: HostMonitorPoller
    public let liveModel: LiveTaskStatusModel?
    public let cardsView: HostMonitorCardsView
    public let processSegment = UISegmentedControl(items: ["CPU", L10n.Settings.HostMonitor.memory])

    public var onClose: (() -> Void)?
    /// "Open top in Terminal": the app opens or focuses an interactive `btop`/`htop`/`top` tab.
    public var onOpenTopInTerminal: (() -> Void)?
    public var onConnectionDetails: (() -> Void)?
    public var onHookSetup: (() -> Void)?

    /// The command column of the Top Processes rows, in display order.
    public var processCommandTexts: [String] {
        processRows.map { $0.commandLabel.text ?? "" }
    }

    private let copyText: (String) -> Void
    private let scrollView = UIScrollView()
    private let content = UIStackView()
    private let processHeader = UIStackView()
    private let processTitle = UILabel()
    private let processCard = UIView()
    private let processStack = UIStackView()
    private let footerTitle = UILabel()
    private let footerCard = UIView()
    private let footerStack = UIStackView()
    private let liveLabel = UILabel()
    private var processRows: [HostMonitorProcessRow] = []
    private var snapshot: HostMonitorSnapshot?
    private var sort: HostMonitorProcessSort = .cpu
    private var pollerToken: UUID?
    private var liveToken: UUID?
    private var lastTicks = 0
    private var copied = false
    private var lastCategory: UIContentSizeCategory?

    public init(
        theme: ShinTheme, poller: HostMonitorPoller, liveModel: LiveTaskStatusModel? = nil,
        copyText: @escaping (String) -> Void = { UIPasteboard.general.string = $0 }
    ) {
        self.theme = theme
        self.poller = poller
        self.liveModel = liveModel
        self.copyText = copyText
        cardsView = HostMonitorCardsView(theme: theme)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    isolated deinit {
        if let pollerToken { poller.removeChangeObserver(pollerToken) }
        if let liveToken, let liveModel { liveModel.removeChangeObserver(liveToken) }
        poller.stop()
    }

    // MARK: lifecycle

    private var pageColor: ShinColor { theme.isAppAppearance && !theme.isDark ? theme.surfaceRaised : theme.canvas }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = poller.target.name
        navigationItem.largeTitleDisplayMode = .never
        view.accessibilityIdentifier = "hostMonitor.page"
        view.backgroundColor = pageColor.uiColor
        buildLayout()
        liveLabel.accessibilityIdentifier = "hostMonitor.live"
        liveLabel.isAccessibilityElement = true
        let leading = UIBarButtonItem(customView: liveLabel)
        navigationItem.leftBarButtonItem = leading

        cardsView.onCopyAddress = { [weak self] in self?.copyAddress() }
        cardsView.onResume = { [weak self] in self?.poller.resume() }
        processSegment.accessibilityIdentifier = "hostMonitor.processSort"
        processSegment.selectedSegmentIndex = 0
        processSegment.accessibilityLabel = L10n.Settings.HostMonitor.sortBy
        processSegment.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            sort = processSegment.selectedSegmentIndex == 1 ? .memory : .cpu
            poller.noteInteraction()
            rebuildProcesses()
        }, for: .valueChanged)

        pollerToken = poller.addChangeObserver { [weak self] in self?.pollerChanged() }
        if let liveModel {
            liveToken = liveModel.addChangeObserver { [weak self] in self?.rebuildFooter() }
        }
        view.addGestureRecognizer({
            let touch = UITapGestureRecognizer()
            touch.cancelsTouchesInView = false
            touch.addTarget(self, action: #selector(userTouched))
            return touch
        }())
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.categoryChanged()
        }
        refreshFonts()
        apply(snapshot: poller.snapshot, recordSample: false)
        rebuildFooter()
    }

    @objc private func userTouched() { poller.noteInteraction() }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        installDoneIfModalRoot()
        poller.start()
        updateLiveIndicator()
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        poller.stop()
        updateLiveIndicator()
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        poller.stop()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        categoryChanged()
    }

    private func categoryChanged() {
        guard traitCollection.preferredContentSizeCategory != lastCategory else { return }
        refreshFonts()
        rebuildProcesses()
        rebuildFooter()
    }

    /// Modal root (first in its navigation stack): a Done button that stays on screen. A pushed page keeps Back.
    private func installDoneIfModalRoot() {
        guard let navigationController, navigationController.viewControllers.first === self else { return }
        guard navigationItem.rightBarButtonItem == nil else { return }
        let done = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.close() })
        done.accessibilityIdentifier = "hostMonitor.done"
        navigationItem.rightBarButtonItem = done
        navigationItem.shinNeverMinimizeBar()
    }

    public func close() {
        let handled = onClose != nil
        onClose?()
        if !handled, presentingViewController != nil { dismiss(animated: true) }
    }

    // MARK: content

    /// Shows a reading. `recordSample` feeds the CPU sparkline; the poller calls it once per finished tick.
    public func apply(snapshot: HostMonitorSnapshot?, recordSample: Bool = true) {
        self.snapshot = snapshot
        if let snapshot {
            cardsView.update(
                snapshot: snapshot, recordSample: recordSample, address: poller.target.address, copied: copied)
        } else {
            cardsView.showPending()
        }
        applyLinkState()
        rebuildProcesses()
        updateLiveIndicator()
    }

    /// Re-reads every label in the current UI language (#906) and re-renders the last reading (no new sample).
    public func applyLanguage() {
        guard isViewLoaded else { return }
        processSegment.setTitle(L10n.Settings.HostMonitor.memory, forSegmentAt: 1)
        processSegment.accessibilityLabel = L10n.Settings.HostMonitor.sortBy
        processTitle.text = L10n.Settings.HostMonitor.topProcesses
        footerTitle.text = L10n.Settings.HostMonitor.footerTitle
        cardsView.applyLanguage()
        apply(snapshot: snapshot, recordSample: false)
        rebuildFooter()
    }

    private func pollerChanged() {
        let ticks = poller.completedTicks
        let isNewTick = ticks != lastTicks
        lastTicks = ticks
        copied = false
        apply(snapshot: poller.snapshot, recordSample: isNewTick)
    }

    private func applyLinkState() {
        let paused = poller.state == .paused(.idleTimeout)
        let error = snapshot == nil || poller.lastError != nil ? poller.lastError?.message : nil
        cardsView.showLink(address: poller.target.address, hasSnapshot: snapshot != nil, error: error, canResume: paused)
        if paused { cardsView.statusLabel.text = L10n.Settings.HostMonitor.paused }
        else if let error { cardsView.statusLabel.text = error }
    }

    private func updateLiveIndicator() {
        let (text, ink): (String, ShinColor)
        switch poller.state {
        case .running:
            (text, ink) = snapshot == nil
                ? (L10n.Settings.HostMonitor.waiting, theme.textSecondary)
                : (L10n.Settings.HostMonitor.live, theme.success)
        case .paused: (text, ink) = (L10n.Settings.HostMonitor.paused, theme.warning)
        default: (text, ink) = (snapshot == nil ? L10n.Settings.HostMonitor.waiting : L10n.Settings.HostMonitor.stopped, theme.textSecondary)
        }
        let category = traitCollection.preferredContentSizeCategory
        let font = ShinTypography.font(for: .footnote, category: category)
        let string = NSMutableAttributedString(
            string: "● ", attributes: [.foregroundColor: ink.uiColor, .font: font])
        string.append(NSAttributedString(
            string: text, attributes: [.foregroundColor: theme.textSecondary.uiColor, .font: font]))
        liveLabel.attributedText = string
        liveLabel.accessibilityLabel = text
        liveLabel.sizeToFit()
    }

    private func copyAddress() {
        copyText(poller.target.address)
        copied = true
        cardsView.showCopied()
        UIAccessibility.post(notification: .announcement, argument: L10n.Common.copied)
    }

    // MARK: processes

    private func rebuildProcesses() {
        processStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        processRows = []
        let category = traitCollection.preferredContentSizeCategory
        let top = snapshot?.topProcesses(sortedBy: sort) ?? []
        if top.isEmpty {
            let empty = UILabel()
            empty.numberOfLines = 0
            empty.text = snapshot == nil ? L10n.Settings.HostMonitor.firstReading : L10n.Settings.HostMonitor.noProcesses
            empty.textColor = theme.textSecondary.uiColor
            empty.font = ShinTypography.font(for: .subheadline, category: category)
            empty.accessibilityIdentifier = "hostMonitor.process.empty"
            processStack.addArrangedSubview(Self.padded(empty, minHeight: CGFloat(ShinHitSize.touch)))
        }
        for (index, process) in top.enumerated() {
            let row = HostMonitorProcessRow(theme: theme, index: index, process: process, category: category)
            processRows.append(row)
            processStack.addArrangedSubview(row)
            processStack.addArrangedSubview(Self.separator(theme))
        }
        processStack.addArrangedSubview(makeNavRow(
            title: L10n.Settings.HostMonitor.openTop, symbol: "terminal", identifier: "hostMonitor.openTop",
            chevron: true) { [weak self] in self?.onOpenTopInTerminal?() })
    }

    // MARK: footer

    private func rebuildFooter() {
        footerStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let category = traitCollection.preferredContentSizeCategory
        var rows: [UIView] = []
        if let live = liveModel, live.isVisible {
            if live.isFollowingOther {
                rows.append(Self.padded(
                    Self.textLabel(L10n.Settings.HostMonitor.liveActivityOther(live.otherHostText ?? ""), theme: theme, category: category,
                                   identifier: "hostMonitor.live.other"), minHeight: CGFloat(ShinHitSize.touch)))
                rows.append(makeNavRow(
                    title: live.switchActionTitle, symbol: nil, identifier: "hostMonitor.live.switch", chevron: false
                ) { Task { @MainActor in await live.change() } })
            } else {
                rows.append(Self.padded(
                    Self.textLabel(live.isFollowing ? live.titleText + ". " + live.messageText : live.messageText,
                                   theme: theme, category: category, identifier: "hostMonitor.live.message"),
                    minHeight: CGFloat(ShinHitSize.touch)))
                if let error = live.error {
                    rows.append(Self.padded(
                        Self.textLabel(error, theme: theme, category: category, identifier: "hostMonitor.live.error",
                                       color: theme.danger), minHeight: CGFloat(ShinHitSize.touch)))
                }
                if live.showsAutoSwitch { rows.append(makeSwitchRow(live: live, category: category)) }
                if let title = live.toggleTitle {
                    rows.append(makeNavRow(
                        title: title, symbol: nil, identifier: "hostMonitor.live.toggle", chevron: false
                    ) { Task { @MainActor in await live.change() } })
                }
            }
        }
        rows.append(makeNavRow(
            title: L10n.Settings.HostMonitor.connectionDetails, symbol: nil, identifier: "hostMonitor.connectionDetails", chevron: true
        ) { [weak self] in self?.onConnectionDetails?() })
        rows.append(makeNavRow(
            title: L10n.Settings.HostMonitor.hookSetup, symbol: nil, identifier: "hostMonitor.hookSetup", chevron: true
        ) { [weak self] in self?.onHookSetup?() })
        for (index, row) in rows.enumerated() {
            footerStack.addArrangedSubview(row)
            if index < rows.count - 1 { footerStack.addArrangedSubview(Self.separator(theme)) }
        }
    }

    private func makeSwitchRow(live: LiveTaskStatusModel, category: UIContentSizeCategory) -> UIView {
        let title = UILabel()
        title.numberOfLines = 0
        title.text = L10n.Settings.HostMonitor.showLiveAuto
        title.textColor = theme.text.uiColor
        title.font = ShinTypography.font(for: .body, category: category)
        let subtitle = UILabel()
        subtitle.numberOfLines = 0
        subtitle.text = live.autoSubtitle
        subtitle.textColor = theme.textSecondary.uiColor
        subtitle.font = ShinTypography.font(for: .footnote, category: category)
        let texts = UIStackView(arrangedSubviews: [title, subtitle])
        texts.axis = .vertical
        texts.spacing = 2
        let toggle = ShinSwitch(theme: theme, isOn: live.autoOn) { on in
            Task { @MainActor in await live.setAuto(on) }
        }
        toggle.accessibilityIdentifier = "hostMonitor.live.auto"
        toggle.accessibilityLabel = L10n.Settings.HostMonitor.showLiveAuto
        toggle.setContentHuggingPriority(UILayoutPriority(900), for: .horizontal)
        toggle.setContentCompressionResistancePriority(UILayoutPriority(900), for: .horizontal)
        let row = UIStackView(arrangedSubviews: [texts, toggle])
        row.axis = category.isAccessibilityCategory ? .vertical : .horizontal
        row.alignment = category.isAccessibilityCategory ? .leading : .center
        row.spacing = CGFloat(ShinSpacing.md)
        return Self.padded(row, minHeight: CGFloat(ShinHitSize.touch))
    }

    private func makeNavRow(
        title: String, symbol: String?, identifier: String, chevron: Bool, action: @escaping () -> Void
    ) -> UIControl {
        let category = traitCollection.preferredContentSizeCategory
        let control = UIControl()
        control.accessibilityIdentifier = identifier
        control.isAccessibilityElement = true
        control.accessibilityLabel = title
        control.accessibilityTraits = [.button]
        control.addAction(UIAction { [weak self] _ in
            self?.poller.noteInteraction()
            action()
        }, for: .touchUpInside)
        let label = UILabel()
        label.numberOfLines = 0
        label.text = title
        label.textColor = theme.text.uiColor
        label.font = ShinTypography.font(for: .body, category: category)
        var items: [UIView] = []
        if let symbol {
            let image = UIImageView(image: UIImage(systemName: symbol))
            image.tintColor = theme.textSecondary.uiColor
            image.setContentHuggingPriority(UILayoutPriority(900), for: .horizontal)
            image.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: label.font)
            items.append(image)
        }
        items.append(label)
        if chevron {
            let image = UIImageView(image: UIImage(systemName: "chevron.right"))
            image.tintColor = theme.textTertiary.uiColor
            image.setContentHuggingPriority(UILayoutPriority(900), for: .horizontal)
            image.setContentCompressionResistancePriority(UILayoutPriority(900), for: .horizontal)
            items.append(image)
        }
        let row = UIStackView(arrangedSubviews: items)
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = CGFloat(ShinSpacing.md)
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        control.addSubview(row)
        let inset = CGFloat(ShinSpacing.lg)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: control.topAnchor, constant: ShinSpacing.md),
            row.bottomAnchor.constraint(equalTo: control.bottomAnchor, constant: -CGFloat(ShinSpacing.md)),
            row.leadingAnchor.constraint(equalTo: control.leadingAnchor, constant: inset),
            row.trailingAnchor.constraint(equalTo: control.trailingAnchor, constant: -inset),
            control.heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)),
        ])
        return control
    }

    // MARK: layout

    private func buildLayout() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.accessibilityIdentifier = "hostMonitor.scroll"
        view.addSubview(scrollView)
        content.axis = .vertical
        content.spacing = CGFloat(ShinSpacing.md)
        content.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(content)

        processTitle.text = L10n.Settings.HostMonitor.topProcesses
        processTitle.accessibilityTraits = [.header]
        processTitle.numberOfLines = 0
        processTitle.textColor = theme.textSecondary.uiColor
        processSegment.heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)).isActive = true
        processSegment.setContentCompressionResistancePriority(UILayoutPriority(900), for: .horizontal)
        processSegment.setContentHuggingPriority(UILayoutPriority(900), for: .horizontal)
        processTitle.setContentHuggingPriority(UILayoutPriority(100), for: .horizontal)
        processSegment.selectedSegmentTintColor = theme.surfaceRaised.uiColor
        processHeader.axis = .horizontal
        processHeader.alignment = .center
        processHeader.spacing = CGFloat(ShinSpacing.md)
        processHeader.addArrangedSubview(processTitle)
        processHeader.addArrangedSubview(processSegment)

        processStack.axis = .vertical
        processStack.translatesAutoresizingMaskIntoConstraints = false
        processCard.addSubview(processStack)
        hostMonitorStyleCard(processCard, theme: theme)
        processCard.layer.masksToBounds = true
        pin(processStack, in: processCard)

        footerTitle.text = L10n.Settings.HostMonitor.footerTitle
        footerTitle.accessibilityTraits = [.header]
        footerTitle.numberOfLines = 0
        footerTitle.textColor = theme.textSecondary.uiColor
        footerStack.axis = .vertical
        footerStack.translatesAutoresizingMaskIntoConstraints = false
        footerCard.addSubview(footerStack)
        hostMonitorStyleCard(footerCard, theme: theme)
        footerCard.layer.masksToBounds = true
        pin(footerStack, in: footerCard)

        [cardsView, processHeader, processCard, footerTitle, footerCard].forEach(content.addArrangedSubview)
        content.setCustomSpacing(CGFloat(ShinSpacing.xl), after: cardsView)
        content.setCustomSpacing(CGFloat(ShinSpacing.xl), after: processCard)

        let guide = view.safeAreaLayoutGuide
        let margin = CGFloat(ShinSpacing.lg)
        let fill = content.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -2 * margin)
        fill.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            content.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: margin),
            content.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -margin),
            content.centerXAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerXAnchor),
            content.widthAnchor.constraint(lessThanOrEqualToConstant: CGFloat(ShinLayout.readableWidth)),
            fill,
        ])
        scrollView.contentLayoutGuide.widthAnchor.constraint(equalTo: content.widthAnchor, constant: 2 * margin).isActive = true
    }

    private func pin(_ inner: UIView, in outer: UIView) {
        NSLayoutConstraint.activate([
            inner.topAnchor.constraint(equalTo: outer.topAnchor),
            inner.bottomAnchor.constraint(equalTo: outer.bottomAnchor),
            inner.leadingAnchor.constraint(equalTo: outer.leadingAnchor),
            inner.trailingAnchor.constraint(equalTo: outer.trailingAnchor),
        ])
    }

    private func refreshFonts() {
        let category = traitCollection.preferredContentSizeCategory
        lastCategory = category
        cardsView.setContentSizeCategory(category)
        processTitle.font = ShinTypography.font(for: .subheadline, category: category)
        footerTitle.font = ShinTypography.font(for: .subheadline, category: category)
        processSegment.setTitleTextAttributes([
            .font: ShinTypography.font(for: .subheadline, category: category),
            .foregroundColor: theme.textSecondary.uiColor,
        ], for: .normal)
        processSegment.setTitleTextAttributes([
            .font: ShinTypography.font(for: .subheadline, category: category),
            .foregroundColor: theme.text.uiColor,
        ], for: .selected)
        let ax = category.isAccessibilityCategory
        processHeader.axis = ax ? .vertical : .horizontal
        processHeader.alignment = ax ? .fill : .center
        updateLiveIndicator()
    }

    private static func padded(_ view: UIView, minHeight: CGFloat) -> UIView {
        let holder = UIView()
        view.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(view)
        let inset = CGFloat(ShinSpacing.lg)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: holder.topAnchor, constant: CGFloat(ShinSpacing.md)),
            view.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -CGFloat(ShinSpacing.md)),
            view.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: inset),
            view.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -inset),
            holder.heightAnchor.constraint(greaterThanOrEqualToConstant: minHeight),
        ])
        return holder
    }

    fileprivate static func separator(_ theme: ShinTheme) -> UIView {
        let line = UIView()
        line.backgroundColor = theme.hairline.uiColor
        line.isUserInteractionEnabled = false
        line.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        return line
    }

    private static func textLabel(
        _ text: String, theme: ShinTheme, category: UIContentSizeCategory, identifier: String,
        color: ShinColor? = nil
    ) -> UILabel {
        let label = UILabel()
        label.numberOfLines = 0
        label.text = text
        label.textColor = (color ?? theme.textSecondary).uiColor
        label.font = ShinTypography.font(for: .subheadline, category: category)
        label.accessibilityIdentifier = identifier
        return label
    }
}

/// One Top Processes row: command + %CPU + resident memory, then `PID · user`. Stacks vertically at AX sizes.
@MainActor
final class HostMonitorProcessRow: UIView {
    let commandLabel = UILabel()

    init(theme: ShinTheme, index: Int, process: HostMonitorProcess, category: UIContentSizeCategory) {
        super.init(frame: .zero)
        accessibilityIdentifier = "hostMonitor.process.\(index)"
        let cpuText = process.cpuPercent.map { String(format: "%.1f%%", $0) } ?? "…"
        let memText = HostMonitorFormat.bytes(process.residentBytes)

        commandLabel.text = process.command
        commandLabel.font = ShinTypography.font(for: .headline, category: category)
        commandLabel.textColor = theme.text.uiColor
        commandLabel.accessibilityIdentifier = "hostMonitor.process.\(index).command"
        let cpu = UILabel(), memory = UILabel(), meta = UILabel()
        cpu.text = cpuText
        memory.text = memText
        meta.text = L10n.Settings.HostMonitor.pidUser(process.pid, process.user)
        for label in [cpu, memory] {
            label.font = HostMonitorFormat.digitsFont(.callout, category: category)
            label.textColor = theme.text.uiColor
            label.setContentHuggingPriority(UILayoutPriority(900), for: .horizontal)
            label.setContentCompressionResistancePriority(UILayoutPriority(900), for: .horizontal)
        }
        memory.textColor = theme.textSecondary.uiColor
        cpu.textAlignment = .right
        memory.textAlignment = .right
        commandLabel.setContentHuggingPriority(UILayoutPriority(100), for: .horizontal)
        meta.font = ShinTypography.font(for: .monoMeta, category: category)
        meta.textColor = theme.textTertiary.uiColor
        for label in [commandLabel, cpu, memory, meta] { label.numberOfLines = 0 }

        let ax = category.isAccessibilityCategory
        let figures = UIStackView(arrangedSubviews: [cpu, memory])
        figures.axis = ax ? .vertical : .horizontal
        figures.alignment = .leading
        figures.spacing = ax ? 0 : CGFloat(ShinSpacing.md)
        if !ax {
            // Figures line up across rows: tabular digits, right-aligned in a column wide enough for "142.0%".
            let cpuColumn = ShinTypography.scaledSize(.callout, category: ShinContentSizeCategory(category)) * 4.4
            cpu.widthAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(cpuColumn)).isActive = true
            memory.widthAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(cpuColumn * 1.15)).isActive = true
        } else {
            cpu.textAlignment = .left
            memory.textAlignment = .left
        }
        let top = UIStackView(arrangedSubviews: ax ? [commandLabel, figures] : [commandLabel, cpu, memory])
        top.axis = ax ? .vertical : .horizontal
        top.alignment = ax ? .leading : .firstBaseline
        top.spacing = CGFloat(ShinSpacing.md)
        let stack = UIStackView(arrangedSubviews: [top, meta])
        stack.axis = .vertical
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let inset = CGFloat(ShinSpacing.lg)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: CGFloat(ShinSpacing.sm)),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)),
        ])
        isAccessibilityElement = true
        accessibilityLabel = L10n.Settings.HostMonitor.processSpoken(process.command, cpuText, memText, process.pid, process.user)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
}
#endif
