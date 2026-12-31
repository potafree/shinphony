import ShinL10n
#if canImport(UIKit)
import AppCore
import ShinDesign
import ShinModels
import TerminalCore
import TerminalRenderer
import TerminalUI
import UIKit

/// Where the page's column of bars and canvas ends at the top and bottom.
public enum TerminalPageEdges: Equatable, Sendable {
    /// Below the top safe area and above the keyboard; with the keyboard down the keyboard layout guide sits on the
    /// bottom safe area, so the key bar docks above it.
    case system
    /// Fixed distances from the view's edges, for hosts without a window (Mac host tests and renders).
    case fixed(top: Double, bottom: Double, left: Double = 0, right: Double = 0)
}

/// The terminal page of one open session: the top bar, the connection status line, the canvas with the current
/// tool, and the key bar. The key bar follows the keyboard and docks above the bottom safe area when the keyboard
/// is down. The page never writes local text into the terminal; the status line is its only connection state (M97).
@MainActor
public final class TerminalPageViewController: UIViewController {
    public let theme: ShinTheme
    public let terminalView: TerminalView
    public let topBar: TerminalTopBar
    public let statusBar: ConnectionStatusBar
    public let canvas: ShinFrameCanvasView
    public let keyBar: TerminalKeyBarView
    public let bridge: TerminalSessionBridge
    public let toolProvider: TerminalToolProvider

    public private(set) var session: OpenSession
    public private(set) var header: TerminalPageHeader
    public private(set) var selectedTool: TerminalTool = .terminal
    public var onTerminalCanvasVisibilityChanged: (() -> Void)?
    public private(set) var toolContent: [TerminalTool: UIViewController] = [:]

    public var onBack: (() -> Void)?
    public var onTitle: (() -> Void)?
    public var onTitleLongPress: (() -> Void)?
    public var onRetry: ((String) -> Void)?
    /// The Cancel on the connecting status line; the host disconnects (and may close) the session.
    public var onCancelConnect: (() -> Void)?
    public var onSessionAction: ((TerminalSessionAction, String) -> Void)?
    public var onCustomizeKeyBar: (() -> Void)?
    /// #913: the helpers pill, ⋯ → Helpers / Sibling Helpers, a long press on the breadcrumb, or ⌘⇧H.
    public var onInspectHelpers: (() -> Void)?
    /// #913: the `[↩ Parent]` breadcrumb, ⋯ → Return to …, or ⌘⌥↑ in a child helper.
    public var onReturnToParent: (() -> Void)?
    /// #913: ⋯ → Return & Close Helper Tab in a child helper.
    public var onReturnAndCloseHelper: (() -> Void)?
    /// #884: ⋯ → Host Monitor and ⌘⇧I, on every workspace (host-wide, not per manager); nil offers neither.
    public var onHostMonitor: (() -> Void)? {
        didSet { topBar.onHostMonitor = onHostMonitor == nil ? nil : { [weak self] in self?.onHostMonitor?() } }
    }
    /// The helpers state the host last set; the top bar shows it only while the session is an hc terminal.
    public private(set) var helpersMode: HerdrHelpersBarMode = .none
    public private(set) var customActions: [TerminalCustomAction]
    private var keyBarObserver: NSObjectProtocol?

    /// The composer editor bar (NR-51), docked below the key bar so the
    /// keyboard layout guide puts it directly above the keyboard.
    public let composerView: ComposerView
    /// The dimmed, age-labelled last snapshot shown while a session connects and no live byte has arrived yet.
    public let connectingPreviewView = UIView()
    public let connectingSnapshotImageView = UIImageView()
    public let connectingSnapshotPillLabel = UILabel()
    private let connectingPreviewPill = UIView()
    /// The "Syncing… 4.2 MB" replay-drain pill (TF-239 §4.4, P3-1): a
    /// non-interactive overlay over the canvas shown after 700 ms of a genuine
    /// bulk replay. It never takes a touch, so typing and scrolling stay live.
    let replaySyncPill = UIView()
    let replaySyncLabel = UILabel()
    let replaySyncSpinner = UIActivityIndicatorView(style: .medium)
    private var hasReceivedLiveOutput = false
    /// Armed while connecting/reconnecting or just attached so the first live output chunk
    /// re-arms `terminalView.noteAttached()` even if SSH / deferred PTY open exceeded `attachWindow` (#897).
    private var awaitingFirstLiveOutput = false
    private static let connectingPreviewAlpha: CGFloat = 0.32
    /// A stale fade-out completion must not hide a preview shown since it started.
    private var connectingPreviewGeneration = 0
    /// Test seam: the fade-out animation. Nil runs the real 160 ms `UIView` fade.
    var connectingPreviewFadeOut: ((UIView, @escaping (Bool) -> Void) -> Void)?
    /// Every chunk of remote output, after the page's own handling. Wave 2's coordinator observes this instead of
    /// replacing `terminalView.onDidFeedOutput`.
    public var onDidReceiveTerminalOutput: (() -> Void)?
    /// #898: the user scrolled to the top of the local scrollback (once per drag): the host may fetch older hc
    /// history. Nil by default; wiring lives in the App layer.
    public var onLoadOlderHistory: (() -> Void)? {
        didSet { terminalView.onReachedHistoryTop = onLoadOlderHistory }
    }
    /// The attachment capsule (NR-52b), floating above the key bar.
    public let attachmentCapsule: AttachmentUploadCapsuleView
    /// The voice recording capsule (NR-53b), floating above the key bar.
    public private(set) var voiceCapsule: VoiceCapsuleView?
    /// The capsule's × — the host cancels its running batch.
    public var onAttachmentCancel: (() -> Void)?
    /// The composer's attach button — the host runs the Pro gate + picker +
    /// upload and stages the picked files into the open composer. Setting it
    /// reveals the composer attach button; leaving it nil keeps the composer
    /// exactly as before.
    public var onComposerAttach: (() -> Void)? {
        didSet {
            composerView.onAttachRequested = onComposerAttach == nil
                ? nil
                : { [weak self] in self?.onComposerAttach?() }
        }
    }
    /// The composer's staged-chip × — the host cancels that chip's upload.
    public var onComposerAttachmentRemove: ((String) -> Void)?
    /// Per-session in-memory composer drafts, owned by this page.
    public let composerDrafts = ComposerDraftStore()
    /// Changes on every attach, so an open composer cannot send into a
    /// reconnected session; its draft survives the refusal.
    public private(set) var composerConnectionToken = UUID().uuidString
    public let commandOutputNavigator: CommandOutputNavigator
    private var activeComposer: ComposerModel?
    /// Whether the composer is open. The model outlives a hide (so a staged
    /// attachment survives a chevron tap), while only this flag drives which
    /// input bar is shown.
    private var composerIsOpen = false
    private var clipboardOverride: ((String) -> Void)?
    private var inputFocusOverride: InputFocus?
    /// Test seam: the keyboard height above the bottom safe area, standing in
    /// for the keyboard layout guide on a host with no window. Nil reads the
    /// live guide (TF-239 §1.4.7).
    var keyboardOverlapOverrideForTesting: CGFloat?

    public let edges: TerminalPageEdges
    public let column = UIStackView()
    private let contentArea = UIView()
    /// The terminal's bottom edge follows the content area; while another tool is in front its height is held
    /// instead, so the room the key bar leaves to that tool never resizes the session's grid.
    private var terminalBottom: NSLayoutConstraint?
    private var terminalHeldHeight: NSLayoutConstraint?

    public init(
        theme: ShinTheme, terminal: Terminal, renderer: TerminalRenderer, session: OpenSession,
        header: TerminalPageHeader, traits: TerminalSourceTraits,
        tools: TerminalToolProvider = PlaceholderToolProvider(),
        keyBarActions: [TerminalAccessoryAction] = TerminalAccessoryAction.defaultActions,
        customActions: [TerminalCustomAction] = [],
        keyBarPinnedActions: [TerminalAccessoryAction] = TerminalAccessoryAction.defaultPinnedActions,
        edges: TerminalPageEdges = .system
    ) throws {
        self.customActions = customActions
        self.theme = theme
        self.edges = edges
        self.session = session
        self.header = header
        toolProvider = tools
        terminalView = try TerminalView(terminal: terminal, renderer: renderer, configuration: traits.viewConfiguration)
        terminalView.chromeTheme = theme
        bridge = TerminalSessionBridge(controller: terminalView.controller, traits: traits)
        terminalView.overrideUserInterfaceStyle = theme.isDark ? .dark : .light
        bridge.writeClipboard = { UIPasteboard.general.string = $0 }
        let offered = [TerminalTool.terminal] + tools.tools.filter { $0 != .terminal }
        topBar = TerminalTopBar(theme: theme, header: header, tools: offered)
        statusBar = ConnectionStatusBar(theme: theme)
        canvas = ShinFrameCanvasView(theme: theme)
        keyBar = TerminalKeyBarView(
            theme: theme,
            items: KeyBarItem.bar(actions: keyBarActions, customActions: customActions, pinnedActions: keyBarPinnedActions),
            pinnedActions: keyBarPinnedActions)
        composerView = ComposerView(theme: theme)
        composerView.isHidden = true
        attachmentCapsule = AttachmentUploadCapsuleView(theme: theme)
        commandOutputNavigator = CommandOutputNavigator(terminal: terminalView.terminal)
        super.init(nibName: nil, bundle: nil)
        keyBarObserver = NotificationCenter.default.addObserver(
            forName: .keyBarSettingsChanged, object: nil, queue: .main) { [weak self] note in
            guard let snapshot = note.userInfo?[KeyBarSettingsSnapshot.notificationKey]
                as? KeyBarSettingsSnapshot else { return }
            MainActor.assumeIsolated { [weak self] in self?.apply(keyBarSnapshot: snapshot) }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// The keyboard's look for this page's theme.
    public var keyboardAppearance: UIKeyboardAppearance { theme.isDark ? .dark : .light }

    public var traits: TerminalSourceTraits { bridge.traits }

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.frame.uiColor
        view.accessibilityIdentifier = "terminal-page"

        contentArea.translatesAutoresizingMaskIntoConstraints = false
        contentArea.backgroundColor = theme.canvas.uiColor
        canvas.addCanvasSubview(contentArea)
        terminalView.translatesAutoresizingMaskIntoConstraints = false
        embed(terminalView)
        terminalBottom = contentArea.constraints.first {
            $0.firstItem === terminalView && $0.firstAttribute == .bottom && $0.secondItem === contentArea
        }
        terminalHeldHeight = terminalView.heightAnchor.constraint(equalToConstant: 0)
        setUpReplaySyncPill()

        [topBar, statusBar, canvas, keyBar, composerView].forEach(column.addArrangedSubview)
        column.axis = .vertical
        column.spacing = 0
        column.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(column)
        view.addSubview(attachmentCapsule)
        NSLayoutConstraint.activate([
            attachmentCapsule.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            attachmentCapsule.bottomAnchor.constraint(
                equalTo: keyBar.topAnchor, constant: -AttachmentUploadCapsuleView.keyBarSpacing),
            attachmentCapsule.widthAnchor.constraint(
                lessThanOrEqualToConstant: AttachmentUploadCapsuleView.maxWidth),
            attachmentCapsule.leadingAnchor.constraint(
                greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: ShinSpacing.lg),
            attachmentCapsule.trailingAnchor.constraint(
                lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -ShinSpacing.lg)
        ])
        attachmentCapsule.onCancel = { [weak self] in self?.onAttachmentCancel?() }
        canvas.setContentHuggingPriority(.defaultLow, for: .vertical)
        for bar in [topBar, statusBar, keyBar] {
            let shrink = bar.heightAnchor.constraint(equalToConstant: 0)
            shrink.priority = UILayoutPriority(200)
            shrink.isActive = true
        }
        canvas.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            column.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            contentArea.topAnchor.constraint(equalTo: canvas.canvasView.topAnchor, constant: CGFloat(ShinRadius.canvas)),
            contentArea.leadingAnchor.constraint(equalTo: canvas.canvasView.leadingAnchor),
            contentArea.trailingAnchor.constraint(equalTo: canvas.canvasView.trailingAnchor),
            contentArea.bottomAnchor.constraint(equalTo: canvas.canvasView.bottomAnchor)
        ])

        pinColumnEnds()
        setUpConnectingPreview()
        wireActions()
        wireCommandOutputMenu()
        apply(session: session)
        applyTraits(traitCollection)
        registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitPreferredContentSizeCategory.self]) {
            (self: Self, _: UITraitCollection) in
            self.applyTraits(self.traitCollection)
        }
    }

    /// The session as the registry reports it: the status line follows its connection state. A composer
    /// open on the previous session keeps that session's draft and loads the new session's own.
    public private(set) var peer: SessionPeer?

    public func apply(session: OpenSession) {
        let previousStatus = self.session.status
        let sessionChanged = self.session.id != session.id
        if sessionChanged {
            hasReceivedLiveOutput = false
            awaitingFirstLiveOutput = true
            clearConnectingSnapshotPreview(animated: false)
        }
        if let currentComposer = activeComposer, currentComposer.sessionID != session.id {
            saveComposerDraft(currentComposer)
            self.session = session
            let model = ComposerModel(
                store: composerDrafts, sessionID: session.id, connectionToken: composerConnectionToken)
            activeComposer = model
            composerView.setText(model.editorText)
            composerView.clearError()
        } else {
            self.session = session
        }
        if case .connected = session.status {
            bridge.isReadOnly = false
            if previousStatus != .connected || sessionChanged {
                awaitingFirstLiveOutput = true
                terminalView.noteAttached()
            }
        } else {
            bridge.isReadOnly = true
            awaitingFirstLiveOutput = true
        }
        // The view's own paste paths (edit menu, ⌘V) follow the bridge: no Paste item and no question while the
        // session takes no input.
        terminalView.hardwareKeyboard.isReadOnly = bridge.isReadOnly
        statusBar.apply(ConnectionBanner.make(for: session, peer: peer))
        topBar.setStatus(TerminalHeaderStatus(session.status))
        refreshHelpers()
        // A connect that ends or fails takes the snapshot base with it; only `.connecting` keeps it.
        if case .connecting = session.status {} else { clearConnectingSnapshotPreview() }
    }

    /// The session's computer as saved, so the status line can name it when a connect cannot reach it (#740).
    public func apply(peer: SessionPeer?) {
        guard peer != self.peer else { return }
        self.peer = peer
        statusBar.apply(ConnectionBanner.make(for: session, peer: peer))
    }

    /// True when the page shows an hc terminal: only then are the helpers pill, ⋯ entry and ⌘⇧H offered.
    public var isHcSession: Bool { session.target?.manager == .hc }

    /// The helpers slot (#913 §1.4). Ignored, and hidden at 0 pt, unless the session is an hc terminal.
    public func setHelpers(_ mode: HerdrHelpersBarMode) {
        helpersMode = mode
        refreshHelpers()
    }

    private func refreshHelpers() {
        let wasShown = topBar.hasLeadingAccessory
        topBar.setHelpers(isHcSession ? helpersMode : nil)
        guard isViewLoaded, wasShown != topBar.hasLeadingAccessory else { return }
        applyTraits(traitCollection)
        view.setNeedsLayout()
    }

    /// The app's host items in ⋯ (after Host Monitor); they survive every menu rebuild.
    public func setHostMenuActions(_ actions: [UIMenuElement]) {
        topBar.hostMenuActions = actions
    }

    override public var keyCommands: [UIKeyCommand]? {
        var commands = super.keyCommands ?? []
        if onHostMonitor != nil {
            let monitor = UIKeyCommand(title: L10n.Terminal.hostMonitor, action: #selector(hostMonitorCommand),
                                       input: "i", modifierFlags: [.command, .shift])
            monitor.discoverabilityTitle = L10n.Terminal.hostMonitor
            commands.append(monitor)
        }
        guard isHcSession else { return commands }
        let inspect = UIKeyCommand(title: L10n.Terminal.inspectHelpers, action: #selector(inspectHelpersCommand),
                                   input: "h", modifierFlags: [.command, .shift])
        inspect.discoverabilityTitle = L10n.Terminal.inspectHelpers
        commands.append(inspect)
        if case .parentBreadcrumb = helpersMode {
            commands.append(UIKeyCommand(title: L10n.Terminal.returnToParentCommand, action: #selector(returnToParentCommand),
                                         input: UIKeyCommand.inputUpArrow, modifierFlags: [.command, .alternate]))
        }
        return commands
    }

    @objc private func inspectHelpersCommand() { onInspectHelpers?() }

    @objc private func hostMonitorCommand() { onHostMonitor?() }

    public static let hostMonitorPopoverSize = CGSize(width: 420, height: 600)

    /// #884 §3.2: Host Monitor from this page. Compact width: a `.medium` / `.large` page sheet (starts at
    /// `.medium`, so the terminal keeps streaming above it). Regular width: a 420 × 600 up-arrow popover anchored
    /// to ⋯, kept right of any fold left of the anchor (`folds` in window coordinates).
    public func configureHostMonitorPresentation(_ monitor: UIViewController, folds: [CGRect]) {
        if traitCollection.horizontalSizeClass != .regular {
            monitor.modalPresentationStyle = .pageSheet
            if let sheet = monitor.sheetPresentationController {
                sheet.detents = [.medium(), .large()]
                sheet.selectedDetentIdentifier = .medium
                sheet.prefersGrabberVisible = true
                sheet.prefersScrollingExpandsWhenScrolledToEdge = true
            }
            return
        }
        monitor.modalPresentationStyle = .popover
        monitor.preferredContentSize = Self.hostMonitorPopoverSize
        let anchor: UIView = topBar.moreButton
        guard let popover = monitor.popoverPresentationController else { return }
        popover.sourceView = anchor
        popover.sourceRect = anchor.bounds
        popover.permittedArrowDirections = .up
        var root: UIView = view
        while let parent = root.superview { root = parent }
        let anchorFrame = anchor.convert(anchor.bounds, to: root)
        let clearance = CGFloat(ShinSpacing.md)
        let leftFold = folds.filter { $0.maxX <= anchorFrame.minX }.map(\.maxX).max()
        if let leftFold {
            var margins = popover.popoverLayoutMargins
            margins.left = max(margins.left, leftFold + clearance)
            popover.popoverLayoutMargins = margins
        }
    }

    public func presentHostMonitor(_ monitor: UIViewController, folds: [CGRect] = [], animated: Bool = true) {
        configureHostMonitorPresentation(monitor, folds: folds)
        present(monitor, animated: animated)
    }

    @objc private func returnToParentCommand() { onReturnToParent?() }

    private var connectingSnapshotCapturedAt: Date?
    private var replayDrainStatus: ReplayDrainStatus?

    /// Re-reads every localized string on the page after an in-app language switch: top bar, status line,
    /// key bar, composer and the transient pills. The terminal, its buffer and the connection are kept.
    public func applyLanguage() {
        topBar.applyLanguage()
        topBar.setStatus(TerminalHeaderStatus(session.status))
        statusBar.apply(ConnectionBanner.make(for: session, peer: peer))
        keyBar.applyLanguage()
        composerView.applyLanguage()
        if !connectingPreviewView.isHidden {
            connectingSnapshotPillLabel.text = Self.snapshotLabel(capturedAt: connectingSnapshotCapturedAt, now: Date())
        }
        if !replaySyncPill.isHidden, let replayDrainStatus {
            replaySyncLabel.text = Self.replaySyncPillText(bytesDrained: replayDrainStatus.bytesDrained)
        }
        for content in toolContent.values {
            (content as? any ShinLanguageRefreshing)?.applyLanguage()
        }
        guard isViewLoaded else { return }
        applyTraits(traitCollection)
        view.setNeedsLayout()
    }

    public func apply(header: TerminalPageHeader) {
        self.header = header
        topBar.setHeader(header)
    }

    public func apply(traits: TerminalSourceTraits) {
        bridge.update(traits: traits)
        var configuration = traits.viewConfiguration
        configuration.accessibilityIdentifier = terminalView.configuration.accessibilityIdentifier
        configuration.readyIdentifier = terminalView.configuration.readyIdentifier
        terminalView.configuration = configuration
    }

    /// A saved key bar layout (NR-50): the bar rebuilds at once, no relaunch.
    public func apply(keyBarSnapshot: KeyBarSettingsSnapshot) {
        customActions = keyBarSnapshot.customActions
        keyBar.setPinnedActions(keyBarSnapshot.pinnedActions)
        keyBar.setItems(KeyBarItem.bar(
            actions: keyBarSnapshot.activeActions,
            customActions: keyBarSnapshot.customActions,
            pinnedActions: keyBarSnapshot.pinnedActions))
    }

    deinit {
        MainActor.assumeIsolated {
            if let keyBarObserver { NotificationCenter.default.removeObserver(keyBarObserver) }
        }
    }

    /// Reads the session's output into the terminal and sends typing, keys and replies to it.
    public func attach(_ terminal: any SessionTerminal) {
        composerConnectionToken = UUID().uuidString
        hasReceivedLiveOutput = false
        awaitingFirstLiveOutput = true
        clearConnectingSnapshotPreview(animated: false)
        // An attach / re-attach may be followed by a long transcript replay, so
        // arm the terminal's replay-drain attach window (TF-239 §4.4, P3-1).
        terminalView.noteAttached()
        bridge.attach(terminal) { [weak self] data in self?.terminalView.feed(data) }
    }

    public var isComposerVisible: Bool { !composerView.isHidden }

    /// Shows the upload capsule with the batch's current state (NR-52b).
    public func showAttachmentCapsule(_ state: AttachmentCapsuleState) {
        attachmentCapsule.apply(state)
        attachmentCapsule.show()
        view.bringSubviewToFront(attachmentCapsule)
    }

    public func hideAttachmentCapsule(animated: Bool = true) {
        attachmentCapsule.hide(animated: animated)
    }

    /// The last cached snapshot of this session, shown dimly while it connects and no live byte has arrived. It is
    /// honest history: labelled with its age, and it never takes a touch, so the key bar and navigation stay live.
    public func setConnectingSnapshotPreview(image: UIImage?, capturedAt: Date?, now: Date = Date()) {
        guard let image, session.status == .connecting, !hasReceivedLiveOutput else {
            clearConnectingSnapshotPreview()
            return
        }
        connectingSnapshotImageView.image = image
        connectingSnapshotCapturedAt = capturedAt
        connectingSnapshotPillLabel.text = Self.snapshotLabel(capturedAt: capturedAt, now: now)
        connectingPreviewGeneration += 1
        connectingPreviewView.isHidden = false
        connectingPreviewView.alpha = 1
    }

    private func clearConnectingSnapshotPreview(animated: Bool = true) {
        connectingPreviewGeneration += 1
        let generation = connectingPreviewGeneration
        guard !connectingPreviewView.isHidden else { return }
        guard animated, UIView.areAnimationsEnabled, ShinCapsuleSurface.animatesTransitions() else {
            connectingPreviewView.isHidden = true
            connectingPreviewView.alpha = 1
            return
        }
        let fadeOut = connectingPreviewFadeOut ?? { view, completion in
            UIView.animate(withDuration: 0.16, animations: { view.alpha = 0 }, completion: completion)
        }
        fadeOut(connectingPreviewView) { [weak self] _ in
            guard let self, self.connectingPreviewGeneration == generation else { return }
            self.connectingPreviewView.isHidden = true
            self.connectingPreviewView.alpha = 1
        }
    }

    /// "Last snapshot · 2m ago": the age the person needs to read the base as history, not live output.
    static func snapshotLabel(capturedAt: Date?, now: Date) -> String {
        guard let capturedAt else { return L10n.Terminal.lastSnapshot }
        return L10n.Terminal.lastSnapshotAge(relativeAge(from: capturedAt, to: now))
    }

    static func relativeAge(from capturedAt: Date, to now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(capturedAt)))
        switch seconds {
        case ..<60: return L10n.Common.justNow
        case ..<3_600: return L10n.Terminal.minutesAgo(seconds / 60)
        case ..<86_400: return L10n.Terminal.hoursAgo(seconds / 3_600)
        default: return L10n.Terminal.daysAgo(seconds / 86_400)
        }
    }

    private func setUpConnectingPreview() {
        // A frame-based overlay on the canvas, not a row of the column: the snapshot image's intrinsic size must
        // never reach the column's fitting size, or the status line would grow to make room for it.
        connectingPreviewView.backgroundColor = .clear
        connectingPreviewView.isUserInteractionEnabled = false
        connectingPreviewView.isHidden = true
        connectingPreviewView.accessibilityIdentifier = "terminal-connecting-preview"
        connectingSnapshotImageView.translatesAutoresizingMaskIntoConstraints = false
        connectingSnapshotImageView.contentMode = .scaleAspectFit
        connectingSnapshotImageView.clipsToBounds = true
        connectingSnapshotImageView.alpha = Self.connectingPreviewAlpha
        connectingSnapshotImageView.isUserInteractionEnabled = false
        connectingPreviewPill.translatesAutoresizingMaskIntoConstraints = false
        connectingPreviewPill.backgroundColor = theme.frame.uiColor
        connectingPreviewPill.layer.cornerRadius = CGFloat(ShinRadius.control)
        connectingPreviewPill.layer.cornerCurve = .continuous
        connectingPreviewPill.isUserInteractionEnabled = false
        connectingSnapshotPillLabel.translatesAutoresizingMaskIntoConstraints = false
        connectingSnapshotPillLabel.adjustsFontForContentSizeCategory = true
        connectingSnapshotPillLabel.textColor = theme.text.uiColor
        connectingSnapshotPillLabel.numberOfLines = 0
        connectingSnapshotPillLabel.lineBreakMode = .byWordWrapping
        connectingSnapshotPillLabel.accessibilityIdentifier = "terminal-connecting-snapshot-label"
        connectingPreviewPill.addSubview(connectingSnapshotPillLabel)
        connectingPreviewView.addSubview(connectingSnapshotImageView)
        connectingPreviewView.addSubview(connectingPreviewPill)
        view.insertSubview(connectingPreviewView, aboveSubview: column)
        NSLayoutConstraint.activate([
            connectingSnapshotImageView.topAnchor.constraint(equalTo: connectingPreviewView.topAnchor),
            connectingSnapshotImageView.leadingAnchor.constraint(equalTo: connectingPreviewView.leadingAnchor),
            connectingSnapshotImageView.trailingAnchor.constraint(equalTo: connectingPreviewView.trailingAnchor),
            connectingSnapshotImageView.bottomAnchor.constraint(equalTo: connectingPreviewView.bottomAnchor),
            connectingPreviewPill.topAnchor.constraint(equalTo: connectingPreviewView.topAnchor, constant: 12),
            connectingPreviewPill.leadingAnchor.constraint(greaterThanOrEqualTo: connectingPreviewView.leadingAnchor, constant: 12),
            connectingPreviewPill.trailingAnchor.constraint(equalTo: connectingPreviewView.trailingAnchor, constant: -12),
            connectingSnapshotPillLabel.topAnchor.constraint(equalTo: connectingPreviewPill.topAnchor, constant: 5),
            connectingSnapshotPillLabel.bottomAnchor.constraint(equalTo: connectingPreviewPill.bottomAnchor, constant: -5),
            connectingSnapshotPillLabel.leadingAnchor.constraint(equalTo: connectingPreviewPill.leadingAnchor, constant: 10),
            connectingSnapshotPillLabel.trailingAnchor.constraint(equalTo: connectingPreviewPill.trailingAnchor, constant: -10)
        ])
        refreshConnectingPreviewTypography(traitCollection.preferredContentSizeCategory)
    }

    // MARK: Replay drain pill (TF-239 §4.4, P3-1)

    private func setUpReplaySyncPill() {
        replaySyncPill.translatesAutoresizingMaskIntoConstraints = false
        replaySyncPill.layer.cornerCurve = .continuous
        replaySyncPill.layer.cornerRadius = CGFloat(ShinRadius.control)
        replaySyncPill.isUserInteractionEnabled = false
        replaySyncPill.isHidden = true
        replaySyncPill.accessibilityIdentifier = "terminal-replay-sync-pill"
        replaySyncLabel.translatesAutoresizingMaskIntoConstraints = false
        replaySyncLabel.adjustsFontForContentSizeCategory = true
        replaySyncLabel.numberOfLines = 1
        replaySyncLabel.lineBreakMode = .byClipping
        replaySyncLabel.isUserInteractionEnabled = false
        replaySyncLabel.accessibilityIdentifier = "terminal-replay-sync-label"
        replaySyncSpinner.translatesAutoresizingMaskIntoConstraints = false
        replaySyncSpinner.hidesWhenStopped = false
        replaySyncSpinner.isUserInteractionEnabled = false
        replaySyncSpinner.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [replaySyncSpinner, replaySyncLabel])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = CGFloat(ShinSpacing.xs)
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        replaySyncPill.addSubview(row)
        contentArea.addSubview(replaySyncPill)
        NSLayoutConstraint.activate([
            // Top-center of the canvas, at least 8 pt below the content area's top edge.
            replaySyncPill.topAnchor.constraint(equalTo: contentArea.topAnchor, constant: CGFloat(ShinSpacing.sm)),
            replaySyncPill.centerXAnchor.constraint(equalTo: contentArea.centerXAnchor),
            replaySyncPill.leadingAnchor.constraint(greaterThanOrEqualTo: contentArea.leadingAnchor,
                                                    constant: CGFloat(ShinSpacing.sm)),
            replaySyncPill.trailingAnchor.constraint(lessThanOrEqualTo: contentArea.trailingAnchor,
                                                     constant: -CGFloat(ShinSpacing.sm)),
            row.topAnchor.constraint(equalTo: replaySyncPill.topAnchor, constant: CGFloat(ShinSpacing.sm)),
            row.bottomAnchor.constraint(equalTo: replaySyncPill.bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
            row.leadingAnchor.constraint(equalTo: replaySyncPill.leadingAnchor, constant: CGFloat(ShinSpacing.sm)),
            row.trailingAnchor.constraint(equalTo: replaySyncPill.trailingAnchor, constant: -CGFloat(ShinSpacing.sm))
        ])
        applyReplaySyncTheme()
        refreshReplaySyncTypography(traitCollection.preferredContentSizeCategory)
        applyReplayDrainStatus(nil)
    }

    /// Theme colours for the pill. The page's theme is fixed, so this runs once,
    /// but a trait/theme refresh keeps it correct if that ever changes.
    private func applyReplaySyncTheme() {
        replaySyncPill.backgroundColor = theme.raised.uiColor
        replaySyncPill.layer.borderWidth = 1
        replaySyncPill.layer.borderColor = theme.border.uiColor.withAlphaComponent(0.5).cgColor
        replaySyncLabel.textColor = theme.text.uiColor
        replaySyncSpinner.color = theme.text.uiColor
    }

    /// Caption semibold with tabular numerals, at the current Dynamic Type category.
    private func refreshReplaySyncTypography(_ category: UIContentSizeCategory) {
        let token = ShinContentSizeCategory(category)
        let scale = ShinTypography.scaledSize(.caption, category: token) / ShinTypography.spec(.caption).baseSize
        let size = max(11, ShinTypography.spec(.caption).baseSize * scale)
        replaySyncLabel.font = UIFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)
    }

    /// The host's drain progress: show/hide the pill. `nil` and the pre-700 ms
    /// states hide it; after 700 ms it shows the size (1 decimal) when there is
    /// something worth counting, else the bare "Syncing…".
    func applyReplayDrainStatus(_ status: ReplayDrainStatus?) {
        replayDrainStatus = status
        guard let status, status.showsIndicator else {
            replaySyncPill.isHidden = true
            replaySyncSpinner.stopAnimating()
            return
        }
        // Never let the connecting snapshot pill sit under or over this one.
        clearConnectingSnapshotPreview(animated: false)
        replaySyncLabel.text = Self.replaySyncPillText(bytesDrained: status.bytesDrained)
        replaySyncPill.isHidden = false
        replaySyncSpinner.startAnimating()
    }

    static func replaySyncPillText(bytesDrained: Int) -> String {
        guard bytesDrained >= 100 * 1024 else { return L10n.Terminal.syncing }
        return L10n.Terminal.syncingMegabytes(Double(bytesDrained) / 1_048_576.0)
    }

    private func refreshConnectingPreviewTypography(_ category: UIContentSizeCategory) {
        connectingSnapshotPillLabel.font = ShinTypography.font(for: .footnote, category: category)
    }

    private func noteTerminalOutput(hasBytes: Bool) {
        if hasBytes, awaitingFirstLiveOutput {
            awaitingFirstLiveOutput = false
            terminalView.noteAttached()
        }
        hasReceivedLiveOutput = true
        clearConnectingSnapshotPreview()
        onDidReceiveTerminalOutput?()
    }

    /// Shows the voice recording capsule centred above the key bar (NR-53b).
    public func showVoiceCapsule(_ capsule: VoiceCapsuleView) {
        if voiceCapsule !== capsule {
            voiceCapsule?.removeFromSuperview()
            voiceCapsule = capsule
            capsule.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(capsule)
            NSLayoutConstraint.activate([
                capsule.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                capsule.bottomAnchor.constraint(equalTo: keyBar.topAnchor, constant: -VoiceCapsuleView.keyBarSpacing),
                capsule.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor,
                                                 constant: CGFloat(ShinSpacing.lg)),
                capsule.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor,
                                                  constant: -CGFloat(ShinSpacing.lg)),
            ])
        }
        capsule.isHidden = false
        capsule.refresh()
        view.bringSubviewToFront(capsule)
    }

    /// Hides at once: the capsule's own state change is the feedback, so the
    /// page never leaves a stale capsule on screen while an animation finishes.
    public func hideVoiceCapsule(animated: Bool = true) {
        guard let capsule = voiceCapsule, !capsule.isHidden else { return }
        capsule.isHidden = true
        capsule.alpha = 1
    }

    /// Inserts dictated text into the live session. Nil means it was sent; a
    /// string is the reason it was not, and the caller keeps the user's text.
    @discardableResult
    public func insertVoiceText(_ text: String, andEnter: Bool) -> String? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return L10n.Terminal.noTextToInsert
        }
        guard !bridge.isReadOnly else {
            return L10n.Terminal.notConnectedTextKept
        }
        guard let send = bridge.controller.onSend else {
            return L10n.Terminal.notConnectedTextKept
        }
        send(Data((text + (andEnter ? "\r" : "")).utf8))
        return nil
    }

    /// The pipeline's reference goes into the session's input unmodified: no
    /// trailing Enter, so the user can add instructions before sending.
    public func insertAttachmentReference(_ reference: String) {
        bridge.controller.onSend?(AttachmentReferenceInsertion.bytes(for: reference))
    }

    public func draft(forSessionID sessionID: String) -> String {
        composerDrafts.draft(forSessionID: sessionID)
    }

    /// The key bar's keyboard key (#740): hides the keyboard while the terminal has text input, raises it otherwise.
    /// The key bar stays either way; it docks above the bottom safe area when the keyboard is down.
    public func toggleKeyboard() {
        if let inputFocusOverride {
            inputFocusOverride.isFocused() ? inputFocusOverride.resign() : inputFocusOverride.focus()
        } else if terminalView.isFirstResponder {
            _ = terminalView.resignFirstResponder()
        } else {
            terminalView.focusInput()
        }
    }

    /// The terminal's text-input focus as three calls, so a host test can stand in for it.
    public struct InputFocus {
        public var isFocused: () -> Bool
        public var focus: () -> Void
        public var resign: () -> Void

        public init(isFocused: @escaping () -> Bool, focus: @escaping () -> Void, resign: @escaping () -> Void) {
            self.isFocused = isFocused
            self.focus = focus
            self.resign = resign
        }
    }

    /// Test seam: a Mac host window cannot hold a first responder, so tests replace the focus calls.
    public func setInputFocusForTesting(_ focus: InputFocus?) {
        inputFocusOverride = focus
    }

    /// Opens the composer for the current session with its saved draft and
    /// focuses the editor above the keyboard.
    public func showComposer() {
        // Rebuild when the session changed OR the connection token rotated (a
        // reconnect while the composer was hidden): reusing the old token would
        // refuse every send forever. Finished chips ride across the rebuild.
        let needsRebuild = activeComposer == nil
            || activeComposer?.sessionID != session.id
            || activeComposer?.connectionToken != composerConnectionToken
        if needsRebuild {
            let previous = activeComposer
            if let previous { saveComposerDraft(previous) }
            let model = ComposerModel(
                store: composerDrafts, sessionID: session.id, connectionToken: composerConnectionToken)
            if previous?.sessionID == session.id, let previous {
                model.restoreStagedAttachments(previous.stagedAttachments.filter(\.isReady))
            }
            activeComposer = model
        }
        composerView.setText(activeComposer?.editorText ?? "")
        composerView.clearError()
        composerIsOpen = true
        refreshComposerAttachments()
        refreshInputBars()
        composerView.focusEditor()
    }

    /// Dismisses the composer, keeping the draft and any staged attachment in
    /// memory for its session.
    public func hideComposer() {
        if let activeComposer { saveComposerDraft(activeComposer) }
        composerIsOpen = false
        composerView.resignEditor()
        refreshInputBars()
    }

    // MARK: - Composer staged attachments (TF237 PR-B)

    public var composerStagedAttachments: [ComposerStagedAttachment] {
        activeComposer?.stagedAttachments ?? []
    }

    public func stageComposerAttachment(id: String, displayName: String, thumbnailData: Data?) {
        activeComposer?.stageAttachment(id: id, displayName: displayName, thumbnailData: thumbnailData)
        refreshComposerAttachments()
    }

    public func updateComposerAttachmentProgress(id: String, progress: Double) {
        activeComposer?.updateStagedAttachmentProgress(id: id, progress: progress)
        refreshComposerAttachments()
    }

    /// Applies one batch fraction to every chip still uploading.
    public func updateComposerUploadingProgress(_ progress: Double) {
        guard let activeComposer else { return }
        for attachment in activeComposer.stagedAttachments where attachment.isUploading {
            activeComposer.updateStagedAttachmentProgress(id: attachment.id, progress: progress)
        }
        refreshComposerAttachments()
    }

    public func completeComposerAttachment(id: String, remoteReference: String) {
        activeComposer?.completeStagedAttachment(id: id, remoteReference: remoteReference)
        refreshComposerAttachments()
    }

    public func failComposerUploadingAttachments(message: String) {
        guard let activeComposer else { return }
        for attachment in activeComposer.stagedAttachments where attachment.isUploading {
            activeComposer.failStagedAttachment(id: attachment.id, message: message)
        }
        refreshComposerAttachments()
    }

    public func clearComposerStagedAttachments() {
        activeComposer?.clearStagedAttachments()
        refreshComposerAttachments()
    }

    /// Cancelling a batch drops only the chips still uploading; finished chips
    /// stay so a ready reference is never lost.
    public func removeComposerUploadingAttachments() {
        guard let activeComposer else { return }
        for attachment in activeComposer.stagedAttachments where attachment.isUploading {
            activeComposer.removeStagedAttachment(id: attachment.id)
        }
        refreshComposerAttachments()
    }

    public func removeComposerAttachment(id: String) {
        activeComposer?.removeStagedAttachment(id: id)
        refreshComposerAttachments()
    }

    /// A local, 0-SFTP preview of a staged chip's bytes.
    public func presentComposerAttachmentPreview(_ attachment: ComposerStagedAttachment) {
        guard let data = attachment.thumbnailData, let image = UIImage(data: data) else { return }
        let preview = ComposerAttachmentPreviewViewController(
            theme: theme, image: image, displayName: attachment.displayName)
        if let presentForTesting { presentForTesting(preview) } else { present(preview, animated: true) }
    }

    /// The key bar and the composer belong to the terminal: another tool (Files, Git) shows neither, and
    /// the terminal shows the composer while one is open, else the key bar.
    private func refreshInputBars() {
        let onTerminal = selectedTool == .terminal
        let composing = composerIsOpen && activeComposer != nil
        composerView.isHidden = !(onTerminal && composing)
        keyBar.isHidden = !(onTerminal && !composing)
    }

    /// The staged-attachment tray, rebuilt from the active composer's model.
    private func refreshComposerAttachments() {
        composerView.applyStagedAttachments(activeComposer?.stagedAttachments ?? [])
    }

    private func saveComposerDraft(_ model: ComposerModel) {
        model.editorText = composerView.text
        model.dismiss()
        if session.id == model.sessionID {
            session.draft = composerDrafts.draft(forSessionID: model.sessionID)
        }
    }

    /// Sends the composer text to the session. Bracketed paste follows the
    /// running program's mode; Return is appended only when the toggle is
    /// on. A refused send shows why and keeps the draft.
    public func performComposerSend() {
        guard let activeComposer else { return }
        activeComposer.editorText = composerView.text
        let result = activeComposer.send(
            appendReturn: composerView.appendReturn,
            hasMarkedText: composerView.hasMarkedText,
            bracketedPaste: terminalView.terminal.bracketedPaste,
            currentConnectionToken: composerConnectionToken,
            isReadOnly: bridge.isReadOnly)
        switch result {
        case let .success(data):
            bridge.controller.onSend?(data)
            composerDrafts.clearDraft(forSessionID: activeComposer.sessionID)
            if session.id == activeComposer.sessionID { session.draft = "" }
            self.activeComposer = nil
            composerIsOpen = false
            composerView.setText("")
            composerView.applyStagedAttachments([])
            composerView.resignEditor()
            refreshInputBars()
        case let .failure(error):
            composerView.showError(error.message)
            if session.id == activeComposer.sessionID {
                session.draft = composerDrafts.draft(forSessionID: activeComposer.sessionID)
            }
        }
    }

    /// Test seam: replace the clipboard writer page copies go through.
    public func setClipboardForTesting(_ write: ((String) -> Void)?) {
        clipboardOverride = write
    }

    func writeCopiedText(_ text: String) {
        if let clipboardOverride {
            clipboardOverride(text)
        } else if let writeClipboard = bridge.writeClipboard {
            writeClipboard(text)
        } else {
            UIPasteboard.general.string = text
        }
    }

    /// Copies the last OSC 133 command output. `.noCommandMarks` means the
    /// shell has no marks; the caller presents `showCommandOutputSetup()`.
    @discardableResult
    public func copyLastCommandOutput() -> TerminalCopyOutcome {
        TerminalCopyService(writeClipboard: { [weak self] text in self?.writeCopiedText(text) })
            .copyLastOutput(from: terminalView.terminal)
    }

    @discardableResult
    public func copyWholeBuffer() -> TerminalCopyOutcome {
        TerminalCopyService(writeClipboard: { [weak self] text in self?.writeCopiedText(text) })
            .copyWholeBuffer(from: terminalView.terminal)
    }

    @discardableResult
    public func navigateCommandOutput(previous: Bool) -> (index: Int, count: Int)? {
        let result = previous ? commandOutputNavigator.selectPrevious() : commandOutputNavigator.selectNext()
        if result != nil, let range = terminalView.terminal.selection {
            terminalView.revealSelection(range)
        }
        return result
    }

    /// Test seam: a Mac host window does not run modal presentations, so tests take the presented controller here.
    var presentForTesting: ((UIViewController) -> Void)?

    /// The no-OSC-133 explanation with copyable Bash/Zsh setup snippets.
    public func showCommandOutputSetup() {
        let setup = CommandOutputSetupViewController(theme: theme) { [weak self] text in
            self?.writeCopiedText(text)
        }
        // `UINavigationController` adds its navigation bar (~50-56pt) on top of the root's `preferredContentSize`.
        let sheetHeight: CGFloat = 560
        setup.preferredContentSize = CGSize(width: 540, height: sheetHeight - 56)
        let navigation = UINavigationController(rootViewController: setup)
        navigation.modalPresentationStyle = .formSheet
        if let sheet = navigation.sheetPresentationController {
            let fit = UISheetPresentationController.Detent.custom(
                identifier: .init("commandOutputSetup.fit")
            ) { context in
                min(sheetHeight, context.maximumDetentValue)
            }
            sheet.detents = [fit, .large()]
            sheet.prefersGrabberVisible = true
        }
        if let presentForTesting { presentForTesting(navigation) } else { present(navigation, animated: true) }
    }

    public func selectTool(_ tool: TerminalTool) {
        guard tool != selectedTool else { return }
        if let current = toolContent[selectedTool], selectedTool != .terminal {
            current.willMove(toParent: nil)
            current.view.removeFromSuperview()
            current.removeFromParent()
        }
        let leavingTerminal = selectedTool == .terminal
        selectedTool = tool
        topBar.setSelectedTool(tool)
        terminalView.isHidden = tool != .terminal
        onTerminalCanvasVisibilityChanged?()
        if leavingTerminal, terminalView.bounds.height > 0 {
            terminalHeldHeight?.constant = terminalView.bounds.height
            terminalBottom?.isActive = false
            terminalHeldHeight?.isActive = true
        }
        refreshInputBars()
        guard tool != .terminal else {
            terminalHeldHeight?.isActive = false
            terminalBottom?.isActive = true
            return
        }
        _ = terminalView.resignFirstResponder()
        composerView.resignEditor()
        let content = toolContent[tool] ?? toolProvider.makeContent(for: tool, theme: theme)
        toolContent[tool] = content
        addChild(content)
        embed(content.view)
        content.didMove(toParent: self)
    }

    private var styledWidth: CGFloat = 0

    override public func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        if view.bounds.width != styledWidth { applyTraits(traitCollection) }
        // Before the terminal lays out, so a first layout or rotation with the
        // keyboard already up latches the full unobstructed rows at once
        // (TF-239 §1.4.7). The next pass corrects it if the page geometry
        // moved under us.
        updateUnobstructedHeightHint()
    }

    override public func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateUnobstructedHeightHint()
        // The overlay covers the canvas and nothing else, so it never blocks the top bar or key bar.
        connectingPreviewView.frame = contentArea.convert(contentArea.bounds, to: view)
        // On a short row the token radius would eat the whole height; clamp so the pill keeps crisp corners.
        connectingPreviewPill.layer.cornerRadius = min(CGFloat(ShinRadius.control), connectingPreviewPill.bounds.height / 2)
        replaySyncPill.layer.cornerRadius = min(CGFloat(ShinRadius.control), replaySyncPill.bounds.height / 2)
    }

    // MARK: Unobstructed-height hint (TF-239 §1.4.7)

    /// Tells the terminal the height it would have with no keyboard or
    /// Composer on screen, so the grid latch picks the full rows before the
    /// keyboard is dismissed: the first layout and rotation latch the full
    /// grid, and the first keyboard close sends no `SIGWINCH`. Only the
    /// terminal tool participates; another tool holds the terminal's height.
    private func updateUnobstructedHeightHint() {
        guard selectedTool == .terminal else { return }
        let hint = Self.unobstructedTerminalHeight(
            columnHeight: columnTargetHeight,
            keyboardOverlap: keyboardOverlapHeight,
            chromeHeight: visibleChromeHeight,
            composerExtra: composerExtraHeight)
        guard terminalView.unobstructedHeightHint != hint else { return }
        terminalView.unobstructedHeightHint = hint
        terminalView.setNeedsLayout()
    }

    /// The page height left for the column, before the top bar, status line
    /// and input bar take their share. For `.system` the keyboard layout
    /// guide's top edge is the column's bottom. A guide with no frame yet
    /// (headless host) falls back to the view's bottom safe area.
    private var columnTargetHeight: CGFloat {
        switch edges {
        case .system:
            let guide = view.keyboardLayoutGuide.layoutFrame
            let guideTop = guide.height > 0 ? guide.minY : view.bounds.height - view.safeAreaInsets.bottom
            return max(0, guideTop - view.safeAreaInsets.top)
        case let .fixed(top, bottom, _, _):
            return max(0, view.bounds.height - CGFloat(top) - CGFloat(bottom))
        }
    }

    /// The keyboard's height above the bottom safe area. The page adds it to
    /// the column's height so the hint is the same while the keyboard animates
    /// or is already up. `.fixed` pages have no keyboard guide, so only the
    /// test seam can supply one.
    private var keyboardOverlapHeight: CGFloat {
        if let keyboardOverlapOverrideForTesting { return max(0, keyboardOverlapOverrideForTesting) }
        guard case .system = edges else { return 0 }
        return max(0, view.keyboardLayoutGuide.layoutFrame.height - view.safeAreaInsets.bottom)
    }

    /// The bars the column shows at the moment: the one input bar (key bar or
    /// Composer) plus the header and status line. Hidden arranged subviews are
    /// excluded, exactly as the stack lays them out.
    private var visibleChromeHeight: CGFloat {
        [topBar, statusBar, keyBar, composerView].reduce(0) { height, bar in
            bar.isHidden ? height : height + fittingHeight(bar)
        }
    }

    /// The Composer is taller than the key bar it replaces, so it would hide
    /// part of the latched grid that the key bar's height already accounts
    /// for. The extra is the difference, measured against the key bar's own
    /// height even while it is hidden.
    private var composerExtraHeight: CGFloat {
        guard !composerView.isHidden else { return 0 }
        return max(0, fittingHeight(composerView) - fittingHeight(keyBar))
    }

    /// The height a bar takes in the column, from its own constraints, before
    /// any layout pass has run.
    private func fittingHeight(_ bar: UIView) -> CGFloat {
        bar.systemLayoutSizeFitting(
            CGSize(width: max(view.bounds.width, 1), height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel).height
    }

    /// The terminal height with no keyboard and no Composer: the column's
    /// height (keyboard included, so it is stable while the keyboard animates)
    /// plus the Composer's extra, less the bars and the canvas's top inset.
    static func unobstructedTerminalHeight(columnHeight: CGFloat, keyboardOverlap: CGFloat,
                                           chromeHeight: CGFloat, composerExtra: CGFloat) -> CGFloat {
        max(0, columnHeight + keyboardOverlap + composerExtra - chromeHeight - CGFloat(ShinRadius.canvas))
    }

    private func applyTraits(_ traits: UITraitCollection) {
        let category = traits.preferredContentSizeCategory
        let compact = traits.horizontalSizeClass != .regular
        let width = view.bounds.width > 0 ? Double(view.bounds.width) : nil
        topBar.setStyle(ToolSwitchStyle.resolve(compactWidth: compact, accessibility: category.isAccessibilityCategory,
                                                width: width, hasLeadingBarAccessory: topBar.hasLeadingAccessory))
        topBar.helpersButton.setWide((width ?? 0) >= ToolSwitchStyle.narrowWidthWithAccessory)
        styledWidth = view.bounds.width
        keyBar.centresKeys = !compact
        topBar.setContentSizeCategory(category)
        statusBar.setContentSizeCategory(category)
        refreshConnectingPreviewTypography(category)
        refreshReplaySyncTypography(category)
        applyReplaySyncTheme()
        keyBar.setContentSizeCategory(category)
        composerView.setContentSizeCategory(category)
    }

    private func pinColumnEnds() {
        switch edges {
        case .system:
            view.keyboardLayoutGuide.usesBottomSafeArea = true
            NSLayoutConstraint.activate([
                column.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
                column.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)
            ])
        case let .fixed(top, bottom, left, right):
            let margins = NSDirectionalEdgeInsets(top: 0, leading: CGFloat(left), bottom: 0, trailing: CGFloat(right))
            [topBar, statusBar, keyBar].forEach { $0.directionalLayoutMargins = margins }
            NSLayoutConstraint.activate([
                column.topAnchor.constraint(equalTo: view.topAnchor, constant: CGFloat(top)),
                column.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -CGFloat(bottom))
            ])
        }
    }

    private func embed(_ child: UIView) {
        child.translatesAutoresizingMaskIntoConstraints = false
        contentArea.addSubview(child)
        NSLayoutConstraint.activate([
            child.topAnchor.constraint(equalTo: contentArea.topAnchor),
            child.leadingAnchor.constraint(equalTo: contentArea.leadingAnchor),
            child.trailingAnchor.constraint(equalTo: contentArea.trailingAnchor),
            child.bottomAnchor.constraint(equalTo: contentArea.bottomAnchor)
        ])
    }

    private func wireActions() {
        topBar.onBack = { [weak self] in self?.onBack?() }
        topBar.onTitle = { [weak self] in self?.onTitle?() }
        topBar.onTitleLongPress = { [weak self] in self?.onTitleLongPress?() }
        topBar.onSelectTool = { [weak self] tool in self?.selectTool(tool) }
        topBar.onHelpers = { [weak self] in
            guard let self else { return }
            if case .parentBreadcrumb = helpersMode { onReturnToParent?() } else { onInspectHelpers?() }
        }
        topBar.onHelpersLongPress = { [weak self] in self?.onInspectHelpers?() }
        topBar.onHelpersMenu = { [weak self] action in
            switch action {
            case .inspect: self?.onInspectHelpers?()
            case .returnToParent: self?.onReturnToParent?()
            case .returnAndClose: self?.onReturnAndCloseHelper?()
            }
        }
        topBar.onSessionAction = { [weak self] action in
            guard let self else { return }
            switch action {
            case .paste:
                selectTool(.terminal)
                terminalView.pasteFromPasteboard()
            case .customizeKeyBar:
                onCustomizeKeyBar?()
            default:
                onSessionAction?(action, session.id)
            }
        }
        statusBar.onRetry = { [weak self] in
            guard let self else { return }
            onRetry?(session.id)
        }
        statusBar.onCancel = { [weak self] in self?.onCancelConnect?() }
        keyBar.onCustomize = { [weak self] in self?.onCustomizeKeyBar?() }
        keyBar.onCompose = { [weak self] in self?.showComposer() }
        keyBar.onToggleKeyboard = { [weak self] in self?.toggleKeyboard() }
        terminalView.onInputFocusChange = { [weak self] focused in self?.keyBar.setKeyboardVisible(focused) }
        terminalView.onDidFeedOutput = { [weak self] data in
            self?.noteTerminalOutput(hasBytes: !data.isEmpty)
        }
        terminalView.onReplayDrainStatusChanged = { [weak self] status in
            self?.applyReplayDrainStatus(status)
        }
        keyBar.setKeyboardVisible(terminalView.isFirstResponder)
        composerView.onSendRequested = { [weak self] in self?.performComposerSend() }
        composerView.dismissButton.addAction(UIAction { [weak self] _ in self?.hideComposer() }, for: .touchUpInside)
        composerView.onPreviewAttachment = { [weak self] attachment in
            self?.presentComposerAttachmentPreview(attachment)
        }
        composerView.onRemoveAttachment = { [weak self] id in
            guard let self else { return }
            // Only an in-flight upload needs cancelling; removing a ready chip
            // must not cancel an unrelated batch.
            let wasUploading = self.activeComposer?.stagedAttachments
                .first(where: { $0.id == id })?.isUploading ?? false
            self.removeComposerAttachment(id: id)
            if wasUploading { self.onComposerAttachmentRemove?(id) }
        }
        composerView.onTextChanged = { [weak self] text in
            guard let self, let activeComposer else { return }
            activeComposer.editorText = text
            composerDrafts.setDraft(text, forSessionID: activeComposer.sessionID)
            if session.id == activeComposer.sessionID { session.draft = text }
        }
        bridge.keys.onCustomAction = { [weak self] id in self?.performCustomAction(id: id) }
        keyBar.onPress = { [weak self] item in self?.bridge.keys.press(item) }
        keyBar.onLongPress = { [weak self] item in self?.bridge.keys.longPress(item) }
        bridge.keys.onLockChange = { [weak self] lock in self?.keyBar.show(lock) }
        bridge.keys.readPasteboard = { UIPasteboard.general.string }
        bridge.keys.onPaste = { [weak self] in
            guard let self, !bridge.isReadOnly else { return }
            terminalView.pasteFromPasteboard()
        }
    }

    private func performCustomAction(id: String) {
        guard let action = customActions.first(where: { $0.id == id }), !bridge.isReadOnly else { return }
        if action.kind == .paste {
            terminalView.pasteFromPasteboard()
        } else {
            bridge.controller.onSend?(Data(action.inputText.utf8))
        }
    }
}
#endif
