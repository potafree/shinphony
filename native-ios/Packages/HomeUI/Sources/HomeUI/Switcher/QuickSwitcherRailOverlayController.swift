import AppCore
import Foundation

public struct QuickSwitcherRailConfiguration: Equatable, Sendable {
    public var topExclusion: CGFloat
    public var bottomExclusion: CGFloat
    public var trailingSafeInset: CGFloat
    public var sidebarVisible: Bool
    public var isDuoLaptop: Bool
    public var isPad: Bool
    public var isLandscape: Bool
    public var isTerminalVisible: Bool
    public var leadingExclusion: CGFloat

    public init(topExclusion: CGFloat = 0, bottomExclusion: CGFloat = 0,
                trailingSafeInset: CGFloat = 0,
                sidebarVisible: Bool = false, isDuoLaptop: Bool = false, isPad: Bool = false,
                isLandscape: Bool = false, isTerminalVisible: Bool = true, leadingExclusion: CGFloat = 0) {
        self.topExclusion = topExclusion
        self.bottomExclusion = bottomExclusion
        self.trailingSafeInset = trailingSafeInset
        self.sidebarVisible = sidebarVisible
        self.isDuoLaptop = isDuoLaptop
        self.isPad = isPad
        self.isLandscape = isLandscape
        self.isTerminalVisible = isTerminalVisible
        self.leadingExclusion = leadingExclusion
    }

    public var allowsAnchoredCard: Bool { !isDuoLaptop && isTerminalVisible }
}

public enum QuickSwitcherRailOrigin: Equatable, Sendable {
    case anchored
    case button(anchorRect: CGRect, scrub: Bool)

    public var isButton: Bool {
        if case .button = self { return true }
        return false
    }

    public var anchorRect: CGRect? {
        if case let .button(rect, _) = self { return rect }
        return nil
    }
}

public enum QuickSwitcherRailGeometry {
    public static func slotFrames(width: CGFloat, heights: [CGFloat]) -> [CGRect] {
        var y: CGFloat = 0
        return heights.map { height in
            defer { y += height + 8 }
            return CGRect(x: 0, y: y, width: width, height: height)
        }
    }
}

#if canImport(UIKit)
import ShinDesign
import ShinKit
import ShinL10n
import UIKit

/// A cached, caller-owned preview. The overlay has no terminal or capture dependency.
public struct QuickSwitcherRailPreview {
    public var image: UIImage
    public var capturedAt: Date
    public var isOffline: Bool

    public init(image: UIImage, capturedAt: Date, isOffline: Bool) {
        self.image = image
        self.capturedAt = capturedAt
        self.isOffline = isOffline
    }
}

@MainActor
public final class QuickSwitcherRailOverlayController: UIViewController {
    public static let scrubBoundaryHysteresis: CGFloat = 10
    public static let scrubHapticCooldown: TimeInterval = 0.040
    private static let scrollHorizontalBleed: CGFloat = 4
    private static let scrollVerticalBleed: CGFloat = 2

    public var onSelectSession: ((String) -> Void)?
    public var onSelectDestination: ((QuickSwitcherRailProjection.PrimarySlot) -> Void)?
    /// Atomic scrub-commit hook: host confirms route before the single commit `.light(0.85)` impact fires.
    public var onSelectScrubDestination: ((QuickSwitcherRailProjection.PrimarySlot, @escaping @MainActor (Bool) -> Void) -> Void)?
    public var onOpenAllSessions: (() -> Void)?
    public var onNewSession: (() -> Void)?
    public var onOverlayCoverChange: ((Bool) -> Void)?
    public var onPresentationSettled: (() -> Void)?
    public var onPresentationGenerationChanged: (() -> Void)?
    public var permitsPresentation: (() -> Bool)?
    public var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    public var configuration = QuickSwitcherRailConfiguration() {
        didSet {
            guard configuration != oldValue else { return }
            if scrubbing { cancel(animated: false) }
            if isSettling {
                if isPresented { settleOpen(animated: false, announce: false) } else { finishClosing() }
            }
            if !canReveal { cancel(animated: false) }
            viewIfLoaded?.setNeedsLayout()
        }
    }
    public private(set) var isPresented = false
    public private(set) var origin: QuickSwitcherRailOrigin = .anchored
    public let scrollView = UIScrollView()
    public private(set) var glassView: UIVisualEffectView
    public let scrim = UIControl()
    public private(set) var slotFrames: [String: CGRect] = [:]
    /// Frozen untransformed card hit frames in this controller's host view coordinates, clipped to the scroll viewport.
    public private(set) var hostSlotFrames: [String: CGRect] = [:]
    public private(set) var scrubHighlightedSlotID: String?
    public var isScrubbing: Bool { scrubbing }
    public private(set) var projection: QuickSwitcherRailProjection?
    public var presentationGeneration: Int { presentation }

    let foregroundStage = UIView()
    private let insetViewport = UIView()
    private let scrollContent = UIView()
    private let spine = UIView()
    private let header = UILabel()
    let allSessionsButton = UIButton(type: .system)
    let newSessionButton = UIButton(type: .system)
    private let currentCard: QuickSwitcherRailCard
    private let theme: ShinTheme
    private let glassEnvironment: ShinGlassEnvironment?
    private var cards: [QuickSwitcherRailCard] = []
    private var previews: [String: QuickSwitcherRailPreview] = [:]
    private var now = Date()
    private weak var focusReturn: UIView?
    private weak var activeFocusReturn: UIView?
    private weak var hostView: UIView?
    private var isSettling = false
    private var scrubbing = false
    private var scrubHasLeftCancelZone = false
    private var scrubCancelHapticFired = false
    private var lastScrubSelectionHapticTime: TimeInterval = -.infinity
    private var didScrollToBottomForButtonOpen = false
    private var presentation = 0 { didSet { onPresentationGenerationChanged?() } }
    private var animationGeneration = 0
    var reduceMotionOverrideForTesting: Bool?
    private var covered = false
    private var didAnnounceOpen = false
    private var coverOwner: ((Bool) -> Void)?
    private var frozenHeaderHeight: CGFloat?
    private var currentHeight: CGFloat?
    private var layoutSize = CGSize.zero
    private var layoutCategory: UIContentSizeCategory?
    private var progress: CGFloat = 1
    private var stopPowerObservation: (@Sendable () -> Void)?
    private var power = PowerStateSnapshot.nominal

    public var powerStateSource: (any PowerStateSource)? {
        didSet { observePower() }
    }

    public init(theme: ShinTheme, glassEnvironment: ShinGlassEnvironment? = nil) {
        self.theme = theme
        self.glassEnvironment = glassEnvironment
        glassView = ShinGlass.makeGlassView(theme: theme, radius: ShinRadius.cardContinuous,
                                            environment: glassEnvironment)
        currentCard = QuickSwitcherRailCard(theme: theme, current: true)
        super.init(nibName: nil, bundle: nil)
    }

    deinit { stopPowerObservation?() }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    public var isCovering: Bool { covered }

    public var canReveal: Bool {
        configuration.allowsAnchoredCard && projection?.current != nil
    }

    func cardForTesting(slotID: String) -> QuickSwitcherRailCard? {
        cards.first { $0.slot?.id == slotID }
    }

    public func applyLanguage() {
        allSessionsButton.setTitle(L10n.Home.railAllSessions, for: .normal)
        allSessionsButton.accessibilityLabel = L10n.Home.railAllSessions
        newSessionButton.setTitle(L10n.Home.railNew, for: .normal)
        newSessionButton.accessibilityLabel = L10n.Home.newSessionCommand
        if covered { refreshCards() }
    }

    /// Installs in the page overlay hierarchy. Geometry is expressed in the host view's coordinates.
    public func attach(to parent: UIViewController, host: UIView, accessibilityReturnView: UIView? = nil) {
        guard self.parent == nil else { return }
        focusReturn = accessibilityReturnView
        hostView = host
        parent.addChild(self)
        view.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: host.topAnchor),
            view.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: host.trailingAnchor)
        ])
        didMove(toParent: parent)
        observePower()
    }

    public func detach() {
        suspend()
        hostView = nil
        stopPowerObservation?()
        stopPowerObservation = nil
        willMove(toParent: nil)
        viewIfLoaded?.removeFromSuperview()
        removeFromParent()
        focusReturn = nil
        activeFocusReturn = nil
    }

    public func update(projection: QuickSwitcherRailProjection,
                       previews: [String: QuickSwitcherRailPreview] = [:], now: Date = Date()) {
        if covered, let previous = self.projection?.current,
           previous.id != projection.current?.id || previous.bindingGeneration != projection.current?.bindingGeneration {
            cancel(animated: false)
        }
        self.projection = projection
        self.previews = previews
        self.now = now
        guard canReveal else { cancel(animated: false); return }
        if covered {
            guard permitsPresentation?() != false else { cancel(animated: false); return }
            let wasTracking = scrubbing || cards.contains(where: \.isTracking)
            refreshCards()
            if let highlighted = scrubHighlightedSlotID,
               cards.first(where: { $0.slot?.id == highlighted && $0.available }) == nil {
                applyScrubHighlight(nil)
            }
            if !cards.contains(where: { $0.available }) {
                cards.forEach { $0.removeFromSuperview() }
                cards.removeAll()
                frozenHeaderHeight = nil
                if !wasTracking && !projection.switchableSlots.isEmpty && !isSettling &&
                    !scrollView.isDragging && !scrollView.isDecelerating {
                    prepareCards()
                }
            }
        }
    }

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isHidden = true
        view.accessibilityViewIsModal = true
        scrim.backgroundColor = UIColor.black.withAlphaComponent(0.14)
        scrim.isAccessibilityElement = false
        scrim.addAction(UIAction { [weak self] _ in self?.cancel() }, for: .touchUpInside)
        view.addSubview(scrim)
        // Preserve the frame-based glass layout and centered anchorPoint (#1007).
        glassView.translatesAutoresizingMaskIntoConstraints = true
        glassView.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        glassView.layer.shadowOpacity = 0
        view.addSubview(glassView)
        glassView.contentView.addSubview(insetViewport)
        insetViewport.clipsToBounds = true
        insetViewport.addSubview(foregroundStage)
        spine.backgroundColor = theme.hairline.uiColor
        spine.isAccessibilityElement = false
        spine.isUserInteractionEnabled = false
        foregroundStage.addSubview(spine)
        foregroundStage.addSubview(currentCard)
        currentCard.addAction(UIAction { [weak self] _ in self?.cancel() }, for: .touchUpInside)
        header.textColor = theme.textSecondary.uiColor
        header.isAccessibilityElement = true
        header.accessibilityTraits = .header
        foregroundStage.addSubview(header)
        configureUtility(allSessionsButton, title: L10n.Home.railAllSessions, label: L10n.Home.railAllSessions)
        configureUtility(newSessionButton, title: L10n.Home.railNew, label: L10n.Home.newSessionCommand)
        allSessionsButton.addAction(UIAction { [weak self] _ in self?.consumeUtility(self?.onOpenAllSessions) }, for: .touchUpInside)
        newSessionButton.addAction(UIAction { [weak self] _ in self?.consumeUtility(self?.onNewSession) }, for: .touchUpInside)
        foregroundStage.addSubview(scrollView)
        scrollView.clipsToBounds = true
        scrollView.addSubview(scrollContent)
        NotificationCenter.default.addObserver(self, selector: #selector(accessibilityChanged),
            name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(accessibilityChanged),
            name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.motionPolicyChanged()
            self.view.setNeedsLayout()
        }
    }

    private func configureUtility(_ button: UIButton, title: String, label: String) {
        button.setTitle(title, for: .normal)
        button.setTitleColor(theme.text.uiColor, for: .normal)
        button.backgroundColor = theme.surfaceRaised.uiColor
        ShinGlass.applyContinuousCorners(to: button, radius: ShinRadius.card)
        button.layer.borderColor = theme.hairline.uiColor.cgColor
        button.layer.borderWidth = 0.5
        button.titleLabel?.numberOfLines = 0
        button.titleLabel?.textAlignment = .center
        button.accessibilityLabel = label
        foregroundStage.addSubview(button)
    }

    private var rtl: Bool {
        (hostView ?? viewIfLoaded)?.effectiveUserInterfaceLayoutDirection == .rightToLeft
    }

    private var reduceMotion: Bool { reduceMotionOverrideForTesting ?? UIAccessibility.isReduceMotionEnabled }

    private var perspective: Bool {
        QuickSwitcherRailMotion.allowsPerspective(reduceMotion: reduceMotion,
            reduceTransparency: glassEnvironment?.reduceTransparency == true || UIAccessibility.isReduceTransparencyEnabled,
            accessible: traitCollection.preferredContentSizeCategory.isAccessibilityCategory,
            constrained: power.isPowerConstrained)
    }

    private func observePower() {
        stopPowerObservation?()
        stopPowerObservation = nil
        guard let source = powerStateSource else { return }
        power = source.current
        stopPowerObservation = source.observe { [weak self] snapshot in
            Task { @MainActor in
                guard let self else { return }
                self.power = snapshot
                self.motionPolicyChanged()
            }
        }
    }

    @objc private func accessibilityChanged() {
        if UIAccessibility.isReduceTransparencyEnabled && !ShinGlass.isOpaqueFallback(glassView) ||
            !UIAccessibility.isReduceTransparencyEnabled && ShinGlass.isOpaqueFallback(glassView) &&
            ShinGlassEnvironment.current.usesGlass && glassEnvironment == nil {
            replaceGlassForAccessibility()
        }
        motionPolicyChanged()
    }

    private func replaceGlassForAccessibility() {
        let replacement = ShinGlass.makeGlassView(theme: theme, radius: ShinRadius.cardContinuous,
                                                  environment: glassEnvironment ?? .current)
        replacement.translatesAutoresizingMaskIntoConstraints = true
        replacement.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        replacement.layer.shadowOpacity = 0
        replacement.bounds = glassView.bounds
        replacement.center = glassView.center
        replacement.contentView.addSubview(insetViewport)
        glassView.removeFromSuperview()
        view.addSubview(replacement)
        glassView = replacement
        refreshScrubFocusAppearance()
        view.setNeedsLayout()
    }

    private func motionPolicyChanged() {
        refreshScrubFocusAppearance()
        if reduceMotion {
            if !isPresented && covered { cancel(animated: false) }
            else if isPresented { settleOpen(animated: false, announce: false) }
        } else if !perspective {
            foregroundStage.layer.removeAllAnimations()
            foregroundStage.layer.transform = CATransform3DIdentity
        }
    }

    private func refreshScrubFocusAppearance() {
        for card in cards {
            let focused = (card.slot?.id == scrubHighlightedSlotID) && card.available
            card.setScrubFocused(focused, liftEnabled: perspective)
        }
    }

    override public func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        scrim.frame = view.bounds
        let category = traitCollection.preferredContentSizeCategory
        let accessible = category.isAccessibilityCategory
        let safeInset = max(0, configuration.trailingSafeInset)
        let leadingInset = max(0, configuration.leadingExclusion)
        let width = max(0, min(view.bounds.width - 32 - safeInset - leadingInset,
                               accessible ? 344 : configuration.isPad ? 312 : 284))
        let top = configuration.topExclusion + 8
        let availableHeight = max(0, view.bounds.height - top - configuration.bottomExclusion - 8)
        let inset: CGFloat = 4
        let bleedX = Self.scrollHorizontalBleed
        let bleedY = Self.scrollVerticalBleed
        let contentWidth = max(0, width - 16 - 2 * inset)
        let rowHeight = QuickSwitcherRailLayout.rowHeight(height: availableHeight, accessible: accessible,
                                                         landscape: configuration.isLandscape)
        let previewSize = QuickSwitcherRailLayout.previewSize(width: contentWidth, height: availableHeight,
                                                             accessible: accessible, landscape: configuration.isLandscape)
        if layoutSize != CGSize(width: width, height: availableHeight) || layoutCategory != category {
            layoutSize = CGSize(width: width, height: availableHeight)
            layoutCategory = category
            frozenHeaderHeight = nil
            currentHeight = nil
            for card in cards { card.frozenHeight = nil }
        }
        currentCard.setCategory(category)
        currentCard.layoutRTL = rtl
        let currentMeasured = currentCard.measuredHeight(width: contentWidth, minimum: availableHeight < 300 ? 48 : 56)
        let pinnedHeight = currentHeight ?? currentMeasured
        if contentWidth > 0 { currentHeight = pinnedHeight }
        header.font = ShinTypography.font(for: .subheadline, category: category)
        header.numberOfLines = accessible || cards.isEmpty ? 0 : 2
        header.lineBreakMode = accessible || cards.isEmpty ? .byWordWrapping : .byTruncatingTail
        header.textAlignment = rtl ? .right : .left
        for button in [allSessionsButton, newSessionButton] {
            button.titleLabel?.font = ShinTypography.font(for: .caption, category: category)
        }
        let allWidth = max(44, ceil(allSessionsButton.intrinsicContentSize.width) + 12)
        let newWidth = max(44, ceil(newSessionButton.intrinsicContentSize.width) + 12)
        let sideBySide = allWidth + newWidth + 16 < contentWidth
        let inline = sideBySide && !accessible && !cards.isEmpty && contentWidth - allWidth - newWidth - 16 >= 80
        let headerWidth = inline ? contentWidth - allWidth - newWidth - 16 : contentWidth
        let labelHeight = max(20, ceil(header.sizeThatFits(
            CGSize(width: headerWidth, height: .greatestFiniteMagnitude)).height))
        let buttonWidth = sideBySide ? allWidth : contentWidth
        func measuredButtonHeight(_ button: UIButton, width: CGFloat) -> CGFloat {
            max(44, ceil(button.titleLabel?.sizeThatFits(CGSize(width: max(1, width - 12),
                height: .greatestFiniteMagnitude)).height ?? 0) + 12)
        }
        let allHeight = measuredButtonHeight(allSessionsButton, width: buttonWidth)
        let newHeight = measuredButtonHeight(newSessionButton, width: sideBySide ? newWidth : contentWidth)
        let utilityHeight = sideBySide ? max(allHeight, newHeight) : allHeight + 8 + newHeight
        let measuredHeader = inline ? max(labelHeight, utilityHeight) : labelHeight + 8 + utilityHeight
        let sectionHeight = cards.isEmpty ? measuredHeader : (frozenHeaderHeight ?? measuredHeader)
        if contentWidth > 0 && !cards.isEmpty { frozenHeaderHeight = sectionHeight }
        let chrome = inset + pinnedHeight + 8 + sectionHeight + 8

        // Pre-measure cards so button-anchored panels hug their content height bottom-aligned above KeyBar.
        var measuredCardHeights: [CGFloat] = []
        measuredCardHeights.reserveCapacity(cards.count)
        for card in cards {
            card.setCategory(category)
            card.layoutRTL = rtl
            card.previewSize = previewSize
            let h = card.frozenHeight ?? card.measuredHeight(width: contentWidth, minimum: rowHeight)
            card.frozenHeight = h
            measuredCardHeights.append(h)
        }
        let cardsTotalHeight: CGFloat = measuredCardHeights.isEmpty
            ? 0
            : measuredCardHeights.reduce(0, +) + CGFloat(max(0, measuredCardHeights.count - 1)) * 8

        let height: CGFloat
        let panelTop: CGFloat
        let x: CGFloat
        if origin.isButton {
            let fittingHeight = chrome + (cards.isEmpty ? 0 : cardsTotalHeight + bleedY * 2 + inset) + 16
            height = min(availableHeight, fittingHeight)
            panelTop = top + availableHeight - height
            let minX = 16 + (rtl ? safeInset : leadingInset)
            let maxX = max(minX, view.bounds.width - width - 16 - (rtl ? leadingInset : safeInset))
            if let anchor = origin.anchorRect {
                let desiredX = rtl ? anchor.minX - 12 : anchor.maxX - width + 12
                x = max(minX, min(desiredX, maxX))
            } else {
                x = rtl ? minX : maxX
            }
        } else {
            height = cards.isEmpty ? min(availableHeight, chrome + 16) : availableHeight
            panelTop = cards.isEmpty ? top + availableHeight - height : top
            x = rtl ? 16 + safeInset : view.bounds.width - width - 16 - safeInset
        }

        // Preserve #1007: centered anchorPoint and bounds/center layout only.
        glassView.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        glassView.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        glassView.center = CGPoint(x: x + width / 2, y: panelTop + height / 2)
        insetViewport.frame = CGRect(x: 8, y: 8, width: max(0, width - 16), height: max(0, height - 16))
        foregroundStage.bounds = CGRect(origin: .zero, size: insetViewport.bounds.size)
        foregroundStage.semanticContentAttribute = rtl ? .forceRightToLeft : .forceLeftToRight
        foregroundStage.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        foregroundStage.layer.position = CGPoint(x: insetViewport.bounds.midX, y: insetViewport.bounds.midY)
        let size = foregroundStage.bounds.size
        let firstRowHeight = measuredCardHeights.first ?? 0
        let allScroll = cards.isEmpty ? size.height < chrome : size.height - chrome - inset < (accessible ? firstRowHeight : 44)
        let chromeParent = allScroll ? scrollContent : foregroundStage
        let chromeX = allScroll ? bleedX : inset
        for child in [currentCard, header, allSessionsButton, newSessionButton] where child.superview !== chromeParent {
            chromeParent.addSubview(child)
        }
        currentCard.isHidden = projection?.current == nil
        currentCard.frame = CGRect(x: chromeX, y: inset, width: contentWidth, height: pinnedHeight)
        let headerY = currentCard.frame.maxY + 8
        func framed(_ leading: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
            CGRect(x: chromeX + (rtl ? contentWidth - leading - width : leading), y: y, width: width, height: height)
        }
        header.frame = framed(0, headerY, headerWidth, min(labelHeight, sectionHeight))
        let buttonY = inline ? headerY : headerY + labelHeight + 8
        let allX = inline ? headerWidth + 8 : 0
        allSessionsButton.frame = framed(allX, buttonY, buttonWidth, allHeight)
        newSessionButton.frame = framed(sideBySide ? allX + buttonWidth + 8 : 0,
            sideBySide ? buttonY : buttonY + allHeight + 8, sideBySide ? newWidth : contentWidth, newHeight)
        let listTop = allScroll ? 0 : chrome
        // 4 pt horizontal bleed inside foregroundStage so 1.025x + 4 deg inner-surface lift never clips card corners.
        scrollView.frame = CGRect(x: inset - bleedX, y: listTop, width: contentWidth + bleedX * 2, height: max(0, size.height - listTop - inset))
        var y = (allScroll ? chrome : 0) + (cards.isEmpty ? 0 : bleedY)
        slotFrames = [:]
        for (index, card) in cards.enumerated() {
            let cardHeight = measuredCardHeights[index]
            // Card frame stays untransformed (inner `surfaceView` owns focus lift).
            card.frame = CGRect(x: bleedX, y: y, width: contentWidth, height: cardHeight)
            if card.available, let slot = card.slot { slotFrames[slot.id] = card.frame }
            y += cardHeight + 8
        }
        let contentHeight = max(0, allScroll && cards.isEmpty ? chrome : (cards.isEmpty ? 0 : y - 8 + bleedY))
        scrollContent.frame = CGRect(x: 0, y: 0, width: contentWidth + bleedX * 2, height: contentHeight)
        scrollView.contentSize = scrollContent.frame.size
        scrollView.isHidden = cards.isEmpty && !allScroll

        // On button-anchored long lists, start scrolled to bottom synchronously so Previous sits right above thumb.
        if origin.isButton && !didScrollToBottomForButtonOpen && scrollContent.frame.height > scrollView.bounds.height {
            didScrollToBottomForButtonOpen = true
            scrollView.contentOffset = CGPoint(x: 0, y: max(0, scrollContent.frame.height - scrollView.bounds.height))
        }

        if !scrubbing {
            freezeHostSlotFrames()
        }

        if allScroll {
            foregroundStage.accessibilityElements = [scrollView]
            scrollContent.accessibilityElements = [currentCard, header, allSessionsButton, newSessionButton] + cards
        } else {
            foregroundStage.accessibilityElements = [currentCard, header, allSessionsButton, newSessionButton, scrollView]
            scrollContent.accessibilityElements = cards
        }
        spine.isHidden = origin.isButton
        spine.frame = CGRect(x: rtl ? 0 : size.width - 0.5, y: 8, width: 0.5, height: max(0, size.height - 16))
        if !isSettling, covered { applyProgress(progress) }
    }

    /// Computes and freezes untransformed card rectangles in `self.view` host coordinates, clipped to `scrollView`'s
    /// visible viewport, before any opening spring transform is applied.
    private func freezeHostSlotFrames() {
        let savedGlassTransform = glassView.transform
        let savedStageTransform = foregroundStage.layer.transform
        glassView.transform = .identity
        foregroundStage.layer.transform = CATransform3DIdentity
        defer {
            glassView.transform = savedGlassTransform
            foregroundStage.layer.transform = savedStageTransform
        }
        let viewportInHost = scrollView.convert(scrollView.bounds, to: view)
        var frozen: [String: CGRect] = [:]
        for card in cards where card.available {
            guard let slot = card.slot else { continue }
            let rectInHost = card.convert(card.bounds, to: view)
            let visible = rectInHost.intersection(viewportInHost)
            if !visible.isNull && visible.height >= 12 && visible.width >= 12 {
                frozen[slot.id] = visible
            }
        }
        hostSlotFrames = frozen
    }

    private func refreshCards() {
        guard let projection else { return }
        let destinations = projection.switchableSlots
        let category = traitCollection.preferredContentSizeCategory
        currentCard.setCategory(category)
        if let current = projection.current {
            currentCard.update(current, preview: nil, now: now, parent: projection.currentLeafContext?.parentTitle)
        }
        let byID = Dictionary(uniqueKeysWithValues: destinations.map { ($0.id, $0) })
        for card in cards {
            if card.available, let slot = card.slot, let latest = byID[slot.id], latest.bindingGeneration == slot.bindingGeneration {
                card.update(latest, preview: previews[latest.id], now: now)
            } else {
                card.invalidate()
            }
        }
        let count = cards.filter(\.available).count
        header.text = count == 0 ? L10n.Home.railEmptyOther : L10n.Home.railSwitchTo(count) + (projection.urgentOffRailCount > 0
            ? " · " + L10n.Home.needsYouState + " " + String(projection.urgentOffRailCount) : "")
        updateCardActivation()
        view.setNeedsLayout()
    }

    private func prepareCards() {
        cards.forEach { $0.removeFromSuperview() }
        let ordered = QuickSwitcherRailLayout.orderedSlots(
            from: projection?.switchableSlots ?? [],
            bottomNearestPrevious: origin.isButton)
        cards = ordered.map { slot in
            let card = QuickSwitcherRailCard(theme: theme, current: false)
            card.update(slot, preview: previews[slot.id], now: now)
            card.addAction(UIAction { [weak self, weak card] _ in
                if let slot = card?.slot { self?.select(slot) }
            }, for: .touchUpInside)
            scrollContent.addSubview(card)
            return card
        }
        frozenHeaderHeight = nil
        currentHeight = nil
        didScrollToBottomForButtonOpen = false
        scrollView.contentOffset = .zero
        refreshCards()
    }

    private func updateCardActivation() {
        let interactive = isPresented && !isSettling && !scrubbing
        currentCard.isEnabled = interactive
        allSessionsButton.isEnabled = interactive && onOpenAllSessions != nil
        newSessionButton.isEnabled = interactive && onNewSession != nil
        cards.forEach { $0.isEnabled = interactive && $0.available }
    }

    private func beginPresentation(origin: QuickSwitcherRailOrigin, returnView: UIView? = nil) {
        loadViewIfNeeded()
        self.origin = origin
        activeFocusReturn = returnView ?? focusReturn
        presentation += 1
        covered = true
        didAnnounceOpen = false
        coverOwner = onOverlayCoverChange
        view.isHidden = false
        view.alpha = 1
        glassView.alpha = 1
        glassView.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        view.superview?.bringSubviewToFront(view)
        prepareCards()
        // Complete final layout synchronously and freeze hostSlotFrames before any opening animation starts.
        view.setNeedsLayout()
        view.layoutIfNeeded()
        freezeHostSlotFrames()
        coverOwner?(true)
    }

    /// Anchored reveal (VoiceOver custom action, demo scenes, and programmatic presentation).
    public func reveal(animated: Bool = true) {
        guard canReveal, permitsPresentation?() != false else { cancel(animated: false); return }
        guard !isPresented else { return }
        if covered { finishClosing() }
        beginPresentation(origin: .anchored)
        applyProgress(0)
        isPresented = true
        settleOpen(animated: animated)
    }

    /// S1+ Button Tap reveal: bottom-anchored pivot spring morph + bottom-nearest Previous + `.light(0.70)` impact.
    public func reveal(from anchorRect: CGRect, accessibilityReturnView: UIView? = nil, animated: Bool = true) {
        guard canReveal, permitsPresentation?() != false else { cancel(animated: false); return }
        if isPresented {
            cancel(animated: false)
        } else if covered {
            finishClosing()
        }
        ShinHaptics.impact(.light, intensity: 0.70)
        beginPresentation(origin: .button(anchorRect: anchorRect, scrub: false), returnView: accessibilityReturnView)
        applyProgress(0)
        scrubbing = false
        isPresented = true
        settleOpen(animated: animated)
    }

    // MARK: - S1+ Dual-Trigger Scrub

    public func beginScrub(
        from anchorRect: CGRect,
        at point: CGPoint,
        accessibilityReturnView: UIView? = nil,
        animated: Bool = true
    ) {
        guard canReveal, permitsPresentation?() != false else { cancel(animated: false); return }
        if covered { finishClosing() }
        ShinHaptics.impact(.rigid, intensity: 0.65)
        beginPresentation(origin: .button(anchorRect: anchorRect, scrub: true), returnView: accessibilityReturnView)
        scrubbing = true
        scrubHighlightedSlotID = nil
        scrubHasLeftCancelZone = false
        scrubCancelHapticFired = false
        lastScrubSelectionHapticTime = -.infinity
        applyProgress(0)
        isPresented = true
        settleOpen(animated: animated, announce: false)
        // Do NOT auto-select Previous while finger is still inside the 44pt anchor button!
        if point.y < anchorRect.minY {
            updateScrub(at: point, timestamp: clock())
        }
    }

    public func updateScrub(at point: CGPoint, timestamp: TimeInterval? = nil) {
        guard scrubbing, covered else { return }
        guard permitsPresentation?() != false else {
            cancelScrub(animated: false)
            return
        }
        guard let anchorRect = origin.anchorRect else { return }
        let now = timestamp ?? clock()

        let corridorMinX = min(glassView.center.x - glassView.bounds.width / 2 - 44, anchorRect.minX - 24)
        let corridorMaxX = max(glassView.center.x + glassView.bounds.width / 2 + 44, anchorRect.maxX + 24)
        let inCancelZone = point.y >= anchorRect.minY || point.x < corridorMinX || point.x > corridorMaxX

        if inCancelZone {
            applyScrubHighlight(nil)
            if scrubHasLeftCancelZone && !scrubCancelHapticFired {
                scrubCancelHapticFired = true
                ShinHaptics.impact(.soft, intensity: 0.40)
            }
            return
        }

        scrubHasLeftCancelZone = true
        scrubCancelHapticFired = false

        // Only consider available cards within frozen untransformed hostSlotFrames.
        let availableFrames = hostSlotFrames.filter { id, _ in
            cards.contains { $0.slot?.id == id && $0.available }
        }
        let directHit = availableFrames.first { _, rect in rect.contains(point) }?.key

        let nextID: String?
        if let currentID = scrubHighlightedSlotID, let currentRect = availableFrames[currentID] {
            if directHit == currentID {
                nextID = currentID
            } else if let candidateID = directHit, let candidateRect = availableFrames[candidateID] {
                let movedPastUp = candidateRect.maxY <= currentRect.minY && point.y <= currentRect.minY - Self.scrubBoundaryHysteresis
                let movedPastDown = candidateRect.minY >= currentRect.maxY && point.y >= currentRect.maxY + Self.scrubBoundaryHysteresis
                let movedHoriz = candidateRect.maxY > currentRect.minY && candidateRect.minY < currentRect.maxY
                nextID = (movedPastUp || movedPastDown || movedHoriz) ? candidateID : currentID
            } else {
                // In gap or outside cards: retain current within 10 pt hysteresis band, clear when well outside.
                let expanded = currentRect.insetBy(dx: 0, dy: -Self.scrubBoundaryHysteresis)
                let stillInListBand = point.y >= (availableFrames.values.map(\.minY).min() ?? currentRect.minY) - Self.scrubBoundaryHysteresis
                nextID = (expanded.contains(CGPoint(x: currentRect.midX, y: point.y)) && stillInListBand) ? currentID : nil
            }
        } else {
            nextID = directHit
        }

        if nextID != scrubHighlightedSlotID {
            applyScrubHighlight(nextID)
            if nextID != nil, now - lastScrubSelectionHapticTime >= Self.scrubHapticCooldown {
                lastScrubSelectionHapticTime = now
                ShinHaptics.selection()
            }
        }
    }

    public func endScrub(at point: CGPoint, timestamp: TimeInterval? = nil) {
        guard scrubbing, covered else { return }
        updateScrub(at: point, timestamp: timestamp)
        let chosenID = scrubHighlightedSlotID
        let leftCancel = scrubHasLeftCancelZone
        let inCancelNow = origin.anchorRect.map { point.y >= $0.minY } ?? false
        scrubbing = false

        // Empty 1-session card: releasing hold/scrub settles into interactive tap mode (never triggers + New).
        if cards.isEmpty {
            applyScrubHighlight(nil)
            if leftCancel && inCancelNow {
                cancel(animated: true)
            } else {
                settleOpen(animated: true, announce: true)
            }
            return
        }

        if let chosenID,
           let card = cards.first(where: { $0.slot?.id == chosenID && $0.available }),
           let slot = card.slot,
           permitsPresentation?() != false,
           projection?.switchableSlots.contains(where: { $0.id == slot.id && $0.bindingGeneration == slot.bindingGeneration }) == true {
            applyScrubHighlight(nil)
            cancel(animated: false)
            if let onSelectScrubDestination {
                onSelectScrubDestination(slot) { confirmed in
                    if confirmed {
                        ShinHaptics.impact(.light, intensity: 0.85)
                    }
                }
            } else {
                ShinHaptics.impact(.light, intensity: 0.85)
                if let onSelectDestination { onSelectDestination(slot) }
                else { onSelectSession?(slot.id) }
            }
        } else {
            applyScrubHighlight(nil)
            cancel(animated: true)
        }
    }

    public func cancelScrub(animated: Bool = false) {
        guard scrubbing || covered else { return }
        scrubbing = false
        applyScrubHighlight(nil)
        cancel(animated: animated)
    }

    private func applyScrubHighlight(_ slotID: String?) {
        scrubHighlightedSlotID = slotID
        refreshScrubFocusAppearance()
    }

    private func settleOpen(animated: Bool, announce: Bool = true) {
        isSettling = true
        updateCardActivation()
        let generation = presentation
        animate(to: 1, animated: animated, isButtonSpring: origin.isButton) { [weak self] in
            guard let self, self.presentation == generation, self.isPresented else { return }
            guard self.permitsPresentation?() != false else { self.cancel(animated: false); return }
            self.resetTransforms()
            self.isSettling = false
            self.updateCardActivation()
            if announce && !self.scrubbing {
                self.didAnnounceOpen = true
                self.onPresentationSettled?()
                UIAccessibility.post(notification: .screenChanged, argument: self.currentCard)
            }
        }
    }

    public func suspend() {
        presentation += 1
        scrubbing = false
        scrubHighlightedSlotID = nil
        cancel(animated: false)
    }

    public func cancel(animated: Bool = true) {
        guard covered else { return }
        isPresented = false
        scrubbing = false
        applyScrubHighlight(nil)
        isSettling = true
        updateCardActivation()
        let generation = presentation
        animate(to: 0, animated: animated, isButtonSpring: false) { [weak self] in
            guard let self, self.presentation == generation, !self.isPresented else { return }
            self.finishClosing()
        }
    }

    private func finishClosing() {
        guard covered else { return }
        presentation += 1
        covered = false
        isPresented = false
        isSettling = false
        scrubbing = false
        scrubHighlightedSlotID = nil
        scrubHasLeftCancelZone = false
        scrubCancelHapticFired = false
        view.isHidden = true
        resetTransforms()
        let callback = coverOwner
        coverOwner = nil
        callback?(false)
        if didAnnounceOpen { UIAccessibility.post(notification: .screenChanged, argument: activeFocusReturn ?? focusReturn) }
        didAnnounceOpen = false
    }

    private func animate(to target: CGFloat, animated: Bool, isButtonSpring: Bool, completion: @escaping () -> Void) {
        animationGeneration += 1
        let generation = animationGeneration
        if !animated || reduceMotion {
            applyProgress(target)
            completion()
            return
        }
        if isButtonSpring && target == 1 {
            UIView.animate(
                withDuration: 0.24,
                delay: 0,
                usingSpringWithDamping: 0.94,
                initialSpringVelocity: 0,
                options: [.beginFromCurrentState, .allowUserInteraction]
            ) {
                self.applyProgress(target)
            } completion: { [weak self] _ in
                if self?.animationGeneration == generation { completion() }
            }
        } else {
            UIView.animate(withDuration: 0.16, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
                self.applyProgress(target)
            } completion: { [weak self] _ in
                if self?.animationGeneration == generation { completion() }
            }
        }
    }

    func applyProgress(_ value: CGFloat) {
        progress = value
        glassView.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        view.alpha = 1
        glassView.alpha = 1
        if let anchorRect = origin.anchorRect {
            let anchorCenter = CGPoint(x: anchorRect.midX, y: anchorRect.midY)
            glassView.transform = QuickSwitcherRailMotion.buttonPivotTransform(
                progress: value,
                glassCenter: glassView.center,
                anchorCenter: anchorCenter,
                reduceMotion: reduceMotion)
            foregroundStage.layer.transform = CATransform3DIdentity
        } else {
            let travel = reduceMotion ? 0 : (1 - value) * glassView.bounds.width
            glassView.transform = CGAffineTransform(translationX: rtl ? -travel : travel, y: 0)
            foregroundStage.layer.transform = CATransform3DIdentity
        }
        scrim.alpha = value
    }

    private func resetTransforms() {
        glassView.layer.removeAllAnimations()
        foregroundStage.layer.removeAllAnimations()
        scrim.layer.removeAllAnimations()
        glassView.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        glassView.transform = .identity
        foregroundStage.layer.transform = CATransform3DIdentity
        view.alpha = 1
        glassView.alpha = 1
        progress = covered ? 1 : 0
        scrim.alpha = covered ? 1 : 0
        if !scrubbing {
            refreshScrubFocusAppearance()
        }
    }

    private func select(_ slot: QuickSwitcherRailProjection.PrimarySlot) {
        guard permitsPresentation?() != false else { cancel(animated: false); return }
        guard isPresented, !isSettling, !scrubbing,
              projection?.switchableSlots.contains(where: { $0.id == slot.id && $0.bindingGeneration == slot.bindingGeneration }) == true
        else { return }
        cancel(animated: false)
        if let onSelectDestination { onSelectDestination(slot) }
        else { onSelectSession?(slot.id) }
    }

    private func consumeUtility(_ callback: (() -> Void)?) {
        guard let callback, isPresented, !isSettling, !scrubbing else { return }
        guard permitsPresentation?() != false else { cancel(animated: false); return }
        cancel(animated: false)
        callback()
    }

    public func accessibilityAction() -> UIAccessibilityCustomAction {
        UIAccessibilityCustomAction(name: L10n.Terminal.quickSwitch) { [weak self] _ in
            guard let self, self.canReveal else { return false }
            self.reveal()
            return self.isPresented
        }
    }

    override public var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escapeKey))]
    }

    @objc private func escapeKey() { cancel() }

    override public func accessibilityPerformEscape() -> Bool {
        guard covered else { return false }
        cancel()
        return true
    }
}

#endif
