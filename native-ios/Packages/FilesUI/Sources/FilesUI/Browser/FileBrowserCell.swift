import ShinL10n
#if canImport(UIKit)
import ShinDesign
import ShinFiles
import UIKit

/// A grouped browser row: monochrome file-type symbol, wrapping body name and tabular
/// `monoMeta` metadata (`size · modified`). Regular width puts the metadata on the
/// trailing edge; compact and accessibility sizes stack it beneath the name.
@MainActor
final class FileBrowserCell: UITableViewCell {
    let iconView = UIImageView()
    let nameLabel = UILabel()
    let metadataLabel = UILabel()

    private var activeConstraints: [NSLayoutConstraint] = []
    private var configuredEntry: RemoteEntry?
    private var lastWide = false
    private var lastCategory: UIContentSizeCategory?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        iconView.isAccessibilityElement = false
        contentView.addSubview(iconView)

        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.isAccessibilityElement = false
        nameLabel.numberOfLines = 0
        nameLabel.lineBreakMode = .byWordWrapping
        nameLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        contentView.addSubview(nameLabel)

        metadataLabel.translatesAutoresizingMaskIntoConstraints = false
        metadataLabel.isAccessibilityElement = false
        metadataLabel.numberOfLines = 0
        metadataLabel.lineBreakMode = .byWordWrapping
        metadataLabel.setContentHuggingPriority(.required, for: .horizontal)
        metadataLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        metadataLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        contentView.addSubview(metadataLabel)

        contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch).isActive = true
        separatorInset = UIEdgeInsets(top: 0, left: 52, bottom: 0, right: 0)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(entry: RemoteEntry, theme: ShinTheme, wide: Bool, inlineMetadata: Bool = true, category: UIContentSizeCategory) {
        configuredEntry = entry
        lastWide = wide
        lastCategory = category
        // F4 (B8): the system's grouped card, tinted per state (selected = the theme's selected surface).
        backgroundColor = .clear
        selectedBackgroundView = nil
        var background = UIBackgroundConfiguration.listGroupedCell()
        background.backgroundColor = theme.raised.uiColor
        backgroundConfiguration = background
        let raised = theme.raised.uiColor
        let selectedFill = theme.selectedSurface.uiColor
        configurationUpdateHandler = { cell, state in
            var background = UIBackgroundConfiguration.listGroupedCell().updated(for: state)
            background.backgroundColor = state.isSelected || state.isHighlighted ? selectedFill : raised
            cell.backgroundConfiguration = background
        }
        selectionStyle = .default
        accessibilityLabel = entry.name
        accessibilityHint = entry.isDirectory ? L10n.Files.opensFolder : L10n.Files.opensFile
        if entry.isDirectory {
            accessibilityValue = L10n.Files.folder
        } else {
            accessibilityValue = FileBrowserModel.metadataText(for: entry)
        }

        let symbol = FileBrowserModel.iconSymbol(for: entry)
        let configuration = UIImage.SymbolConfiguration(pointSize: 20, weight: .regular)
        iconView.image = UIImage(systemName: symbol, withConfiguration: configuration)?
            .withRenderingMode(.alwaysTemplate)
        iconView.tintColor = theme.textSecondary.uiColor

        nameLabel.text = entry.name
        nameLabel.font = ShinTypography.font(for: .body, category: category)
        nameLabel.textColor = theme.text.uiColor

        let metadata = FileBrowserModel.rowMetadataText(for: entry)
        metadataLabel.text = metadata
        metadataLabel.isHidden = metadata.isEmpty
        metadataLabel.font = ShinTypography.font(for: .monoMeta, category: category)
        metadataLabel.textColor = theme.textSecondary.uiColor

        let stacked = !wide || category.isAccessibilityCategory || !inlineMetadata
        metadataLabel.textAlignment = (wide && !category.isAccessibilityCategory) ? .right : .left
        accessoryType = entry.isDirectory ? .disclosureIndicator : .none
        applyLayout(stacked: stacked, hiddenMetadata: metadata.isEmpty)
    }

    /// Re-applies alignment when the split column switches between compact and regular.
    func refreshLayout(wide: Bool, inlineMetadata: Bool, category: UIContentSizeCategory, theme: ShinTheme) {
        guard let entry = configuredEntry else { return }
        configure(entry: entry, theme: theme, wide: wide, inlineMetadata: inlineMetadata, category: category)
    }

    private func applyLayout(stacked: Bool, hiddenMetadata: Bool) {
        NSLayoutConstraint.deactivate(activeConstraints)
        var constraints: [NSLayoutConstraint] = [
            iconView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            iconView.widthAnchor.constraint(equalToConstant: 24),
            iconView.heightAnchor.constraint(equalToConstant: 24),
            nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
            nameLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
        ]
        if stacked || hiddenMetadata {
            let lineHeight = nameLabel.font?.lineHeight ?? 24
            let iconTop = 12 + max(0, (lineHeight - 24) / 2)
            constraints += [
                nameLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
                iconView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: iconTop),
                metadataLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
                metadataLabel.trailingAnchor.constraint(equalTo: nameLabel.trailingAnchor),
                metadataLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 2),
            ]
            if hiddenMetadata {
                constraints += [
                    nameLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
                    metadataLabel.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -12),
                ]
            } else {
                constraints += [
                    metadataLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
                ]
            }
        } else {
            constraints += [
                nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: metadataLabel.leadingAnchor, constant: -12),
                nameLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
                metadataLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
                metadataLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
                metadataLabel.leadingAnchor.constraint(greaterThanOrEqualTo: nameLabel.trailingAnchor, constant: 12),
                iconView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            ]
        }
        NSLayoutConstraint.activate(constraints)
        activeConstraints = constraints
        setNeedsLayout()
    }
}
#endif
