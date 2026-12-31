import Foundation
#if canImport(UIKit)
import ShinDesign
import UIKit

/// A grouped form page (D1/D3): an `.insetGrouped` table on the grouped page colour, borderless `raised` cards,
/// system separators, footnote headers and footers that follow Dynamic Type, readable width on iPad. The pages
/// here are short and fixed, so the rows are built once and kept (fields keep their text and focus).
@MainActor
final class OnboardingForm: NSObject, UITableViewDataSource, UITableViewDelegate {
    struct Section {
        var id: String
        var header: String?
        var footer: String?
        var cells: [UITableViewCell]
        /// A footer whose text changes while the page is open (a status line): the page owns the label and sets
        /// its text, then calls `resize()`; the table is not reloaded, so a field being edited keeps its focus.
        var footerLabel: UILabel?

        init(id: String, header: String?, footer: String?, cells: [UITableViewCell], footerLabel: UILabel? = nil) {
            self.id = id
            self.header = header
            self.footer = footer
            self.cells = cells
            self.footerLabel = footerLabel
        }
    }

    let theme: ShinTheme
    let tableView: UITableView = FormTableView(frame: .zero, style: .insetGrouped)
    var sections: [Section] = [] { didSet { tableView.reloadData() } }
    /// A tap on a row that asked for selection (`OnboardingForm.actionCell`, or any cell with a selection style).
    var onSelect: ((UITableViewCell) -> Void)?
    private var footerViews: [String: UITableViewHeaderFooterView] = [:]

    init(theme: ShinTheme, identifier: String) {
        self.theme = theme
        super.init()
        tableView.accessibilityIdentifier = identifier
        tableView.backgroundColor = theme.groupedListBackground.uiColor
        tableView.tintColor = theme.accent.uiColor
        tableView.separatorColor = theme.hairline.uiColor
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = CGFloat(ShinHitSize.touch)
        tableView.sectionHeaderHeight = UITableView.automaticDimension
        tableView.sectionFooterHeight = UITableView.automaticDimension
        tableView.estimatedSectionHeaderHeight = 28
        tableView.estimatedSectionFooterHeight = 28
        tableView.keyboardDismissMode = .onDrag
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.register(ShinGroupedHeaderView.self, forHeaderFooterViewReuseIdentifier: ShinGroupedHeaderView.reuseIdentifier)
        tableView.dataSource = self
        tableView.delegate = self
        (tableView as? FormTableView)?.onCategoryChange = { [weak self] in
            guard let self else { return }
            tableView.reloadData()
            layoutAccessories()
        }
    }

    /// Fills the safe area, centred and at most the readable width (iPad sheets and full-width pages).
    func install(in controller: UIViewController) {
        let view: UIView = controller.view
        view.backgroundColor = theme.groupedListBackground.uiColor
        view.addSubview(tableView)
        ShinKeyboardAvoider.attach(to: tableView)
        let leading = tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        let trailing = tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        leading.priority = UILayoutPriority(999)
        trailing.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            tableView.widthAnchor.constraint(lessThanOrEqualToConstant: CGFloat(ShinLayout.readableWidth)),
            leading, trailing,
        ])
    }

    /// Row heights follow their content: call after a row's content changed size (an error appeared, text grew).
    func resize() {
        guard tableView.window != nil else {
            tableView.reloadData()
            tableView.layoutIfNeeded()
            return
        }
        UIView.performWithoutAnimation {
            tableView.beginUpdates()
            tableView.endUpdates()
        }
    }

    // MARK: - Cells

    /// A card row holding `content`, pinned to the cell's margins.
    func cell(_ content: UIView, identifier: String, vertical: CGFloat = CGFloat(ShinSpacing.md)) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.accessibilityIdentifier = identifier
        cell.selectionStyle = .none
        var background = UIBackgroundConfiguration.listGroupedCell()
        background.backgroundColor = theme.raised.uiColor
        cell.backgroundConfiguration = background
        content.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(content)
        let margins = cell.contentView.layoutMarginsGuide
        let bottom = content.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -vertical)
        bottom.priority = .required - 1
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: vertical),
            bottom,
            content.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            cell.contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(ShinHitSize.touch)),
        ])
        return cell
    }

    /// A labelled field in a card: the field's box takes the grouped field colour so it shows on the card.
    func fieldCell(_ field: ShinTextField, identifier: String) -> UITableViewCell {
        field.textField.backgroundColor = theme.groupedFieldBackground.uiColor
        field.textField.layer.cornerRadius = CGFloat(ShinRadius.controlContinuous)
        field.textField.layer.cornerCurve = .continuous
        return cell(field, identifier: identifier, vertical: CGFloat(ShinSpacing.sm))
    }

    /// A tappable row: body text in `app-text`, an SF Symbol in front, 44 pt at least.
    func actionCell(title: String, symbol: String, identifier: String) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.accessibilityIdentifier = identifier
        cell.accessibilityTraits = .button
        cell.selectionStyle = .default
        var background = UIBackgroundConfiguration.listGroupedCell()
        background.backgroundColor = theme.raised.uiColor
        cell.backgroundConfiguration = background
        cell.configurationUpdateHandler = { [theme] cell, state in
            var content = UIListContentConfiguration.cell()
            let font = ShinTypography.font(for: .body, category: state.traitCollection.preferredContentSizeCategory)
            content.text = title
            content.textProperties.font = font
            content.textProperties.color = theme.text.uiColor
            content.image = UIImage(systemName: symbol)
            content.imageProperties.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: font, scale: .medium)
            content.imageProperties.tintColor = theme.textSecondary.uiColor
            content.imageProperties.reservedLayoutSize = CGSize(width: font.lineHeight * 1.2, height: 0)
            cell.contentConfiguration = content
            var background = UIBackgroundConfiguration.listGroupedCell()
            background.backgroundColor = (state.isHighlighted || state.isSelected)
                ? theme.text.withAlpha(0.08).composited(over: theme.raised).uiColor : theme.raised.uiColor
            cell.backgroundConfiguration = background
        }
        return cell
    }

    // MARK: - Above and below the cards

    private var headerContent: UIView?
    private var footerContent: UIView?

    /// Text above the first card (aligned with the section headers) and the page's buttons under the last card
    /// (aligned with the cards). They are the table's header and footer, not rows: a grouped row clips its
    /// content to the card's corners, which cut into a full-width button.
    func setAccessories(header: UIView?, footer: UIView?) {
        headerContent = header
        footerContent = footer
        tableView.tableHeaderView = header.map { Self.container($0, inset: 20, top: CGFloat(ShinSpacing.lg), bottom: 0) }
        tableView.tableFooterView = footer.map { Self.container($0, inset: 0, top: CGFloat(ShinSpacing.sm), bottom: CGFloat(ShinSpacing.xl)) }
        layoutAccessories()
    }

    private static func container(_ content: UIView, inset: CGFloat, top: CGFloat, bottom: CGFloat) -> UIView {
        // `inset` is past the table's own margins, where the cards start (20 pt more is where their text starts).
        let container = UIView()
        container.preservesSuperviewLayoutMargins = true
        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content)
        let margins = container.layoutMarginsGuide
        let trailing = content.trailingAnchor.constraint(equalTo: margins.trailingAnchor, constant: -inset)
        let low = content.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -bottom)
        trailing.priority = .required - 1
        low.priority = .required - 1
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: container.topAnchor, constant: top),
            content.leadingAnchor.constraint(equalTo: margins.leadingAnchor, constant: inset),
            trailing, low,
        ])
        return container
    }

    /// Sizes the header and footer to their content at the table's width. The page calls it from
    /// `viewDidLayoutSubviews` and after their content changed (an error appeared).
    func layoutAccessories() {
        let width = tableView.bounds.width
        guard width > 0 else { return }
        for isHeader in [true, false] {
            guard let view = isHeader ? tableView.tableHeaderView : tableView.tableFooterView else { continue }
            let height = ceil(view.systemLayoutSizeFitting(
                CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height)
            guard abs(view.frame.height - height) > 0.5 || abs(view.frame.width - width) > 0.5 else { continue }
            view.frame = CGRect(x: 0, y: view.frame.minY, width: width, height: height)
            if isHeader { tableView.tableHeaderView = view } else { tableView.tableFooterView = view }
        }
    }

    // MARK: - Table

    func numberOfSections(in tableView: UITableView) -> Int { sections.count }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { sections[section].cells.count }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        sections[indexPath.section].cells[indexPath.row]
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let text = sections[section].header else { return nil }
        let view = tableView.dequeueReusableHeaderFooterView(withIdentifier: ShinGroupedHeaderView.reuseIdentifier) as? ShinGroupedHeaderView
        view?.configure(text: text, theme: theme, id: "\(sections[section].id).header")
        return view
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        sections[section].header == nil ? CGFloat(ShinSpacing.sm) : UITableView.automaticDimension
    }

    func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        let entry = sections[section]
        guard entry.footer != nil || entry.footerLabel != nil else { return nil }
        if let view = footerViews[entry.id] {
            if entry.footerLabel == nil { (view.contentView.subviews.first as? UILabel)?.text = entry.footer }
            return view
        }
        let view = UITableViewHeaderFooterView(reuseIdentifier: nil)
        let label = entry.footerLabel
            ?? StartLabel(entry.footer ?? "", role: .footnote, color: theme.textSecondary, identifier: "\(entry.id).footer")
        label.translatesAutoresizingMaskIntoConstraints = false
        view.contentView.addSubview(label)
        let margins = view.contentView.layoutMarginsGuide
        let bottom = label.bottomAnchor.constraint(equalTo: view.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.sm))
        bottom.priority = .required - 1
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: view.contentView.topAnchor, constant: CGFloat(ShinSpacing.sm)),
            bottom,
            label.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
        ])
        footerViews[entry.id] = view
        return view
    }

    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        sections[section].footer == nil && sections[section].footerLabel == nil
            ? CGFloat(ShinSpacing.sm) : UITableView.automaticDimension
    }

    func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        sections[indexPath.section].cells[indexPath.row].selectionStyle != .none
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        onSelect?(sections[indexPath.section].cells[indexPath.row])
    }
}
/// The rows of a form are built once, before the page's Dynamic Type reaches them, and a row that is not in a
/// window does not always pick the size up later (hosted pages and renders). The table takes the size of the
/// page it sits in and hands it to its rows; a later change of the text size goes the same way.
@MainActor
final class FormTableView: UITableView {
    var onCategoryChange: (() -> Void)?

    override func layoutSubviews() {
        if let superview {
            let wanted = PairingPageSupport.effectiveCategory(for: superview)
            if traitCollection.preferredContentSizeCategory != wanted {
                traitOverrides.preferredContentSizeCategory = wanted
                updateTraitsIfNeeded()
                onCategoryChange?()
            }
        }
        super.layoutSubviews()
    }
}
#endif
