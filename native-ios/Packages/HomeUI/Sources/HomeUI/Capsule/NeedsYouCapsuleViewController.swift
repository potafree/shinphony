#if canImport(UIKit)
import Inventory
import ShinDesign
import UIKit

/// Marks an announcement seen. The capsule calls this on tap; the watcher is
/// the production implementation, tests inject a fake.
public protocol NeedsYouSeenMarking: AnyObject {
    func markSeen(_ conversationId: String)
    func markAllSeen()
}

/// One warning haptic per shown announcement.
public protocol NeedsYouWarningHapticSink: AnyObject {
    func warning()
}

public final class UIKitNeedsYouWarningHapticSink: NeedsYouWarningHapticSink {
    public init() {}
    public func warning() {
        MainActor.assumeIsolated {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }
}

/// Posts the spoken sentence to VoiceOver.
public protocol NeedsYouAccessibilityAnnouncer: AnyObject {
    func announce(_ text: String)
}

public final class UIAccessibilityNeedsYouAnnouncer: NeedsYouAccessibilityAnnouncer {
    public init() {}
    public func announce(_ text: String) {
        MainActor.assumeIsolated {
            UIAccessibility.post(notification: .announcement, argument: text)
        }
    }
}

private final class WatcherSeenMarker: NeedsYouSeenMarking {
    private let watcher: NeedsYouWatcher
    init(watcher: NeedsYouWatcher) { self.watcher = watcher }
    func markSeen(_ conversationId: String) { _ = watcher.markSeen(conversationId) }
    func markAllSeen() { _ = watcher.markAllSeen() }
}

private final class DispatchHold: NeedsYouHoldCancellation {
    private var item: DispatchWorkItem?
    init(item: DispatchWorkItem) { self.item = item }
    func cancel() {
        item?.cancel()
        item = nil
    }
}

/// Presents `needs you` announcements as one pill under the top bar. The
/// watcher (NR-42) owns the rules — de-duplication, foreground suppression,
/// unseen state; this controller only shows, taps, swipes and times out.
/// A newer announcement replaces the current one in place; the pill hides
/// after `holdFor` (6 s by default) on the injected scheduler.
@MainActor
public final class NeedsYouCapsuleViewController: UIViewController {
    public var theme: ShinTheme {
        didSet { if isViewLoaded { capsuleView.applyTheme(theme) } }
    }

    public var onOpen: ((String) -> Void)?
    public var onOpenList: (() -> Void)?

    public let capsuleView: NeedsYouCapsuleView
    public private(set) var currentAnnouncement: NeedsYouAnnouncement?
    public private(set) var lastEntranceKind: NeedsYouCapsuleEntranceKind?

    public var isCapsuleVisible: Bool { currentAnnouncement != nil }
    /// Reduce Motion: no travel, a 160 ms fade (DESIGN, Elevation).
    public static let fadeDuration: TimeInterval = 0.16

    private let watcher: NeedsYouWatcher
    private let seenMarker: NeedsYouSeenMarking
    private let hapticSink: NeedsYouWarningHapticSink
    private let announcer: NeedsYouAccessibilityAnnouncer
    private let scheduler: NeedsYouPresenter.HoldScheduler
    private let holdFor: TimeInterval
    private let reduceMotionProvider: () -> Bool
    private var hold: NeedsYouHoldCancellation?
    private var currentKey: String?

    public init(
        theme: ShinTheme,
        watcher: NeedsYouWatcher = NeedsYouWatcher(),
        seenMarker: NeedsYouSeenMarking? = nil,
        onOpen: ((String) -> Void)? = nil,
        onOpenList: (() -> Void)? = nil,
        hapticSink: NeedsYouWarningHapticSink? = nil,
        announcer: NeedsYouAccessibilityAnnouncer? = nil,
        scheduler: NeedsYouPresenter.HoldScheduler? = nil,
        holdFor: TimeInterval = 6,
        reduceMotionProvider: (() -> Bool)? = nil
    ) {
        self.theme = theme
        self.watcher = watcher
        self.seenMarker = seenMarker ?? WatcherSeenMarker(watcher: watcher)
        self.onOpen = onOpen
        self.onOpenList = onOpenList
        self.hapticSink = hapticSink ?? UIKitNeedsYouWarningHapticSink()
        self.announcer = announcer ?? UIAccessibilityNeedsYouAnnouncer()
        self.scheduler = scheduler ?? { interval, work in
            let item = DispatchWorkItem(block: work)
            DispatchQueue.main.asyncAfter(deadline: .now() + interval, execute: item)
            return DispatchHold(item: item)
        }
        self.holdFor = holdFor
        self.reduceMotionProvider = reduceMotionProvider ?? { UIAccessibility.isReduceMotionEnabled }
        capsuleView = NeedsYouCapsuleView(theme: theme)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.addSubview(capsuleView)
        // A finger tap on a plain UIControl sends touchUpInside; keyboard and pointer activation send
        // primaryActionTriggered. handleCapsuleTap hides the capsule, so a second event finds no announcement.
        capsuleView.addAction(UIAction { [weak self] _ in self?.handleCapsuleTap() }, for: [.touchUpInside, .primaryActionTriggered])
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        capsuleView.addGestureRecognizer(pan)
        NSLayoutConstraint.activate([
            capsuleView.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            capsuleView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            capsuleView.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 16),
            capsuleView.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -16),
            capsuleView.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
        ])
        // F3b (A4): this view is as tall as the capsule (plus the 8 pt above and below), so whoever holds it needs
        // no fixed height. Weaker than the labels' hugging: a host that sizes this view does not stretch the capsule.
        let fit = view.bottomAnchor.constraint(equalTo: capsuleView.bottomAnchor, constant: 8)
        fit.priority = UILayoutPriority(100)
        fit.isActive = true
        capsuleView.isHidden = true
    }

    /// Feeds the watcher and shows what it announces. `nil` (nothing new, or
    /// the session is in the foreground) leaves the capsule as it is.
    @discardableResult
    public func observe(_ entries: [AgentEntry], foregroundId: String? = nil) -> NeedsYouAnnouncement? {
        guard let announcement = watcher.observe(entries, foregroundId: foregroundId) else { return nil }
        show(announcement)
        return announcement
    }

    public func show(_ announcement: NeedsYouAnnouncement, animated: Bool = true) {
        loadViewIfNeeded()
        let presentation = NeedsYouCapsulePresentation.make(announcement)
        let isNew = presentation.identityKey != currentKey
        let replacing = currentAnnouncement != nil
        currentAnnouncement = announcement
        currentKey = presentation.identityKey
        capsuleView.apply(presentation)
        capsuleView.isHidden = false
        restartHold()
        if isNew {
            hapticSink.warning()
            announcer.announce(presentation.accessibilityLabel)
        }
        lastEntranceKind = NeedsYouCapsuleEntranceKind.kind(reduceMotion: reduceMotionProvider())
        guard animated, !replacing, let kind = lastEntranceKind else {
            capsuleView.alpha = 1
            capsuleView.transform = .identity
            return
        }
        switch kind {
        case .spring:
            capsuleView.alpha = 0
            capsuleView.transform = CGAffineTransform(translationX: 0, y: -18)
            UIView.animate(withDuration: 0.38, delay: 0, usingSpringWithDamping: 1.0, initialSpringVelocity: 0, options: [.allowUserInteraction]) {
                self.capsuleView.alpha = 1
                self.capsuleView.transform = .identity
            }
        case .fade:
            capsuleView.alpha = 0
            capsuleView.transform = .identity
            UIView.animate(withDuration: Self.fadeDuration, delay: 0, options: [.allowUserInteraction]) {
                self.capsuleView.alpha = 1
            }
        }
    }

    /// Re-renders the capsule's words in the current language (no haptic, no new announcement).
    public func applyLanguage() {
        guard let currentAnnouncement, isViewLoaded else { return }
        capsuleView.apply(NeedsYouCapsulePresentation.make(currentAnnouncement))
    }

    /// An already visible announcement may acquire a new label without becoming a new event.
    public func refreshTitles(_ title: (AgentEntry) -> String?) {
        guard var announcement = currentAnnouncement else { return }
        announcement.pending = announcement.pending.map { entry in
            var copy = entry
            if let projected = title(entry) { copy.projectedTitle = projected }
            return copy
        }
        let presentation = NeedsYouCapsulePresentation.make(announcement)
        guard presentation.identityKey == currentKey else { return }
        currentAnnouncement = announcement
        capsuleView.apply(presentation)
    }

    public func hideCapsule() {
        hold?.cancel()
        hold = nil
        currentAnnouncement = nil
        currentKey = nil
        if isViewLoaded {
            capsuleView.isHidden = true
            capsuleView.alpha = 1
            capsuleView.transform = .identity
        }
    }

    public func handleCapsuleTap() {
        guard let announcement = currentAnnouncement else { return }
        if announcement.opensList {
            seenMarker.markAllSeen()
            let openList = onOpenList
            hideCapsule()
            openList?()
        } else {
            let id = announcement.newest.id
            seenMarker.markSeen(id)
            let open = onOpen
            hideCapsule()
            open?(id)
        }
    }

    /// Swipe up: collapse now, leave the announcement unseen (the Home dot
    /// is the host's business, driven by the watcher's unseen state).
    public func dismissBySwipeUp() {
        hideCapsule()
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        let translation = recognizer.translation(in: view)
        let velocity = recognizer.velocity(in: view)
        if translation.y < -24 || velocity.y < -300 {
            dismissBySwipeUp()
        }
    }

    private func restartHold() {
        hold?.cancel()
        hold = scheduler(holdFor) { [weak self] in
            MainActor.assumeIsolated { self?.hideCapsule() }
        }
    }
}
#endif
