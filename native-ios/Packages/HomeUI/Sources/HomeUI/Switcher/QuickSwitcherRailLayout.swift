import AppCore
import Foundation

public enum QuickSwitcherRailLayout {
    public static func rowHeight(height: CGFloat, accessible: Bool, landscape: Bool) -> CGFloat {
        if accessible { return 68 }
        if landscape && height < 300 { return 48 }
        return height < 420 ? 60 : 68
    }

    public static func previewSize(width: CGFloat, height: CGFloat, accessible: Bool, landscape: Bool) -> CGSize {
        guard !accessible, width >= 212, !(landscape && height < 300) else { return .zero }
        return height < 420 ? CGSize(width: 64, height: 40) : CGSize(width: 80, height: 50)
    }

    public static func crop(image: CGSize, viewport: CGSize) -> CGRect {
        guard image.width > 0, image.height > 0, viewport.width > 0, viewport.height > 0 else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        let a = image.width / image.height
        let b = viewport.width / viewport.height
        guard a.isFinite, b.isFinite, a > 0, b > 0 else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        if a > b { return CGRect(x: 0, y: 0, width: b / a, height: 1) }
        return CGRect(x: 0, y: 1 - a / b, width: 1, height: a / b)
    }

    /// Unified D4 ordering:
    /// - Default (`bottomNearestPrevious == false`): keeps existing pin-first top-down order.
    /// - KeyBar button (`bottomNearestPrevious == true`, shared by BOTH Tap and Hold-Scrub): places the active
    ///   `Previous` session (or first switchable primary without faking `isPrevious`) at the bottom nearest the thumb.
    public static func orderedSlots(
        from slots: [QuickSwitcherRailProjection.PrimarySlot],
        bottomNearestPrevious: Bool
    ) -> [QuickSwitcherRailProjection.PrimarySlot] {
        var seen = Set<String>()
        let unique = slots.filter { seen.insert($0.id).inserted }
        guard bottomNearestPrevious, unique.count > 1 else { return unique }
        let targetIndex = unique.firstIndex(where: \.isPrevious) ?? 0
        var reordered = unique
        let bottomSlot = reordered.remove(at: targetIndex)
        reordered.append(bottomSlot)
        return reordered
    }
}

#if canImport(UIKit)
import ShinDesign
import ShinL10n
import UIKit

@MainActor
final class QuickSwitcherRailCard: UIButton {
    let surfaceView = UIView()
    private let theme: ShinTheme
    private let current: Bool
    private let titleLabelView = UILabel()
    private let meta = UILabel()
    private let statusDot = UIView()
    private let thumbnail = UIView()
    private let thumbnailLayer = CALayer()
    private var category = UIContentSizeCategory.large
    private var appliedCategory: UIContentSizeCategory?
    private(set) var slot: QuickSwitcherRailProjection.PrimarySlot?
    private(set) var available = true
    private(set) var isScrubFocused = false
    var frozenHeight: CGFloat?
    var previewSize = CGSize.zero { didSet { if previewSize != oldValue { setNeedsLayout() } } }
    private var image: UIImage?
    var layoutRTL = false
    private var statusText = ""
    private var parentTitle: String?
    private var helperCount = 0
    private var ageText: String?
    private var fullAgeText: String?

    init(theme: ShinTheme, current: Bool) {
        self.theme = theme
        self.current = current
        super.init(frame: .zero)
        backgroundColor = .clear
        clipsToBounds = false
        layer.shadowOpacity = 0

        surfaceView.isUserInteractionEnabled = false
        surfaceView.isAccessibilityElement = false
        surfaceView.backgroundColor = (current ? theme.raised : theme.surfaceRaised).uiColor
        ShinGlass.applyContinuousCorners(to: surfaceView, radius: ShinRadius.card)
        surfaceView.layer.borderColor = theme.hairline.uiColor.cgColor
        surfaceView.layer.borderWidth = current ? 0 : 0.5
        surfaceView.layer.shadowOpacity = 0
        addSubview(surfaceView)

        for child in [titleLabelView, meta, statusDot, thumbnail] {
            child.isUserInteractionEnabled = false
            child.isAccessibilityElement = false
            surfaceView.addSubview(child)
        }
        titleLabelView.textColor = theme.text.uiColor
        meta.textColor = theme.textSecondary.uiColor
        ShinGlass.applyContinuousCorners(to: thumbnail, radius: 8)
        thumbnail.accessibilityIdentifier = "quick-switch.preview"
        thumbnail.layer.borderWidth = 0.5
        thumbnail.layer.borderColor = theme.hairline.uiColor.cgColor
        thumbnailLayer.contentsGravity = .resize
        thumbnail.layer.addSublayer(thumbnailLayer)
        isAccessibilityElement = true
        setCategory(category)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func setCategory(_ value: UIContentSizeCategory) {
        guard appliedCategory != value else { return }
        appliedCategory = value
        category = value
        titleLabelView.font = ShinTypography.font(for: .headline, category: value)
        meta.font = ShinTypography.font(for: .caption, category: value)
        for label in [titleLabelView, meta] {
            label.numberOfLines = value.isAccessibilityCategory ? 0 : 1
            label.lineBreakMode = value.isAccessibilityCategory ? .byWordWrapping : .byTruncatingTail
        }
        rebuildMetadata()
    }

    /// Applies scrub focus highlight and restrained inner-surface 3D lift (leaving outer hit frame 100% invariant).
    func setScrubFocused(_ focused: Bool, liftEnabled: Bool) {
        isScrubFocused = focused
        if current { return }
        surfaceView.backgroundColor = (focused ? theme.selectedSurface : theme.surfaceRaised).uiColor
        surfaceView.layer.borderColor = (focused ? theme.accent : theme.hairline).uiColor.cgColor
        surfaceView.layer.borderWidth = focused ? 1.5 : 0.5
        surfaceView.layer.shadowOpacity = 0
        surfaceView.layer.transform = QuickSwitcherRailMotion.focusLift(focused: focused, enabled: liftEnabled)
    }

    func update(_ slot: QuickSwitcherRailProjection.PrimarySlot, preview: QuickSwitcherRailPreview?,
                now: Date, parent: String? = nil) {
        self.slot = slot
        available = true
        alpha = 1
        titleLabelView.text = slot.title
        let status: String
        let color: UIColor
        if slot.failure == .targetGone {
            status = L10n.Home.railEnded
            color = theme.danger.uiColor
        } else {
            switch slot.status {
            case .connected: status = L10n.Home.connected; color = theme.success.uiColor
            case .connecting: status = L10n.App.statusConnecting; color = theme.warning.uiColor
            case .reconnecting: status = L10n.App.statusReconnecting; color = theme.warning.uiColor
            case .failed, .needsUser: status = L10n.Common.retry; color = theme.warning.uiColor
            case .disconnected: status = L10n.App.statusOffline; color = theme.textSecondary.uiColor
            }
        }
        statusDot.backgroundColor = color
        statusText = status
        parentTitle = parent
        switch slot.role {
        case let .rootCoordinator(summary), let .intermediateCoordinator(_, _, summary): helperCount = summary.count
        default: helperCount = 0
        }
        ageText = preview.map { homeRelativeTime($0.capturedAt, now: now) }
        fullAgeText = preview.map { homeSnapshotLabel($0.capturedAt, now: now) }
        rebuildMetadata()
        var spoken = slot.displayMetadata + [status]
        if slot.isPrevious && !current { spoken.append(L10n.Home.cmdPreviousSession) }
        if helperCount > 0 && !current { spoken.append(L10n.Home.helpers(helperCount)) }
        if let parent { spoken.append(parent) }
        if let fullAgeText { spoken.append(fullAgeText) }
        image = preview?.image
        thumbnail.alpha = preview?.isOffline == true ? 0.55 : 1
        accessibilityLabel = current ? L10n.Home.railCurrent + " · " + slot.title : slot.title
        accessibilityValue = spoken.joined(separator: ", ")
        accessibilityTraits = current ? [.button, .selected] : [.button]
        accessibilityIdentifier = "quick-switch.\(slot.id)"
        setNeedsLayout()
    }

    private func rebuildMetadata() {
        let result = NSMutableAttributedString()
        let attributes: [NSAttributedString.Key: Any] = [.font: meta.font as Any, .foregroundColor: theme.textSecondary.uiColor]
        func text(_ string: String) {
            result.append(NSAttributedString(string: string, attributes: attributes))
        }
        func symbol(_ name: String) {
            let attachment = NSTextAttachment()
            let font = meta.font ?? UIFont.systemFont(ofSize: 12)
            attachment.image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(font: font))?
                .withTintColor(theme.textSecondary.uiColor, renderingMode: .alwaysOriginal)
            if let image = attachment.image {
                let height = font.capHeight
                attachment.bounds = CGRect(x: 0, y: 0, width: height * image.size.width / max(1, image.size.height), height: height)
            }
            result.append(NSAttributedString(attachment: attachment))
        }
        if current { text(L10n.Home.railCurrent + " · ") }
        if let metadata = slot?.displayMetadata, !metadata.isEmpty { text(metadata.joined(separator: " · ") + " · ") }
        text(statusText)
        if slot?.isPrevious == true && !current {
            text("  ")
            symbol("arrow.uturn.backward")
        }
        if helperCount > 0 && !current {
            text("  ")
            symbol("person.2")
            text(" " + String(helperCount))
        }
        if let parentTitle { text(" · ↳ " + parentTitle) }
        if let ageText { text(" · " + ageText) }
        meta.attributedText = result
    }

    func invalidate() {
        available = false
        isEnabled = false
        setScrubFocused(false, liftEnabled: false)
        alpha = 0.45
        image = nil
        accessibilityTraits.insert(.notEnabled)
        setNeedsLayout()
    }

    func measuredHeight(width: CGFloat, minimum: CGFloat) -> CGFloat {
        guard category.isAccessibilityCategory else { return minimum }
        let textWidth = max(1, width - 24)
        return max(minimum, ceil(titleLabelView.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height +
            meta.sizeThatFits(CGSize(width: max(1, textWidth - 12), height: .greatestFiniteMagnitude)).height + 20))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Position inner surface via bounds/center so non-identity focusLift transform never corrupts UIKit geometry.
        surfaceView.bounds = bounds
        surfaceView.center = CGPoint(x: bounds.midX, y: bounds.midY)

        let rtl = layoutRTL
        titleLabelView.textAlignment = rtl ? .right : .left
        meta.textAlignment = rtl ? .right : .left
        let inset: CGFloat = 12
        let hasPreview = !current && image != nil && previewSize.width > 0
        let textWidth = max(0, bounds.width - inset * 2 - (hasPreview ? previewSize.width + 8 : 0))
        let textX = rtl && hasPreview ? inset + previewSize.width + 8 : inset
        let titleHeight = min(bounds.height, ceil(titleLabelView.sizeThatFits(
            CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height))
        let metadataHeight = min(max(0, bounds.height - titleHeight), ceil(meta.sizeThatFits(
            CGSize(width: max(0, textWidth - 12), height: .greatestFiniteMagnitude)).height))
        let y = max(0, (bounds.height - titleHeight - metadataHeight - 3) / 2)
        titleLabelView.frame = CGRect(x: textX, y: y, width: textWidth, height: titleHeight)
        let metaY = titleLabelView.frame.maxY + 3
        statusDot.frame = CGRect(x: rtl ? textX + textWidth - 6 : textX, y: metaY + (meta.font.lineHeight - 6) / 2,
                                 width: 6, height: 6)
        statusDot.layer.cornerRadius = min(statusDot.bounds.width, statusDot.bounds.height) / 2
        meta.frame = CGRect(x: rtl ? textX : textX + 12, y: metaY, width: max(0, textWidth - 12), height: metadataHeight)
        thumbnail.isHidden = !hasPreview
        thumbnail.frame = CGRect(x: rtl ? inset : bounds.width - inset - previewSize.width,
                                 y: (bounds.height - previewSize.height) / 2, width: previewSize.width, height: previewSize.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thumbnailLayer.frame = thumbnail.bounds
        thumbnailLayer.contents = hasPreview && image?.imageOrientation == .up ? image?.cgImage : nil
        thumbnailLayer.contentsRect = QuickSwitcherRailLayout.crop(image: image?.size ?? .zero, viewport: thumbnail.bounds.size)
        CATransaction.commit()
    }
}
#endif
