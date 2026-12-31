#if canImport(UIKit)
import ShinDesign
import ShinL10n
import UIKit

/// One staged attachment in the composer tray (TF237 PR-B): a 36pt local
/// thumbnail (0 network latency), a compact progress ring while it uploads, a
/// small check once it is ready, the file name, and a remove target. The body
/// opens the local preview; the leading thumbnail never waits on SFTP.
public final class ComposerAttachmentChipView: UIView {
    public let componentTheme: ShinTheme
    public let thumbnailImageView = UIImageView()
    public let ring: AttachmentUploadRingView
    /// A dark translucent scrim over the photo while uploading or failed, and
    /// a compact badge behind the ready check: the white ring/check reads on
    /// any photo in both themes, without hiding the thumbnail.
    public let scrimView = UIView()
    public let readyBadge = UIView()
    public let nameLabel = UILabel()
    public let previewButton = UIButton(type: .custom)
    public let removeButton = UIButton(type: .custom)
    public let failedImageView = UIImageView()

    public var onPreview: (() -> Void)?
    public var onRemove: (() -> Void)?

    public static let thumbnailSize: CGFloat = 36
    public static let height: CGFloat = ShinHitSize.touch

    private let surface = UIView()
    private let removeMark = UIImageView()

    public init(theme: ShinTheme, attachment: ComposerStagedAttachment) {
        componentTheme = theme
        ring = AttachmentUploadRingView(color: .white)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = false

        surface.translatesAutoresizingMaskIntoConstraints = false
        surface.backgroundColor = theme.raised.uiColor
        surface.layer.cornerRadius = CGFloat(ShinRadius.controlContinuous)
        surface.layer.cornerCurve = .continuous
        surface.layer.borderWidth = 0.5
        surface.layer.borderColor = theme.hairline.uiColor.cgColor
        addSubview(surface)
        NSLayoutConstraint.activate([
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: Self.height)
        ])

        thumbnailImageView.translatesAutoresizingMaskIntoConstraints = false
        thumbnailImageView.contentMode = .scaleAspectFill
        thumbnailImageView.clipsToBounds = true
        thumbnailImageView.layer.cornerRadius = CGFloat(ShinRadius.control)
        thumbnailImageView.layer.cornerCurve = .continuous
        thumbnailImageView.backgroundColor = theme.canvas.uiColor
        thumbnailImageView.isAccessibilityElement = false

        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = ShinTypography.font(for: .footnote)
        nameLabel.textColor = theme.text.uiColor
        nameLabel.numberOfLines = 1
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        nameLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        nameLabel.isAccessibilityElement = false

        scrimView.translatesAutoresizingMaskIntoConstraints = false
        scrimView.backgroundColor = UIColor.black.withAlphaComponent(0.48)
        scrimView.layer.cornerRadius = CGFloat(ShinRadius.control)
        scrimView.layer.cornerCurve = .continuous
        scrimView.isHidden = true
        scrimView.isUserInteractionEnabled = false
        scrimView.isAccessibilityElement = false

        readyBadge.translatesAutoresizingMaskIntoConstraints = false
        readyBadge.backgroundColor = UIColor.black.withAlphaComponent(0.48)
        readyBadge.layer.cornerRadius = CGFloat(ShinRadius.control)
        readyBadge.isHidden = true
        readyBadge.isUserInteractionEnabled = false
        readyBadge.isAccessibilityElement = false

        failedImageView.translatesAutoresizingMaskIntoConstraints = false
        failedImageView.image = UIImage(
            systemName: "exclamationmark.triangle.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        failedImageView.tintColor = theme.error.uiColor
        failedImageView.contentMode = .center
        failedImageView.isHidden = true
        failedImageView.isAccessibilityElement = false

        previewButton.translatesAutoresizingMaskIntoConstraints = false
        previewButton.accessibilityIdentifier = "composer.attachment.preview"
        previewButton.addAction(UIAction { [weak self] _ in self?.onPreview?() }, for: .touchUpInside)

        removeMark.translatesAutoresizingMaskIntoConstraints = false
        removeMark.image = UIImage(
            systemName: "xmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .medium))
        removeMark.tintColor = theme.textSecondary.uiColor
        removeMark.contentMode = .center
        removeMark.isUserInteractionEnabled = false
        removeMark.isAccessibilityElement = false

        removeButton.translatesAutoresizingMaskIntoConstraints = false
        removeButton.accessibilityIdentifier = "composer.attachment.remove"
        removeButton.addAction(UIAction { [weak self] _ in self?.onRemove?() }, for: .touchUpInside)

        surface.addSubview(previewButton)
        surface.addSubview(thumbnailImageView)
        surface.addSubview(scrimView)
        surface.addSubview(readyBadge)
        surface.addSubview(ring)
        surface.addSubview(failedImageView)
        surface.addSubview(nameLabel)
        surface.addSubview(removeButton)
        removeButton.addSubview(removeMark)

        NSLayoutConstraint.activate([
            previewButton.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            previewButton.topAnchor.constraint(equalTo: surface.topAnchor),
            previewButton.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            previewButton.trailingAnchor.constraint(equalTo: removeButton.leadingAnchor),

            thumbnailImageView.leadingAnchor.constraint(
                equalTo: previewButton.leadingAnchor, constant: CGFloat(ShinSpacing.sm)),
            thumbnailImageView.centerYAnchor.constraint(equalTo: previewButton.centerYAnchor),
            thumbnailImageView.widthAnchor.constraint(equalToConstant: Self.thumbnailSize),
            thumbnailImageView.heightAnchor.constraint(equalToConstant: Self.thumbnailSize),

            scrimView.leadingAnchor.constraint(equalTo: thumbnailImageView.leadingAnchor),
            scrimView.trailingAnchor.constraint(equalTo: thumbnailImageView.trailingAnchor),
            scrimView.topAnchor.constraint(equalTo: thumbnailImageView.topAnchor),
            scrimView.bottomAnchor.constraint(equalTo: thumbnailImageView.bottomAnchor),
            readyBadge.centerXAnchor.constraint(equalTo: thumbnailImageView.centerXAnchor),
            readyBadge.centerYAnchor.constraint(equalTo: thumbnailImageView.centerYAnchor),
            readyBadge.widthAnchor.constraint(equalToConstant: 22),
            readyBadge.heightAnchor.constraint(equalToConstant: 22),
            ring.centerXAnchor.constraint(equalTo: thumbnailImageView.centerXAnchor),
            ring.centerYAnchor.constraint(equalTo: thumbnailImageView.centerYAnchor),
            failedImageView.centerXAnchor.constraint(equalTo: thumbnailImageView.centerXAnchor),
            failedImageView.centerYAnchor.constraint(equalTo: thumbnailImageView.centerYAnchor),

            nameLabel.leadingAnchor.constraint(
                equalTo: thumbnailImageView.trailingAnchor, constant: CGFloat(ShinSpacing.sm)),
            nameLabel.trailingAnchor.constraint(
                lessThanOrEqualTo: previewButton.trailingAnchor, constant: -CGFloat(ShinSpacing.sm)),
            nameLabel.centerYAnchor.constraint(equalTo: previewButton.centerYAnchor),

            removeButton.trailingAnchor.constraint(
                equalTo: surface.trailingAnchor, constant: -CGFloat(ShinSpacing.xs)),
            removeButton.centerYAnchor.constraint(equalTo: surface.centerYAnchor),
            removeButton.widthAnchor.constraint(equalToConstant: ShinHitSize.touch),
            removeButton.heightAnchor.constraint(equalToConstant: ShinHitSize.touch),
            removeMark.centerXAnchor.constraint(equalTo: removeButton.centerXAnchor),
            removeMark.centerYAnchor.constraint(equalTo: removeButton.centerYAnchor)
        ])

        apply(attachment)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public func apply(_ attachment: ComposerStagedAttachment) {
        accessibilityIdentifier = "composer.attachment.chip.\(attachment.id)"
        nameLabel.text = attachment.displayName
        previewButton.accessibilityLabel = L10n.Terminal.attachmentPreview(attachment.displayName)
        removeButton.accessibilityLabel = L10n.Terminal.attachmentRemove(attachment.displayName)

        if let data = attachment.thumbnailData, let image = UIImage(data: data) {
            thumbnailImageView.image = image
        } else {
            thumbnailImageView.image = UIImage(
                systemName: "photo",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .regular))
        }

        switch attachment.state {
        case let .uploading(progress):
            ring.isHidden = false
            failedImageView.isHidden = true
            removeButton.isHidden = false
            scrimView.isHidden = false
            readyBadge.isHidden = true
            ring.apply(progress <= 0 ? .indeterminate : .progress(progress))
            accessibilityValue = L10n.Terminal.attachmentUploading
        case .ready:
            ring.isHidden = false
            failedImageView.isHidden = true
            removeButton.isHidden = false
            scrimView.isHidden = true
            readyBadge.isHidden = false
            ring.apply(.check)
            accessibilityValue = L10n.Terminal.attachmentReady
        case let .failed(message):
            ring.isHidden = true
            ring.apply(.hidden)
            failedImageView.isHidden = false
            removeButton.isHidden = false
            scrimView.isHidden = false
            readyBadge.isHidden = true
            accessibilityValue = message
        }
    }
}
#endif
