#if canImport(UIKit)
import ShinDesign
import ShinL10n
import UIKit

/// A lightweight local preview of a staged composer attachment: the bytes are
/// already in memory, so this opens with 0 SFTP and 0 latency. Close dismisses;
/// Share hands the `UIImage` to the system sheet.
public final class ComposerAttachmentPreviewViewController: UIViewController {
    public let componentTheme: ShinTheme
    public let imageView = UIImageView()
    public let closeButton = UIButton(type: .system)
    public let shareButton = UIButton(type: .system)

    private let titleLabel = UILabel()
    private let image: UIImage

    public init(theme: ShinTheme, image: UIImage, displayName: String) {
        componentTheme = theme
        self.image = image
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        imageView.accessibilityLabel = L10n.Terminal.attachmentPreviewOf(displayName)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = componentTheme.canvas.uiColor

        let header = UIView()
        header.translatesAutoresizingMaskIntoConstraints = false
        header.backgroundColor = componentTheme.frame.uiColor
        view.addSubview(header)

        let hairline = UIView()
        hairline.translatesAutoresizingMaskIntoConstraints = false
        hairline.backgroundColor = componentTheme.textSecondary.withAlpha(0.25).uiColor
        header.addSubview(hairline)

        var closeConfig = UIButton.Configuration.plain()
        closeConfig.title = L10n.Common.close
        closeConfig.baseForegroundColor = componentTheme.accent.uiColor
        closeButton.configuration = closeConfig
        closeButton.accessibilityIdentifier = "composer.preview.close"
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        header.addSubview(closeButton)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = ShinTypography.font(for: .body)
        titleLabel.textColor = componentTheme.text.uiColor
        titleLabel.text = L10n.Common.preview
        header.addSubview(titleLabel)

        var shareConfig = UIButton.Configuration.plain()
        shareConfig.image = UIImage(systemName: "square.and.arrow.up")
        shareConfig.baseForegroundColor = componentTheme.accent.uiColor
        shareButton.configuration = shareConfig
        shareButton.accessibilityIdentifier = "composer.preview.share"
        shareButton.accessibilityLabel = L10n.Common.share
        shareButton.translatesAutoresizingMaskIntoConstraints = false
        shareButton.addAction(UIAction { [weak self] _ in self?.share() }, for: .touchUpInside)
        header.addSubview(shareButton)

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.image = image
        imageView.contentMode = .scaleAspectFit
        imageView.accessibilityIdentifier = "composer.preview.image"
        view.addSubview(imageView)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: safe.topAnchor),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: ShinHitSize.touch + 4),
            hairline.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            hairline.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 1),
            closeButton.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: CGFloat(ShinSpacing.md)),
            closeButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            closeButton.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            titleLabel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            shareButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -CGFloat(ShinSpacing.md)),
            shareButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            shareButton.widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            shareButton.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            imageView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: CGFloat(ShinSpacing.md)),
            imageView.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: CGFloat(ShinSpacing.md)),
            imageView.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -CGFloat(ShinSpacing.md)),
            imageView.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -CGFloat(ShinSpacing.md))
        ])
    }

    private func share() {
        let activity = UIActivityViewController(activityItems: [image], applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
            popover.sourceView = shareButton
            popover.sourceRect = shareButton.bounds
        }
        present(activity, animated: true)
    }
}
#endif
