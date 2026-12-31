#if canImport(UIKit)
import Sessions
import ShinDesign
import ShinL10n
import ShinModels
import UIKit

/// Where the helpers viewer goes (#913 §2.1, §4.2): a `.medium` / `.large` sheet on compact width; an anchored
/// popover on regular width (460 × 640 on a 13" iPad, 420 × 560 below 1000 pt), kept inside the pane that holds its
/// anchor so it never covers a vertical fold.
public enum HerdrHelpersPresentation: Equatable, Sendable {
    case sheet
    case popover(frame: CGRect)

    public static let largePopoverSize = CGSize(width: 460, height: 640)
    public static let popoverSize = CGSize(width: 420, height: 560)
    /// Containers at least this wide get the large popover.
    public static let largeContainerWidth: CGFloat = 1000
    /// Compact-width screens shorter than this (Duo folded, 678 pt) open the sheet at `.large`: `.medium` would
    /// slice the header card and hide the transcript.
    public static let compactHeightLimit: CGFloat = 760
    /// Distance kept from a fold.
    public static let foldClearance = CGFloat(ShinSpacing.md)
    /// Distance kept from the container's edges.
    public static let edgeMargin = CGFloat(ShinSpacing.lg)
    /// Gap between the anchor and the popover.
    public static let anchorGap = CGFloat(ShinSpacing.sm)

    /// `anchor` and `folds` are in the container's coordinates (the window's in the app).
    public static func resolve(containerSize: CGSize, anchor: CGRect, folds: [CGRect],
                               compactWidth: Bool) -> HerdrHelpersPresentation {
        guard !compactWidth else { return .sheet }
        let preferred = containerSize.width >= largeContainerWidth ? largePopoverSize : popoverSize
        let vertical = folds.filter { $0.height > $0.width && $0.minX > 0 && $0.maxX < containerSize.width }
        let leftFold = vertical.filter { $0.maxX <= anchor.midX }.map(\.maxX).max()
        let rightFold = vertical.filter { $0.minX >= anchor.midX }.map(\.minX).min()
        let leftBound = leftFold.map { $0 + foldClearance } ?? edgeMargin
        let rightBound = rightFold.map { $0 - foldClearance } ?? containerSize.width - edgeMargin
        let width = max(0, min(preferred.width, rightBound - leftBound))
        let x = min(max(anchor.midX - width / 2, leftBound), rightBound - width)
        let y = anchor.maxY + anchorGap
        let height = max(0, min(preferred.height, containerSize.height - y - edgeMargin))
        return .popover(frame: CGRect(x: x, y: y, width: width, height: height))
    }
}

/// The helpers viewer inside a parent terminal (#913 §2): a horizontal strip of the parent's helpers, the
/// selected helper's card, its read-only `terminal.read` tail and a state-driven action bar. It renders what the
/// host gives it (the poller's subtree, list and reads) and reports what the person does; it opens no connection.
@MainActor
public final class HerdrHelpersViewController: UIViewController, UIScrollViewDelegate {
    public let theme: ShinTheme
    public let rootAddress: String
    public let titleLabel = UILabel()
    public let liveLabel = UILabel()
    public let refreshButton: ShinIconButton
    public let closeButton: ShinIconButton
    public let peerBanner = UILabel()
    public let emptyLabel = UILabel()
    public let strip: HerdrHelperStripView
    public let headerCard: HerdrHelperHeaderCardView
    public let transcriptCard: HerdrPeekTranscriptCardView
    public let actionBar: HerdrHelperActionBarView
    /// Quick Send (#913 PR 3): docked above the keyboard, in the action bar's place while composing.
    public let quickSendBar: HerdrQuickSendBarView
    /// The outcome of the last send / interrupt / kill / remove, above the bottom bar.
    public let commandFeedbackLabel = HerdrCommandFeedbackLabel()
    public let scrollView = UIScrollView()
    /// The scroll-edge hairline above the action bar: shown while the body continues below it (AX sizes), so the
    /// cut edge reads as a scrolling region, not as clipped text.
    public let scrollEdgeHairline = UIView()

    public private(set) var subtree: HerdrHelperSubtree
    public private(set) var list = HcListResult()
    public private(set) var reads = HerdrReadCache()
    public private(set) var selectedAddress: String?
    public private(set) var showsOlderFinished = false

    /// A chip, a shortcut or a fallback picked another helper (the host points its poller there).
    public var onSelect: ((String) -> Void)?
    public var onOpenTerminal: ((HerdrHelperNode) -> Void)?
    public var onNewSessionInFolder: ((HerdrHelperNode) -> Void)?
    public var onRefresh: (() -> Void)?
    /// `hello.methods` of the helper's herdr-core. Send…, Interrupt, Kill and Remove Record show only for the
    /// methods listed (empty until the first `hello`: nothing mutating is offered).
    public var capabilities: Set<String> = [] {
        didSet {
            guard capabilities != oldValue, isViewLoaded else { return }
            render()
        }
    }
    /// `terminal.send` (the host builds `HcProvider.sendParams`, always `wait: false`); `force` = Send Anyway.
    public var onSend: ((_ address: String, _ text: String, _ force: Bool,
                         _ done: @escaping (HerdrHelperCommandResult) -> Void) -> Void)?
    public var onInterrupt: ((_ address: String, _ done: @escaping (HerdrHelperCommandResult) -> Void) -> Void)?
    public var onKill: ((_ address: String, _ done: @escaping (HerdrHelperCommandResult) -> Void) -> Void)?
    public var onRemove: ((_ address: String, _ done: @escaping (HerdrHelperCommandResult) -> Void) -> Void)?
    /// Asks before `terminal.kill`; the default is the destructive alert (`killAlert`). Test seam.
    public var confirmKill: ((HerdrHelperNode, _ answer: @escaping (Bool) -> Void) -> Void)?
    public var onClose: (() -> Void)?
    /// OD-4: a non-working helper with an unread turn stayed selected for 1.0 s (`terminal.label herdr.seen`).
    public var onMarkSeen: ((String, Int) -> Void)?
    /// Any touch in the viewer, for the poller's idle pause.
    public var onInteraction: (() -> Void)?
    /// Test seam for the 1.0 s seen delay.
    public var scheduleAfter: (TimeInterval, @escaping @MainActor () -> Void) -> HerdrPollCancel = { delay, work in
        let item = DispatchWorkItem { MainActor.assumeIsolated { work() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return HerdrPollCancel { item.cancel() }
    }
    /// Test seam for VoiceOver announcements.
    public var announce: (String) -> Void = { UIAccessibility.post(notification: .announcement, argument: $0) }
    public var writeClipboard: (String) -> Void = { UIPasteboard.general.string = $0 }

    public static let seenDelay: TimeInterval = 1.0

    private let explicitInitial: String?
    private let previousSelection: String?
    private var hasApplied = false
    private var renderedAddress: String?
    private var renderedRead: HcReadResult?
    private var seenTimer: HerdrPollCancel?
    private var seenTimerKey: String?
    private var markedSeen: Set<String> = []
    private var announced: Set<String> = []
    private var category: UIContentSizeCategory = .large
    private let headerRow = UIStackView()
    private let titleGroup = UIStackView()
    private let contentStack = UIStackView()
    private var stripHeight: NSLayoutConstraint?
    private var revealedAddress: String?
    private var quickSendTarget: String?
    private var scrollAboveActionBar: NSLayoutConstraint?
    private var scrollAboveQuickSend: NSLayoutConstraint?

    public init(theme: ShinTheme, rootAddress: String, initialSelection: String? = nil,
                previousSelection: String? = nil, glassEnvironment: ShinGlassEnvironment? = nil) {
        self.theme = theme
        self.rootAddress = rootAddress
        explicitInitial = initialSelection
        self.previousSelection = previousSelection
        subtree = HerdrHelperSubtree(rootAddress: rootAddress)
        refreshButton = ShinIconButton(theme: theme, systemImage: "arrow.clockwise", label: L10n.Common.refresh)
        closeButton = ShinIconButton(theme: theme, systemImage: "xmark", label: L10n.Common.close)
        strip = HerdrHelperStripView(theme: theme)
        headerCard = HerdrHelperHeaderCardView(theme: theme)
        transcriptCard = HerdrPeekTranscriptCardView(theme: theme, glassEnvironment: glassEnvironment)
        actionBar = HerdrHelperActionBarView(theme: theme, glassEnvironment: glassEnvironment)
        quickSendBar = HerdrQuickSendBarView(theme: theme, glassEnvironment: glassEnvironment)
        super.init(nibName: nil, bundle: nil)
        strip.onSelect = { [weak self] address in self?.select(address) }
        strip.onToggleFinished = { [weak self] in self?.toggleOlderFinished() }
        actionBar.onAction = { [weak self] action in self?.perform(action) }
        quickSendBar.onSubmit = { [weak self] text, force in self?.submitQuickSend(text, force: force) }
        quickSendBar.onCancel = { [weak self] in self?.endQuickSend() }
        quickSendBar.onOpenTerminal = { [weak self] in
            guard let self, let node = selectedNode else { return }
            onOpenTerminal?(node)
        }
        refreshButton.onTap = { [weak self] in self?.refreshNow() }
        closeButton.onTap = { [weak self] in self?.close() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: State in

    /// The poller's latest state. `selected` is the poller's choice, used only when the current selection is gone.
    public func apply(subtree: HerdrHelperSubtree, list: HcListResult, reads: HerdrReadCache, selected: String? = nil) {
        let firstApply = !hasApplied
        self.subtree = subtree
        self.list = list
        for address in reads.addresses {
            if let read = reads[address], self.reads[address] != read { self.reads.put(address, read) }
        }
        let displayed = displayedAddresses
        if selectedAddress.map({ !displayed.contains($0) }) ?? true {
            if let selected, displayed.contains(selected) {
                selectedAddress = selected
            } else {
                selectedAddress = subtree.initialSelection(explicit: firstApply ? explicitInitial : nil,
                                                           previous: firstApply ? previousSelection : nil)
            }
        }
        announceNewlyBlocked(silently: firstApply)
        hasApplied = true
        render()
    }

    /// The poller's latest state in one value.
    public func apply(_ snapshot: HerdrHelpersPollerSnapshot) {
        apply(subtree: snapshot.subtree, list: snapshot.list, reads: snapshot.reads, selected: snapshot.selected)
    }

    public func apply(read: HcReadResult, for address: String) {
        reads.put(address, read)
        if address == selectedAddress { renderTranscript() }
    }

    /// A read failed; shown only when nothing is cached for the helper.
    public func applyReadFailure(_ message: String, for address: String) {
        guard address == selectedAddress, reads[address] == nil else { return }
        transcriptCard.showPlaceholder(message)
    }

    /// Re-reads the sheet's localized chrome after an in-app language switch and re-renders the selected
    /// helper; the poller, selection and transcript stay.
    public func applyLanguage() {
        guard isViewLoaded else { return }
        titleLabel.text = L10n.Terminal.helpersTitle
        emptyLabel.text = L10n.Terminal.helpersEmpty
        refreshButton.accessibilityLabel = L10n.Common.refresh
        closeButton.accessibilityLabel = L10n.Common.close
        quickSendBar.applyLanguage()
        transcriptCard.applyLanguage()
        render()
    }

    /// "Live · 2s", "Paused" … beside the title.
    public func setPollStatus(_ text: String) {
        liveLabel.text = text
    }

    // MARK: Selection

    public var displayedNodes: [HerdrHelperNode] {
        subtree.visible + (showsOlderFinished ? subtree.olderFinished : [])
    }

    private var displayedAddresses: [String] { displayedNodes.map(\.address) }

    public var selectedNode: HerdrHelperNode? { selectedAddress.flatMap { subtree.node($0) } }

    public func select(_ address: String) {
        guard displayedAddresses.contains(address) else { return }
        onInteraction?()
        guard address != selectedAddress else { return }
        if quickSendTarget != nil { endQuickSend() }
        commandFeedbackLabel.isHidden = true
        selectedAddress = address
        ShinHaptics.selection()
        onSelect?(address)
        render()
        revealedAddress = address
        strip.revealSelected(animated: true)
    }

    public func selectNext() { step(1) }

    public func selectPrevious() { step(-1) }

    /// ⌘1 … ⌘9.
    public func selectChip(at index: Int) {
        let addresses = displayedAddresses
        guard addresses.indices.contains(index) else { return }
        select(addresses[index])
    }

    private func step(_ delta: Int) {
        let addresses = displayedAddresses
        guard !addresses.isEmpty else { return }
        let current = selectedAddress.flatMap { addresses.firstIndex(of: $0) } ?? (delta > 0 ? -1 : 0)
        let next = (current + delta + addresses.count) % addresses.count
        select(addresses[next])
    }

    private func toggleOlderFinished() {
        showsOlderFinished.toggle()
        onInteraction?()
        if let selectedAddress, !displayedAddresses.contains(selectedAddress) {
            self.selectedAddress = subtree.initialSelection()
        }
        render()
    }

    // MARK: View

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.frame.uiColor
        view.accessibilityIdentifier = "helpers-viewer"

        titleLabel.text = L10n.Terminal.helpersTitle
        titleLabel.numberOfLines = 0
        titleLabel.accessibilityTraits = .header
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required - 1, for: .horizontal)
        liveLabel.text = L10n.Terminal.live
        liveLabel.numberOfLines = 0
        liveLabel.accessibilityIdentifier = "helpers-live"
        let spacer = UIView()
        spacer.setContentHuggingPriority(.fittingSizeLevel, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.fittingSizeLevel, for: .horizontal)
        refreshButton.accessibilityIdentifier = "helpers-refresh"
        closeButton.accessibilityIdentifier = "helpers-close"
        for view in [refreshButton, closeButton] as [UIView] {
            view.setContentHuggingPriority(.required, for: .horizontal)
            view.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        // #952 PR 3: title and Live share a group that stacks at accessibility sizes, so a longer translated title
        // (Helfer, Assistants, ヘルパー) never squeezes Live into a column of single characters at 320 pt AX3.
        titleGroup.spacing = CGFloat(ShinSpacing.sm)
        titleGroup.addArrangedSubview(titleLabel)
        titleGroup.addArrangedSubview(liveLabel)
        for view in [titleGroup, spacer, refreshButton, closeButton] as [UIView] {
            headerRow.addArrangedSubview(view)
        }
        headerRow.axis = .horizontal
        headerRow.alignment = .center
        headerRow.spacing = CGFloat(ShinSpacing.sm)
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        peerBanner.numberOfLines = 0
        peerBanner.isHidden = true
        peerBanner.accessibilityIdentifier = "helpers-peer-banner"
        peerBanner.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.text = L10n.Terminal.helpersEmpty
        emptyLabel.numberOfLines = 0
        emptyLabel.textAlignment = .center
        emptyLabel.isHidden = true
        emptyLabel.accessibilityIdentifier = "helpers-empty"

        commandFeedbackLabel.apply(theme: theme)
        commandFeedbackLabel.isHidden = true
        commandFeedbackLabel.accessibilityIdentifier = "helpers-command-feedback"

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.delegate = self
        scrollEdgeHairline.translatesAutoresizingMaskIntoConstraints = false
        scrollEdgeHairline.backgroundColor = theme.hairline.uiColor
        scrollEdgeHairline.isHidden = true
        scrollEdgeHairline.isUserInteractionEnabled = false
        scrollEdgeHairline.accessibilityIdentifier = "helpers-scroll-edge"
        scrollView.alwaysBounceVertical = false
        scrollView.accessibilityIdentifier = "helpers-scroll"
        contentStack.axis = .vertical
        contentStack.spacing = CGFloat(ShinSpacing.sm)
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        [headerCard, transcriptCard, emptyLabel].forEach(contentStack.addArrangedSubview)
        transcriptCard.setContentHuggingPriority(.fittingSizeLevel, for: .vertical)
        transcriptCard.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        headerCard.setContentHuggingPriority(.required, for: .vertical)
        scrollView.addSubview(contentStack)

        [headerRow, peerBanner, strip, scrollView, scrollEdgeHairline, actionBar, quickSendBar, commandFeedbackLabel]
            .forEach(view.addSubview)
        let margin = CGFloat(ShinSpacing.lg)
        let guide = view.safeAreaLayoutGuide
        let stripHeight = strip.heightAnchor.constraint(equalToConstant: CGFloat(ShinHitSize.touch) + 4)
        self.stripHeight = stripHeight
        let fill = contentStack.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor)
        fill.priority = .defaultLow
        let aboveActions = scrollView.bottomAnchor.constraint(
            equalTo: actionBar.topAnchor, constant: -CGFloat(ShinSpacing.md))
        let aboveQuickSend = scrollView.bottomAnchor.constraint(
            equalTo: quickSendBar.topAnchor, constant: -CGFloat(ShinSpacing.md))
        scrollAboveActionBar = aboveActions
        scrollAboveQuickSend = aboveQuickSend
        aboveActions.isActive = true
        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: guide.topAnchor, constant: CGFloat(ShinSpacing.md)),
            headerRow.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: margin),
            headerRow.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -CGFloat(ShinSpacing.sm)),
            peerBanner.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: CGFloat(ShinSpacing.xs)),
            peerBanner.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: margin),
            peerBanner.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -margin),
            strip.topAnchor.constraint(equalTo: peerBanner.bottomAnchor, constant: CGFloat(ShinSpacing.xs)),
            strip.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            stripHeight,
            scrollView.topAnchor.constraint(equalTo: strip.bottomAnchor, constant: CGFloat(ShinSpacing.sm)),
            scrollView.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: margin),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor,
                                                   constant: -margin),
            contentStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -2 * margin),
            contentStack.heightAnchor.constraint(greaterThanOrEqualTo: scrollView.frameLayoutGuide.heightAnchor),
            fill,
            // The output itself keeps ≥ 140 pt at every size; the footnote adds to the card instead of eating it.
            transcriptCard.textView.heightAnchor.constraint(greaterThanOrEqualToConstant: 140),
            actionBar.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: margin),
            actionBar.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -margin),
            actionBar.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -CGFloat(ShinSpacing.md)),
            // Quick Send replaces the action bar and rides the keyboard (the safe area's edge with none up).
            quickSendBar.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: margin),
            quickSendBar.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -margin),
            quickSendBar.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor,
                                                 constant: -CGFloat(ShinSpacing.md)),
            commandFeedbackLabel.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            commandFeedbackLabel.leadingAnchor.constraint(greaterThanOrEqualTo: guide.leadingAnchor, constant: margin),
            commandFeedbackLabel.trailingAnchor.constraint(lessThanOrEqualTo: guide.trailingAnchor, constant: -margin),
            commandFeedbackLabel.bottomAnchor.constraint(equalTo: actionBar.topAnchor, constant: -CGFloat(ShinSpacing.sm)),
            scrollEdgeHairline.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollEdgeHairline.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollEdgeHairline.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
            scrollEdgeHairline.heightAnchor.constraint(equalToConstant: 1 / max(1, view.traitCollection.displayScale))
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.applyCategory(self.traitCollection.preferredContentSizeCategory)
        }
        applyCategory(traitCollection.preferredContentSizeCategory, force: true)
        render()
    }

    override public func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        applyCategory(traitCollection.preferredContentSizeCategory)
    }

    override public func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        refreshScrollEdge()
        if revealedAddress != selectedAddress, strip.bounds.width > 0 {
            revealedAddress = selectedAddress
            strip.revealSelected(animated: false)
        }
    }

    override public func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if scrollView.contentSize.height > scrollView.bounds.height + 1 { scrollView.flashScrollIndicators() }
    }

    public func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === self.scrollView else { return }
        refreshScrollEdge()
    }

    private func refreshScrollEdge() {
        let hidden = scrollView.contentOffset.y + scrollView.bounds.height >= scrollView.contentSize.height - 1
        if scrollEdgeHairline.isHidden != hidden { scrollEdgeHairline.isHidden = hidden }
    }

    override public func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        cancelSeenTimer()
    }

    private func applyCategory(_ category: UIContentSizeCategory, force: Bool = false) {
        guard force || category != self.category else { return }
        self.category = category
        titleLabel.font = ShinTypography.font(for: .headline, category: category)
        titleLabel.textColor = theme.text.uiColor
        liveLabel.font = ShinTypography.font(for: .footnote, category: category)
        liveLabel.textColor = theme.textSecondary.uiColor
        titleGroup.axis = category.isAccessibilityCategory ? .vertical : .horizontal
        titleGroup.alignment = category.isAccessibilityCategory ? .leading : .center
        titleGroup.spacing = category.isAccessibilityCategory ? 0 : CGFloat(ShinSpacing.sm)
        peerBanner.font = ShinTypography.font(for: .footnote, category: category)
        peerBanner.textColor = theme.textSecondary.uiColor
        emptyLabel.font = ShinTypography.font(for: .subheadline, category: category)
        emptyLabel.textColor = theme.textSecondary.uiColor
        refreshButton.setContentSizeCategory(category)
        closeButton.setContentSizeCategory(category)
        strip.setContentSizeCategory(category)
        headerCard.setContentSizeCategory(category)
        transcriptCard.setContentSizeCategory(category)
        actionBar.setContentSizeCategory(category)
        quickSendBar.setContentSizeCategory(category)
        commandFeedbackLabel.font = ShinTypography.font(for: .footnote, category: category)
        stripHeight?.constant = HerdrHelperChipControl.height(for: category) + 4
        view.setNeedsLayout()
    }

    // MARK: Render

    private func statusDetail(_ address: String) -> HcStatusDetail? {
        list.entries.first { $0.target.name == address }?.status
    }

    private func machineNote(_ node: HerdrHelperNode) -> String? {
        let rootMachine = RemoteSessionTarget(manager: .hc, name: rootAddress).hcMachinePrefix
        guard let machine = node.target.hcMachinePrefix, machine != rootMachine else { return nil }
        return machine
    }

    private func render() {
        let nodes = displayedNodes
        strip.setItems(
            nodes.map { node in
                HerdrHelperStripView.Item(node: node, status: status(node), machineNote: machineNote(node))
            },
            olderFinishedCount: subtree.olderFinishedCount, showsOlderFinished: showsOlderFinished,
            selected: selectedAddress)
        renderPeerBanner()
        guard let node = selectedNode else {
            headerCard.isHidden = true
            transcriptCard.isHidden = true
            emptyLabel.isHidden = false
            actionBar.setActions(primary: nil, secondary: [], overflow: [])
            renderedAddress = nil
            renderedRead = nil
            cancelSeenTimer()
            return
        }
        headerCard.isHidden = false
        transcriptCard.isHidden = false
        emptyLabel.isHidden = true
        headerCard.apply(headerContent(node))
        renderActions(node)
        renderTranscript()
        scheduleSeenIfNeeded(node)
    }

    private func status(_ node: HerdrHelperNode) -> HerdrHelperPresentationStatus {
        var status = HerdrHelperPresentationStatus(node: node, detail: statusDetail(node.address))
        if node.rank == .working, let progress = statusDetail(node.address)?.progress {
            status.word += " · \(progress)%"
        }
        return status
    }

    private func headerContent(_ node: HerdrHelperNode) -> HerdrHelperHeaderCardView.Content {
        let target = node.target
        let detail = statusDetail(node.address)
        var meta: [String] = []
        if node.depth >= 2 {
            let parent = subtree.node(node.parentAddress).map { SessionDisplayTitle.resolve(target: $0.target).primary } ?? node.parentAddress
            meta.append(L10n.Terminal.childOf(parent))
        }
        meta.append(node.address)
        if let machine = machineNote(node) { meta.append(L10n.Terminal.onMachine(machine)) }
        if let directory = target.directory, !directory.isEmpty { meta.append(directory) }
        if let turn = target.hcTurn, !target.isHcFinished { meta.append(L10n.Terminal.turn(Int(turn))) }
        let message: String?
        if target.isHcFinished {
            let runtime = target.hcFinishedMs.flatMap { end in target.hcCreatedMs.map { end - $0 } }
            message = runtime.map { L10n.Terminal.ranFor(Self.duration(ms: $0)) + (target.hcReason.map { " · \($0)" } ?? "") }
        } else if node.rank == .working {
            message = detail?.title ?? detail?.msg ?? target.hcMessage
        } else {
            message = detail?.msg ?? target.hcMessage
        }
        let lineage = node.lineage.isEmpty ? "" : node.lineage + " "
        return HerdrHelperHeaderCardView.Content(
            name: lineage + SessionDisplayTitle.resolve(target: target).primary, agent: target.agent ?? detail?.app, status: status(node),
            meta: meta.joined(separator: " · "), message: message)
    }

    static func duration(ms: Int) -> String {
        let seconds = max(0, ms / 1000)
        if seconds < 60 { return "\(seconds)s" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m" }
        return "\(minutes / 60)h \(minutes % 60)m"
    }

    private func renderActions(_ node: HerdrHelperNode) {
        func offered(_ action: HerdrHelperAction, _ method: String) -> [HerdrHelperAction] {
            capabilities.contains(method) ? [action] : []
        }
        if node.target.isHcFinished {
            if quickSendTarget != nil { endQuickSend() }
            let hasFolder = !(node.target.directory ?? "").isEmpty
            actionBar.setActions(primary: nil, secondary: (hasFolder ? [.newSessionInFolder] : []) + [.copyOutput],
                                 overflow: offered(.removeRecord, HcMethod.rm))
            return
        }
        if quickSendTarget != nil, !capabilities.contains(HcMethod.send) { endQuickSend() }
        let control = offered(.interrupt, HcMethod.interrupt) + offered(.kill, HcMethod.kill)
        if node.rank == .blocked {
            actionBar.setActions(primary: .openTerminalToRespond, secondary: [],
                                 overflow: [.copyOutput] + offered(.send, HcMethod.send) + control)
        } else {
            actionBar.setActions(primary: nil, secondary: [.openTerminal] + offered(.send, HcMethod.send),
                                 overflow: [.copyOutput] + control)
        }
    }

    private func renderTranscript() {
        guard let address = selectedAddress else { return }
        let read = reads[address]
        let reset = renderedAddress != address
        defer {
            renderedAddress = address
            renderedRead = read
        }
        guard let read else {
            if reset { transcriptCard.showPlaceholder(L10n.Terminal.loadingOutput) }
            return
        }
        guard reset || read != renderedRead else { return }
        if read.text.isEmpty {
            transcriptCard.showPlaceholder(L10n.Terminal.noOutputYet)
        } else {
            transcriptCard.setTranscript(read, reset: reset)
        }
    }

    private func renderPeerBanner() {
        let machines = Set(displayedNodes.compactMap(\.target.hcMachinePrefix))
        let down = list.machines.filter { machines.contains($0.name) && !$0.isConnected }.map(\.name).sorted()
        peerBanner.isHidden = down.isEmpty
        peerBanner.text = down.map { L10n.Terminal.peerDisconnected($0) }
            .joined(separator: "\n")
    }

    // MARK: Seen, announcements

    private func scheduleSeenIfNeeded(_ node: HerdrHelperNode) {
        let target = node.target
        guard target.isHcUnread, target.activity != "working", let turn = target.hcTurn else {
            cancelSeenTimer()
            return
        }
        let key = "\(node.address)#\(turn)"
        guard !markedSeen.contains(key) else { return }
        guard seenTimerKey != key else { return }
        cancelSeenTimer()
        seenTimerKey = key
        let address = node.address
        seenTimer = scheduleAfter(Self.seenDelay) { [weak self] in
            guard let self, selectedAddress == address, seenTimerKey == key else { return }
            seenTimer = nil
            seenTimerKey = nil
            markedSeen.insert(key)
            onMarkSeen?(address, turn)
        }
    }

    private func cancelSeenTimer() {
        seenTimer?.cancel()
        seenTimer = nil
        seenTimerKey = nil
    }

    private func announceNewlyBlocked(silently: Bool) {
        for node in subtree.visible where node.rank == .blocked {
            let key = "\(node.address)#\(node.target.hcStatusMs ?? 0)"
            guard announced.insert(key).inserted, !silently else { continue }
            let message = statusDetail(node.address)?.msg ?? node.target.hcMessage
            announce(L10n.Terminal.helperTitleNeedsYou(SessionDisplayTitle.resolve(target: node.target).primary) + (message.map { ": \($0)" } ?? ""))
        }
    }

    // MARK: Actions

    private func perform(_ action: HerdrHelperAction) {
        onInteraction?()
        guard let node = selectedNode else { return }
        switch action {
        case .openTerminal, .openTerminalToRespond:
            onOpenTerminal?(node)
        case .newSessionInFolder:
            onNewSessionInFolder?(node)
        case .copyOutput:
            if let text = reads[node.address]?.text { writeClipboard(text) }
        case .send:
            beginQuickSend(node)
        case .interrupt:
            interrupt(node)
        case .kill:
            askToKill(node)
        case .removeRecord:
            removeRecord(node)
        }
    }

    // MARK: Commands (#913 PR 3)

    private func beginQuickSend(_ node: HerdrHelperNode) {
        guard capabilities.contains(HcMethod.send), !node.target.isHcFinished else { return }
        quickSendTarget = node.address
        quickSendBar.inputField.textField.placeholder = L10n.Terminal.messageHelper(SessionDisplayTitle.resolve(target: node.target).primary)
        setFeedback(nil)
        actionBar.isHidden = true
        scrollAboveActionBar?.isActive = false
        scrollAboveQuickSend?.isActive = true
        quickSendBar.present()
    }

    private func endQuickSend() {
        quickSendTarget = nil
        quickSendBar.dismiss()
        actionBar.isHidden = false
        scrollAboveQuickSend?.isActive = false
        scrollAboveActionBar?.isActive = true
    }

    private func submitQuickSend(_ text: String, force: Bool) {
        onInteraction?()
        guard let address = quickSendTarget, let node = subtree.node(address), let onSend else {
            quickSendBar.showError(L10n.Terminal.sendUnavailable)
            return
        }
        let title = SessionDisplayTitle.resolve(target: node.target).primary
        onSend(address, text, force) { [weak self] result in
            guard let self, quickSendTarget == address else { return }
            switch result {
            case .ok:
                endQuickSend()
                setFeedback(L10n.Terminal.sentTo(title))
            case .blocked:
                quickSendBar.showBlockedPrompt()
            case let .failed(message):
                quickSendBar.showError(message)
                setFeedback(message)
            }
        }
    }

    private func interrupt(_ node: HerdrHelperNode) {
        guard let onInterrupt else { return }
        let title = SessionDisplayTitle.resolve(target: node.target).primary
        onInterrupt(node.address) { [weak self] result in
            switch result {
            case let .ok(outcome):
                switch outcome {
                case "stopped": self?.setFeedback(L10n.Terminal.titleStopped(title))
                case "exited": self?.setFeedback(L10n.Terminal.titleExited(title))
                case "still_working": self?.setFeedback(L10n.Terminal.titleStillWorking(title))
                default: self?.setFeedback(L10n.Terminal.interruptSent(title))
                }
            case .blocked:
                self?.setFeedback(L10n.Terminal.titleWaiting(title))
            case let .failed(message):
                self?.setFeedback(message)
            }
            self?.onRefresh?()
        }
    }

    private func askToKill(_ node: HerdrHelperNode) {
        let answer: (Bool) -> Void = { [weak self] confirmed in
            guard confirmed else { return }
            self?.kill(node)
        }
        if let confirmKill {
            confirmKill(node, answer)
        } else {
            present(killAlert(for: node, confirm: answer), animated: true)
        }
    }

    /// The destructive confirmation for `terminal.kill`: Kill (red) and Cancel.
    func killAlert(for node: HerdrHelperNode, confirm: @escaping (Bool) -> Void) -> UIAlertController {
        let alert = UIAlertController(
            title: L10n.Terminal.killTitle(SessionDisplayTitle.resolve(target: node.target).primary),
            message: L10n.Terminal.killMessage(node.address), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.Terminal.kill, style: .destructive) { _ in confirm(true) })
        alert.addAction(UIAlertAction(title: L10n.Common.cancel, style: .cancel) { _ in confirm(false) })
        return alert
    }

    private func kill(_ node: HerdrHelperNode) {
        guard let onKill else { return }
        let title = SessionDisplayTitle.resolve(target: node.target).primary
        onKill(node.address) { [weak self] result in
            if case let .failed(message) = result {
                self?.setFeedback(message)
            } else {
                self?.setFeedback(L10n.Terminal.killedTitle(title))
            }
            self?.onRefresh?()
        }
    }

    private func removeRecord(_ node: HerdrHelperNode) {
        guard let onRemove else { return }
        let title = SessionDisplayTitle.resolve(target: node.target).primary
        onRemove(node.address) { [weak self] result in
            if case let .failed(message) = result {
                self?.setFeedback(message)
            } else {
                self?.setFeedback(L10n.Terminal.removedTitle(title))
            }
            self?.onRefresh?()
        }
    }

    private func setFeedback(_ text: String?) {
        commandFeedbackLabel.text = text
        commandFeedbackLabel.isHidden = text == nil
        if let text { announce(text) }
    }

    private func refreshNow() {
        onInteraction?()
        onRefresh?()
    }

    private func close() {
        cancelSeenTimer()
        onClose?()
        if presentingViewController != nil { dismiss(animated: true) }
    }

    // MARK: Keyboard

    override public var keyCommands: [UIKeyCommand]? {
        var commands: [UIKeyCommand] = [
            UIKeyCommand(title: L10n.Terminal.previousHelper, action: #selector(previousCommand), input: "[",
                         modifierFlags: [.command, .shift]),
            UIKeyCommand(title: L10n.Terminal.nextHelper, action: #selector(nextCommand), input: "]",
                         modifierFlags: [.command, .shift]),
            UIKeyCommand(title: L10n.Terminal.previousHelper, action: #selector(previousCommand), input: "[",
                         modifierFlags: [.command]),
            UIKeyCommand(title: L10n.Terminal.nextHelper, action: #selector(nextCommand), input: "]", modifierFlags: [.command]),
            UIKeyCommand(title: L10n.Terminal.openInTerminal, action: #selector(openCommand), input: "\r",
                         modifierFlags: [.command]),
            UIKeyCommand(title: L10n.Common.refresh, action: #selector(refreshCommand), input: "r", modifierFlags: [.command]),
            UIKeyCommand(title: L10n.Common.close, action: #selector(closeCommand), input: UIKeyCommand.inputEscape,
                         modifierFlags: []),
            UIKeyCommand(title: L10n.Common.close, action: #selector(closeCommand), input: "w", modifierFlags: [.command])
        ]
        for index in 1...9 {
            commands.append(UIKeyCommand(title: L10n.Terminal.helperIndex(index), action: #selector(chipCommand(_:)),
                                         input: "\(index)", modifierFlags: [.command]))
        }
        return commands
    }

    @objc private func previousCommand() { selectPrevious() }
    @objc private func nextCommand() { selectNext() }
    @objc private func refreshCommand() { refreshNow() }
    @objc private func closeCommand() { close() }

    @objc private func openCommand() {
        guard let node = selectedNode, !node.target.isHcFinished else { return }
        onOpenTerminal?(node)
    }

    @objc private func chipCommand(_ command: UIKeyCommand) {
        guard let input = command.input, let index = Int(input) else { return }
        selectChip(at: index - 1)
    }
}

/// The outcome of the last command: a small raised pill over the transcript's bottom edge (a toast, not content).
public final class HerdrCommandFeedbackLabel: UILabel {
    private static let inset = UIEdgeInsets(top: CGFloat(ShinSpacing.sm), left: CGFloat(ShinSpacing.md),
                                            bottom: CGFloat(ShinSpacing.sm), right: CGFloat(ShinSpacing.md))

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        numberOfLines = 0
        textAlignment = .center
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func apply(theme: ShinTheme) {
        textColor = theme.text.uiColor
        backgroundColor = theme.raised.uiColor
        layer.borderWidth = 0.5
        layer.borderColor = theme.hairline.uiColor.cgColor
        ShinGlass.applyContinuousCorners(to: self, radius: ShinRadius.cardContinuous)
    }

    override public func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: Self.inset)) }

    override public var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + Self.inset.left + Self.inset.right,
                      height: size.height + Self.inset.top + Self.inset.bottom)
    }

    override public func textRect(forBounds bounds: CGRect, limitedToNumberOfLines numberOfLines: Int) -> CGRect {
        let inner = super.textRect(forBounds: bounds.inset(by: Self.inset), limitedToNumberOfLines: numberOfLines)
        return inner.inset(by: UIEdgeInsets(top: -Self.inset.top, left: -Self.inset.left,
                                            bottom: -Self.inset.bottom, right: -Self.inset.right))
    }
}

/// The `herdr-core` methods the viewer's commands need (`hello.methods`).
enum HcMethod {
    static let send = HcProvider.sendMethod
    static let interrupt = HcProvider.interruptMethod
    static let kill = HcProvider.killMethod
    static let rm = HcProvider.rmMethod
}

extension TerminalPageViewController {
    /// Sets up how `helpers` will be presented from this page (#913 §4.2): a `.medium` / `.large` sheet on compact
    /// width; an up-arrow popover anchored to the helpers pill (⋯ when it is hidden) on regular width, sized and
    /// kept inside the pane that holds the anchor. `folds` are in window coordinates.
    public func configureHelpersPresentation(_ helpers: HerdrHelpersViewController, folds: [CGRect]) {
        if traitCollection.horizontalSizeClass != .regular {
            helpers.modalPresentationStyle = .pageSheet
            if let sheet = helpers.sheetPresentationController {
                sheet.detents = [.medium(), .large()]
                sheet.prefersGrabberVisible = true
                sheet.prefersScrollingExpandsWhenScrolledToEdge = false
                sheet.largestUndimmedDetentIdentifier = .medium
                var root: UIView = view
                while let parent = root.superview { root = parent }
                let height = root.window?.bounds.height ?? root.bounds.height
                if height > 0, height < HerdrHelpersPresentation.compactHeightLimit {
                    sheet.selectedDetentIdentifier = .large
                }
            }
            return
        }
        helpers.modalPresentationStyle = .popover
        let anchor: UIView = topBar.helpersButton.isHidden ? topBar.moreButton : topBar.helpersButton
        var root: UIView = view
        while let parent = root.superview { root = parent }
        let anchorFrame = anchor.convert(anchor.bounds, to: root)
        let resolved = HerdrHelpersPresentation.resolve(
            containerSize: root.bounds.size, anchor: anchorFrame, folds: folds, compactWidth: false)
        guard let popover = helpers.popoverPresentationController else { return }
        popover.sourceView = anchor
        popover.sourceRect = anchor.bounds
        popover.permittedArrowDirections = .up
        if case let .popover(frame) = resolved {
            helpers.preferredContentSize = frame.size
            popover.popoverLayoutMargins = UIEdgeInsets(
                top: HerdrHelpersPresentation.anchorGap, left: frame.minX,
                bottom: HerdrHelpersPresentation.edgeMargin, right: max(0, root.bounds.width - frame.maxX))
        }
    }

    /// Presents the helpers viewer from this page.
    public func presentHelpers(_ helpers: HerdrHelpersViewController, folds: [CGRect] = [], animated: Bool = true) {
        configureHelpersPresentation(helpers, folds: folds)
        present(helpers, animated: animated)
    }
}
#endif
