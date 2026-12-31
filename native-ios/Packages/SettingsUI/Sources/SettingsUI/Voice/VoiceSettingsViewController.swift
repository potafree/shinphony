#if canImport(UIKit)
import ShinDesign
import ShinL10n
import ShinModels
import UIKit

/// Settings › Voice input (NR-53b): the speech engine, its endpoint and key,
/// the language, AI post-processing with the default style, preview and
/// privacy. Saves on leave through the injected stores; keys never reach the
/// settings JSON. Ported from the Dart `VoiceSettingsPage`.
@MainActor
public final class VoiceSettingsViewController: SettingsListViewController {
    public let model: VoiceSettingsModel

    public private(set) lazy var saveButton = UIBarButtonItem(
        title: L10n.Common.save, style: .done, target: self, action: #selector(saveTapped))
    public private(set) lazy var postSwitch = ShinSwitch(
        theme: theme, isOn: model.settings.postEnabled,
        onChange: { [weak self] on in
            guard let self else { return }
            self.model.setPostEnabled(on)
            self.reloadForModelChange()
        })
    public private(set) lazy var skipPreviewSwitch = ShinSwitch(
        theme: theme, isOn: model.settings.skipPreview,
        onChange: { [weak self] on in
            guard let self else { return }
            self.model.setSkipPreview(on)
            self.updateSaveButton()
        })
    public private(set) lazy var languageRow = ShinValueRow(
        theme: theme,
        title: L10n.Settings.Voice.language,
        value: VoiceSettings.voiceLanguages[model.settings.language] ?? model.settings.language,
        onTap: { [weak self] in self?.chooseLanguage() })

    public private(set) var engineSegments: [VoiceEngine: ShinPillSegment] = [:]
    public private(set) var styleSegments: [String: ShinPillSegment] = [:]

    private enum Section: Int, CaseIterable {
        case intro, engine, language, post, preview, privacy
    }

    private enum Row {
        case caption(String)
        case sectionTitle(String)
        case enginePills
        case field(VoiceSettingsField)
        case language
        case postSwitch
        case stylePills
        case customStyle(VoiceStyle)
        case addStyle
        case skipPreview
    }

    // Keep section headers, rows and footers from the same reload across async saves.
    private var tableSnapshot: [(section: Section, header: String?, rows: [Row], footer: String?)] = []

    public init(theme: ShinTheme, model: VoiceSettingsModel) {
        self.model = model
        super.init(theme: theme)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public override func languageDidChange() {
        title = L10n.Settings.Voice.title
        rebuildSnapshot()
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.shinNeverMinimizeBar() // R7f: the bar holds this page's Save/Done/Cancel (iOS 27 minimization)
        title = L10n.Settings.Voice.title
        navigationItem.rightBarButtonItem = saveButton
        tableView.accessibilityIdentifier = "voiceSettings.list"
        tableView.keyboardDismissMode = .interactive
        SecurityPageStyle.installHeaderFooter(tableView, slug: "voiceSettings")
        reloadTable()
        updateSaveButton()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceIdiom.self]) {
            (self: Self, _: UITraitCollection) in self.reloadTable()
        }
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadTable()
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        saveIfNeeded()
    }

    /// Reloads after a discrete choice (engine, post-processing, style, language).
    public func reloadForModelChange() {
        rebuildSegments()
        postSwitch.setOn(model.settings.postEnabled)
        skipPreviewSwitch.setOn(model.settings.skipPreview)
        languageRow = makeLanguageRow()
        reloadTable()
        tableView.layoutIfNeeded()
        updateSaveButton()
    }

    @objc public func saveTappedForTesting() { saveTapped() }

    @objc private func saveTapped() {
        saveIfNeeded()
    }

    private func saveIfNeeded() {
        guard model.dirty else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await model.save()
            updateSaveButton()
            reloadTable()
        }
    }

    private func updateSaveButton() {
        saveButton.isEnabled = model.dirty
        saveButton.style = model.dirty ? .done : .plain
        saveButton.setTitleTextAttributes([.foregroundColor: theme.text.withAlpha(0.42).uiColor], for: .disabled)
        saveButton.tintColor = model.dirty ? theme.accent.uiColor : theme.textTertiary.uiColor
    }

    // MARK: - Rows

    private func rows(in section: Section) -> [Row] {
        switch section {
        case .intro:
            var rows: [Row] = []
            if let caption = saveErrorCaption { rows.append(.caption(caption)) }
            rows.append(.caption(
                L10n.Settings.Voice.intro))
            return rows
        case .engine:
            var rows: [Row] = [.sectionTitle(L10n.Settings.Voice.speechEngine), .enginePills, .caption(engineCaption)]
            switch model.settings.engine {
            case .apple:
                break
            case .openAiCompatible:
                rows += [.field(.openAiBase), .field(.openAiModel), .field(.openAiKey)]
            case .bailian:
                rows += [.field(.bailianModel), .field(.bailianKey)]
            case .soniox:
                rows += [.field(.sonioxModel), .field(.sonioxKey)]
            }
            return rows
        case .language:
            return [.sectionTitle(L10n.Settings.Voice.language), .language, .caption(languageCaption)]
        case .post:
            var rows: [Row] = [.sectionTitle(L10n.Settings.Voice.postProcessing)]
            rows.append(.postSwitch)
            guard model.settings.postEnabled else { return rows }
            rows.append(.caption(
                L10n.Settings.Voice.postEndpoint))
            rows += [.field(.postBase), .field(.postModel), .field(.postKey)]
            rows.append(.sectionTitle(L10n.Settings.Voice.defaultStyle))
            rows.append(.stylePills)
            rows.append(.caption(
                L10n.Settings.Voice.styleCaption))
            rows += model.settings.customStyles.map { .customStyle($0) }
            rows.append(.addStyle)
            return rows
        case .preview:
            return [
                .sectionTitle(L10n.Common.preview), .skipPreview,
                .caption(L10n.Settings.Voice.insertCaption)
            ]
        case .privacy:
            return [.sectionTitle(L10n.Settings.Voice.privacy), .caption(
                L10n.Settings.Voice.privacyCaption)]
        }
    }

    /// The caption a failed save shows (red), or nil.
    private var saveErrorCaption: String? {
        model.saveError.map { L10n.Settings.Voice.couldNotSave($0) }
    }

    private var engineCaption: String {
        switch model.settings.engine {
        case .apple:
            return L10n.Settings.Voice.engineApple
        case .openAiCompatible:
            return L10n.Settings.Voice.engineOpenAi
        case .bailian:
            return L10n.Settings.Voice.engineBailian
        case .soniox:
            return L10n.Settings.Voice.engineSoniox
        }
    }

    private var languageCaption: String {
        model.settings.engine == .apple
            ? L10n.Settings.Voice.autoDeviceLanguage(SettingsDeviceCopy.deviceName(for: traitCollection))
            : L10n.Settings.Voice.autoProviderLanguage
    }

    // MARK: - Table

    /// F2b (#752): a group's title and closing note are the system header and footer, not rows inside the card.
    /// `rows(in:)` still lists everything; this splits a leading title and a trailing caption off the card.
    private func layout(of section: Section) -> (header: String?, body: [Row], footer: String?) {
        var body = rows(in: section)
        var header: String?
        var footer: String?
        if case let .sectionTitle(text)? = body.first {
            header = text
            body.removeFirst()
        }
        if case let .caption(text)? = body.last, text != saveErrorCaption {
            footer = text
            body.removeLast()
        }
        return (header, body, footer)
    }

    private func rebuildSnapshot() {
        tableSnapshot = Section.allCases.map { section in
            let sectionLayout = layout(of: section)
            return (section, sectionLayout.header, sectionLayout.body, sectionLayout.footer)
        }
    }

    private func reloadTable() {
        rebuildSnapshot()
        tableView.reloadData()
    }

    private func row(at indexPath: IndexPath) -> Row? {
        guard tableSnapshot.indices.contains(indexPath.section) else { return nil }
        let rows = tableSnapshot[indexPath.section].rows
        guard rows.indices.contains(indexPath.row) else { return nil }
        return rows[indexPath.row]
    }

    public override func numberOfSections(in tableView: UITableView) -> Int { tableSnapshot.count }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard tableSnapshot.indices.contains(section) else { return 0 }
        return tableSnapshot[section].rows.count
    }

    public override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard tableSnapshot.indices.contains(section),
              let text = tableSnapshot[section].header else { return nil }
        return groupedHeader(in: tableView, slug: "voiceSettings", text: text)
    }

    public func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard tableSnapshot.indices.contains(section),
              let text = tableSnapshot[section].footer else { return nil }
        return groupedFooter(in: tableView, slug: "voiceSettings", section: section, text: text)
    }

    public func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        guard tableSnapshot.indices.contains(section), tableSnapshot[section].header != nil else {
            return CGFloat(ShinSpacing.sm)
        }
        return UITableView.automaticDimension
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let row = row(at: indexPath) else { return configuredCell(in: tableView) }
        switch row {
        case let .caption(text):
            return textCell(text, identifier: "voiceSettings.caption.\(indexPath.section).\(indexPath.row)",
                            color: text == saveErrorCaption ? theme.error.uiColor : theme.textSecondary.uiColor,
                            role: .subheadline)
        case let .sectionTitle(text):
            // A title in the middle of a group ("Default style"): sentence case, no letter spacing.
            return textCell(text, identifier: "voiceSettings.section.\(indexPath.section)",
                            color: theme.textSecondary.uiColor, role: .footnote)
        case .enginePills:
            return pillGridCell(
                items: VoiceEngine.allCases.map { engine in
                    (engine.label, engine.rawValue, model.settings.engine == engine)
                },
                identifierPrefix: "voiceSettings.engine"
            ) { [weak self] value in
                guard let self, let engine = VoiceEngine(rawValue: value) else { return }
                self.model.setEngine(engine)
                self.reloadForModelChange()
            } register: { [weak self] segment, value in
                guard let self, let engine = VoiceEngine(rawValue: value) else { return }
                self.engineSegments[engine] = segment
            }
        case let .field(field):
            return fieldCell(field)
        case .language:
            return embeddedCell(languageRow, identifier: "voiceSettings.language")
        case .postSwitch:
            postSwitch.setOn(model.settings.postEnabled)
            return titledSwitchCell(
                title: L10n.Settings.Voice.enablePost, toggle: postSwitch,
                identifier: "voiceSettings.postEnabled")
        case .stylePills:
            let styles = model.settings.styles
            return pillGridCell(
                items: styles.map { ($0.name, $0.id, $0.id == model.settings.defaultStyleId) },
                identifierPrefix: "voiceSettings.style"
            ) { [weak self] value in
                self?.model.setDefaultStyle(value)
                self?.reloadForModelChange()
            } register: { [weak self] segment, value in
                self?.styleSegments[value] = segment
            }
        case let .customStyle(style):
            return customStyleCell(style)
        case .addStyle:
            return addStyleCell()
        case .skipPreview:
            skipPreviewSwitch.setOn(model.settings.skipPreview)
            return titledSwitchCell(
                title: L10n.Settings.Voice.skipPreview, toggle: skipPreviewSwitch,
                identifier: "voiceSettings.skipPreview")
        }
    }

    // MARK: - Cells

    private func textCell(
        _ text: String, identifier: String, color: UIColor, role: ShinTextRole, kern: Double? = nil
    ) -> UITableViewCell {
        let cell = plainCell()
        let label = UILabel()
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.accessibilityIdentifier = identifier
        if let kern {
            label.attributedText = NSAttributedString(string: text, attributes: [
                .font: ShinTypography.font(for: role, category: traitCollection.preferredContentSizeCategory),
                .foregroundColor: color,
                .kern: kern,
            ])
        } else {
            label.text = text
            label.font = ShinTypography.font(for: role, category: traitCollection.preferredContentSizeCategory)
        }
        embed(label, in: cell, vertical: 4)
        cell.selectionStyle = .none
        return cell
    }

    private func pillGridCell(
        items: [(String, String, Bool)],
        identifierPrefix: String,
        select: @escaping (String) -> Void,
        register: ((ShinPillSegment, String) -> Void)? = nil
    ) -> UITableViewCell {
        let cell = plainCell()
        let grid = UIStackView()
        grid.axis = .vertical
        grid.spacing = CGFloat(ShinSpacing.xs)
        let segments = items.map { item -> ShinPillSegment in
            let segment = ShinPillSegment(
                theme: theme, label: item.0, isSelected: item.2,
                onSelect: { _ in select(item.1) })
            segment.accessibilityIdentifier = "\(identifierPrefix).\(item.1)"
            register?(segment, item.1)
            return segment
        }
        if traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
            // At accessibility sizes, give each pill the full column so its
            // label wraps instead of truncating (or growing into a giant pill
            // from a stale compressed-size measurement).
            for segment in segments {
                grid.addArrangedSubview(segment)
            }
        } else {
            // Flow layout: keep whole labels, start a new row when the next pill no
            // longer fits (M58). Measured, so Dynamic Type sizes are respected.
            let available = max(tableView.bounds.width - 2 * CGFloat(ShinSpacing.lg) - 2 * CGFloat(ShinSpacing.lg), 200)
            var rowStack: UIStackView?
            var used: CGFloat = 0
            for segment in segments {
                // One line while it fits: a wrapping label has no fixed height, and the row could be laid out
                // several lines tall with the pills stretched to fill it (seen in the F2b host renders).
                segment.titleLabel.numberOfLines = 1
                var width = segment.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
                if width > available {
                    segment.titleLabel.numberOfLines = 0
                    width = available
                }
                segment.setContentHuggingPriority(.required, for: .vertical)
                if rowStack == nil || used + CGFloat(ShinSpacing.sm) + width > available {
                    let stack = UIStackView()
                    stack.axis = .horizontal
                    stack.spacing = CGFloat(ShinSpacing.sm)
                    stack.distribution = .fill
                    stack.alignment = .fill
                    grid.addArrangedSubview(stack)
                    rowStack = stack
                    used = 0
                }
                rowStack?.addArrangedSubview(segment)
                used += width + CGFloat(ShinSpacing.sm)
            }
            if let rowStack {
                let spacer = UIView()
                spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
                rowStack.addArrangedSubview(spacer)
            }
        }
        embed(grid, in: cell, vertical: 4)
        cell.selectionStyle = .none
        return cell
    }

    private func fieldCell(_ field: VoiceSettingsField) -> UITableViewCell {
        let cell = plainCell()
        let input = ShinTextField(
            theme: theme,
            label: field.label,
            text: model.fieldValue(field),
            placeholder: field.isSecret ? L10n.Settings.Voice.pasteKey : nil,
            isSecureTextEntry: field.isSecret)
        input.textField.accessibilityIdentifier = "voiceSettings.\(field.rawValue)"
        input.textField.autocorrectionType = .no
        input.textField.autocapitalizationType = .none
        if field.isURL {
            input.textField.keyboardType = .URL
            input.textField.font = ShinTypography.font(
                for: .monoMeta, category: traitCollection.preferredContentSizeCategory)
        } else if field.isSecret {
            input.textField.font = ShinTypography.font(
                for: .monoMeta, category: traitCollection.preferredContentSizeCategory)
        }
        if field.isSecret {
            let reveal = UIButton(type: .system)
            reveal.setImage(UIImage(systemName: "eye"), for: .normal)
            reveal.tintColor = theme.textSecondary.uiColor
            reveal.accessibilityLabel = L10n.Settings.Voice.showKey
            reveal.addAction(UIAction { [weak self, weak input] _ in
                guard let self, let input else { return }
                let hidden = !input.textField.isSecureTextEntry
                input.textField.isSecureTextEntry = hidden
                reveal.accessibilityLabel = hidden ? L10n.Settings.Voice.showKey : L10n.Settings.Voice.hideKey
                reveal.setImage(UIImage(systemName: hidden ? "eye" : "eye.slash"), for: .normal)
                _ = self
            }, for: .touchUpInside)
            let revealHolder = UIView(frame: CGRect(x: 0, y: 0, width: ShinHitSize.touch, height: ShinHitSize.touch))
            reveal.frame = revealHolder.bounds
            reveal.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            revealHolder.addSubview(reveal)
            input.textField.rightView = revealHolder
            input.textField.rightViewMode = .always
        }
        input.textField.addAction(UIAction { [weak self, weak input] _ in
            guard let self, let input else { return }
            self.model.setField(field, input.textField.text ?? "")
            self.updateSaveButton()
        }, for: .editingChanged)
        embed(input, in: cell, vertical: 6)
        cell.selectionStyle = .none
        return cell
    }

    private func customStyleCell(_ style: VoiceStyle) -> UITableViewCell {
        let cell = plainCell()
        let row = ShinValueRow(
            theme: theme, title: style.name, value: L10n.Settings.Voice.custom,
            onTap: { [weak self] in self?.editStyle(style) })
        row.accessibilityIdentifier = "voiceSettings.customStyle.\(style.id)"
        embed(row, in: cell, vertical: 0)
        cell.accessibilityIdentifier = "voiceSettings.customStyle.\(style.id)"
        return cell
    }

    private func addStyleCell() -> UITableViewCell {
        let cell = plainCell()
        let button = ShinTextAction(theme: theme, title: L10n.Settings.Voice.addStyle, onTap: { [weak self] in
            guard let self, self.model.settings.customStyles.count < 12 else { return }
            self.editStyle(nil)
        })
        button.accessibilityIdentifier = "voiceSettings.addStyle"
        embed(button, in: cell, vertical: 2)
        cell.selectionStyle = .none
        return cell
    }

    private func titledSwitchCell(title: String, toggle: ShinSwitch, identifier: String) -> UITableViewCell {
        let cell = plainCell()
        let label = UILabel()
        label.text = title
        label.font = ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory)
        label.textColor = theme.text.uiColor
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.adjustsFontForContentSizeCategory = true
        label.accessibilityIdentifier = identifier + ".title"
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [label, toggle])
        row.axis = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? .vertical : .horizontal
        row.alignment = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            ? .leading : .center
        row.spacing = CGFloat(ShinSpacing.sm)
        toggle.setContentHuggingPriority(.required, for: .horizontal)
        embed(row, in: cell, vertical: 6)
        cell.selectionStyle = .none
        cell.accessibilityIdentifier = identifier
        toggle.accessibilityIdentifier = identifier + ".switch"
        toggle.accessibilityLabel = title
        return cell
    }

    private func embeddedCell(_ view: UIView, identifier: String) -> UITableViewCell {
        let cell = plainCell()
        view.accessibilityIdentifier = identifier
        embed(view, in: cell, vertical: 2)
        cell.selectionStyle = .none
        return cell
    }

    private func plainCell() -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        applyGroupedCard(to: cell)
        cell.contentView.backgroundColor = .clear
        return cell
    }

    private func embed(_ view: UIView, in cell: UITableViewCell, vertical: CGFloat) {
        view.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.trailingAnchor),
            view.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: vertical),
            view.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -vertical),
        ])
    }

    // MARK: - Language and styles

    private func makeLanguageRow() -> ShinValueRow {
        ShinValueRow(
            theme: theme, title: L10n.Settings.Voice.language,
            value: VoiceSettings.voiceLanguages[model.settings.language] ?? model.settings.language,
            onTap: { [weak self] in self?.chooseLanguage() })
    }

    private func chooseLanguage() {
        let sheet = UIAlertController(title: L10n.Settings.Voice.language, message: nil, preferredStyle: .actionSheet)
        for (code, name) in VoiceSettings.voiceLanguages.sorted(by: { $0.key < $1.key }) {
            sheet.addAction(UIAlertAction(
                title: name, style: .default,
                handler: { [weak self] _ in
                    self?.model.setLanguage(code)
                    self?.reloadForModelChange()
                }))
        }
        sheet.addAction(UIAlertAction(title: L10n.Common.cancel, style: .cancel))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = languageRow
            popover.sourceRect = languageRow.bounds
        }
        present(sheet, animated: true)
    }

    private func editStyle(_ existing: VoiceStyle?) {
        let sheet = UIAlertController(
            title: existing == nil ? L10n.Settings.Voice.newStyle : L10n.Settings.Voice.editStyle, message: nil, preferredStyle: .alert)
        sheet.addTextField { field in
            field.text = existing?.name
            field.placeholder = L10n.Common.name
            field.accessibilityIdentifier = "voiceStyle.name"
        }
        sheet.addTextField { field in
            field.text = existing?.prompt
            field.placeholder = L10n.Settings.Voice.stylePlaceholder
            field.accessibilityIdentifier = "voiceStyle.prompt"
        }
        sheet.addAction(UIAlertAction(title: L10n.Common.cancel, style: .cancel))
        if let existing {
            sheet.addAction(UIAlertAction(title: L10n.Common.delete, style: .destructive, handler: { [weak self] _ in
                self?.model.deleteCustomStyle(id: existing.id)
                self?.reloadForModelChange()
            }))
        }
        sheet.addAction(UIAlertAction(title: existing == nil ? L10n.Common.add : L10n.Common.save, style: .default, handler: { [weak self, weak sheet] _ in
            guard let self, let fields = sheet?.textFields, fields.count == 2 else { return }
            let name = fields[0].text ?? ""
            let prompt = fields[1].text ?? ""
            if let existing {
                _ = self.model.updateCustomStyle(id: existing.id, name: name, prompt: prompt)
            } else {
                _ = self.model.addCustomStyle(name: name, prompt: prompt)
            }
            self.reloadForModelChange()
        }))
        present(sheet, animated: true)
    }

    // MARK: - Test accessors

    public func engineSegment(_ engine: VoiceEngine) -> ShinPillSegment? { engineSegments[engine] }

    public func styleSegment(_ id: String) -> ShinPillSegment? { styleSegments[id] }

    /// The rendered field with this identifier, if its row is on screen.
    public func field(_ field: VoiceSettingsField) -> ShinTextField? {
        Self.descendants(of: view).compactMap { $0 as? ShinTextField }
            .first { $0.textField.accessibilityIdentifier == "voiceSettings.\(field.rawValue)" }
    }

    /// The row index of a field, so tests can scroll it into view at AX sizes.
    public func fieldRow(_ field: VoiceSettingsField) -> IndexPath? {
        for (sectionIndex, entry) in tableSnapshot.enumerated() {
            for (row, value) in entry.rows.enumerated() {
                if case let .field(candidate) = value, candidate == field {
                    return IndexPath(row: row, section: sectionIndex)
                }
            }
        }
        return nil
    }

    public func scrollToFieldForTesting(_ field: VoiceSettingsField) {
        guard let indexPath = fieldRow(field) else { return }
        tableView.scrollToRow(at: indexPath, at: .middle, animated: false)
        tableView.layoutIfNeeded()
    }

    public func label(_ text: String) -> UILabel? {
        Self.descendants(of: view).compactMap { $0 as? UILabel }.first { $0.text == text }
    }

    private static func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func rebuildSegments() {
        engineSegments = [:]
        styleSegments = [:]
    }
}
#endif
