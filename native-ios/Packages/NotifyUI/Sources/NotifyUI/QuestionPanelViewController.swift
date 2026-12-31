import ShinL10n
#if canImport(UIKit)
import ShinDesign
import UIKit

/// The agent's question as a native sheet (NR-67): the question and its
/// context first, then the answer choices as tinted action rows (never
/// filled buttons inside cells) and/or a free-text answer. Like a native
/// compose sheet, Cancel (leading, plain) leaves without sending and Send
/// (trailing, bold) submits the free text — disabled while the text is
/// empty or the pane cannot be answered; a choice row sends its option at
/// once. It follows the agent's tab live through `availability`:
/// connecting / unlock / reconnect say why it cannot answer yet and offer
/// to connect; elsewhere the choices are plain text to answer in the
/// terminal.
///
/// An answer is sent exactly once, through `onSend(eventId, answer)` —
/// NR-99 wires that to typing into the agent's pane (the Dart sheet's
/// `TaskQuestionAnswer.typeInto`), carrying the event id it belongs to.
/// Closing without answering sends nothing.
@MainActor
public final class QuestionPanelViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UITextViewDelegate {
    public let theme: ShinTheme
    public let question: TaskQuestion
    public private(set) var contextText: String?
    public private(set) var target: String
    public let eventId: String
    public let tableView: UITableView
    /// The live availability, re-read by `refreshAvailability()`.
    public private(set) var currentAvailability: QuestionAvailability

    private let availabilityProvider: () -> QuestionAvailability
    private let onSend: (String, TaskQuestionAnswer) -> Void
    private let onConnect: (() -> Void)?
    private let onCancel: (() -> Void)?
    private var didSend = false
    private var answerText = ""
    private var sendItem: UIBarButtonItem?
    private weak var placeholderLabel: UILabel?
    /// The free-text answer. One view for the page's life: a reload must not replace it (that would drop the
    /// keyboard and the caret), and the row grows with it as lines are typed.
    private let answerInput: UITextView = ShinContextTextView(inputContext: .agentPrompt)

    private enum Section: Equatable {
        case question
        case status
        case options
        case body
        case answer
    }

    private var onPane: Bool { currentAvailability != .elsewhere }
    /// Choices and free text can be sent only while answerable (and a
    /// multi-question body is never answered from here).
    private var panelAnswerable: Bool {
        currentAvailability == .answerable && !question.multiple
    }
    private var interactive: Bool { onPane && !question.multiple }

    private var answerHeaderText: String {
        question.options.isEmpty ? L10n.Notify.yourAnswer : L10n.Notify.yourOwnAnswer
    }

    private var statusText: String? {
        switch currentAvailability {
        case .connecting: return L10n.Notify.reconnectingTo(target)
        case .unlock: return L10n.Notify.unlockToAnswer
        case .reconnect: return L10n.Notify.notConnected
        case .answerable, .elsewhere: return nil
        }
    }

    private var actionText: String? {
        guard onConnect != nil else { return nil }
        switch currentAvailability {
        case .unlock: return L10n.Notify.unlock
        case .reconnect: return L10n.Common.reconnect
        default: return nil
        }
    }

    private var footerText: String? {
        if panelAnswerable { return L10n.Notify.answerTypedInto(target) }
        if currentAvailability == .elsewhere { return L10n.Notify.answerInTerminal }
        return nil
    }

    private var sections: [Section] {
        var result: [Section] = [.question]
        if statusText != nil || actionText != nil { result.append(.status) }
        if question.multiple {
            result.append(.body)
        } else if !question.options.isEmpty {
            result.append(.options)
        }
        if interactive { result.append(.answer) }
        return result
    }

    /// - Parameters:
    ///   - contextText: where the question came from (agent · session), shown
    ///     under the question; nil hides the row.
    ///   - target: names the pane an answer is typed into, for the footer.
    ///   - eventId: the push event this answer belongs to; carried to `onSend`.
    ///   - availability: the live state of the agent's tab (NR-99 supplies it
    ///     from the tab book; `refreshAvailability()` follows it).
    ///   - onSend: called once with the answer; NR-99 types it into the pane.
    ///   - onCancel: called by the Cancel bar button; nil dismisses the sheet.
    public init(
        theme: ShinTheme,
        question: TaskQuestion,
        contextText: String? = nil,
        target: String,
        eventId: String,
        availability: @escaping () -> QuestionAvailability,
        onSend: @escaping (String, TaskQuestionAnswer) -> Void,
        onConnect: (() -> Void)? = nil,
        onCancel: (() -> Void)? = nil
    ) {
        self.theme = theme
        self.question = question
        self.contextText = contextText
        self.target = target
        self.eventId = eventId
        availabilityProvider = availability
        currentAvailability = availability()
        self.onSend = onSend
        self.onConnect = onConnect
        self.onCancel = onCancel
        tableView = UITableView(frame: .zero, style: .insetGrouped)
        super.init(nibName: nil, bundle: nil)
        title = L10n.Notify.question
        navigationItem.title = L10n.Notify.question
        navigationItem.largeTitleDisplayMode = .never
        // Compose-sheet bar: Cancel leaves without sending; Send submits
        // the free text (choice rows send at once, no bar needed for them).
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: L10n.Common.cancel, style: .plain, target: self, action: #selector(cancelTapped))
        let send = UIBarButtonItem(title: L10n.Common.send, style: .done, target: self, action: #selector(sendTapped))
        sendItem = send
        navigationItem.rightBarButtonItem = send
        // F3b (A11): Cancel and Send are bar buttons; the bar must not minimize while the sheet scrolls.
        navigationItem.shinNeverMinimizeBar()
        refreshBarButtons()
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func cancelTapped() { activateCancel() }
    @objc private func sendTapped() { activateSend() }

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.groupedListBackground.uiColor

        NotifyStyle.configureGroupedTable(tableView, theme: theme, id: "question.table")
        // F3b (A11): the system hairline between the rows of a card (choices read as separate rows).
        tableView.separatorStyle = .singleLine
        tableView.separatorColor = theme.hairline.uiColor
        answerInput.accessibilityIdentifier = "question.text.input"
        answerInput.backgroundColor = .clear
        answerInput.isScrollEnabled = false
        answerInput.delegate = self
        answerInput.autocorrectionType = .no
        answerInput.smartQuotesType = .no
        answerInput.smartDashesType = .no
        answerInput.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "question.cell")
        tableView.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: "question.header")
        tableView.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: "question.footer")
        view.addSubview(tableView)
        NotifyStyle.pinGroupedTable(tableView, in: self, theme: theme)
        // F3b (A11): the list makes room for the keyboard, so the answer being typed is never under it.
        for name in [UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardWillHideNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)), name: name, object: nil)
        }
    }

    @objc private func keyboardChanged(_ note: Notification) {
        guard isViewLoaded else { return }
        var overlap: CGFloat = 0
        if note.name != UIResponder.keyboardWillHideNotification,
           let end = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue {
            let keyboard = view.convert(end, from: nil)
            overlap = max(0, tableView.frame.maxY - keyboard.minY)
        }
        guard tableView.contentInset.bottom != overlap else { return }
        tableView.contentInset.bottom = overlap
        tableView.verticalScrollIndicatorInsets.bottom = overlap
        if overlap > 0, answerInput.isFirstResponder, let range = answerInput.selectedTextRange {
            let caret = answerInput.convert(answerInput.caretRect(for: range.end), to: tableView)
            if caret.minY.isFinite { tableView.scrollRectToVisible(caret.insetBy(dx: 0, dy: -CGFloat(ShinSpacing.md)), animated: false) }
        }
    }

    /// Re-reads the agent tab's availability and refreshes every row: the
    /// panel becomes answerable the moment the tab connects, and read-only
    /// when the tab is no longer the agent's pane.
    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if isViewLoaded,
           traitCollection.preferredContentSizeCategory != previousTraitCollection?.preferredContentSizeCategory {
            tableView.reloadData()
        }
    }

    public func updateLabels(contextText: String?, target: String) {
        guard self.contextText != contextText || self.target != target else { return }
        self.contextText = contextText
        self.target = target
        guard isViewLoaded else { return }
        // Keep the answer input (and its selection) mounted; only the contexts and footers change.
        tableView.reloadSections(IndexSet(integer: 0), with: .none)
        if let status = sections.firstIndex(of: .status) {
            tableView.reloadSections(IndexSet(integer: status), with: .none)
        }
        if let footer = tableView.footerView(forSection: sections.count - 1) {
            footer.contentView.subviews.compactMap { $0 as? UILabel }.first?.text = footerText
        }
        UIView.performWithoutAnimation {
            tableView.beginUpdates()
            tableView.endUpdates()
        }
    }

    public func refreshAvailability() {
        let availability = availabilityProvider()
        guard currentAvailability != availability else { return }
        currentAvailability = availability
        refreshBarButtons()
        guard isViewLoaded else { return }
        tableView.reloadData()
    }

    /// Send is enabled only while an answer can be typed and there is text
    /// to send. Called on every availability or text change.
    public func refreshBarButtons() {
        if isViewLoaded, let input = findAnswerInput(in: view) {
            answerText = input.text ?? answerText
        }
        let enabled = panelAnswerable
            && !answerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        sendItem?.isEnabled = enabled
        sendItem?.style = enabled ? .done : .plain
        sendItem?.setTitleTextAttributes(
            [.foregroundColor: theme.text.withAlpha(0.42).uiColor], for: .disabled)
    }

    /// The Unlock / Reconnect action was tapped.
    public func activateConnect() {
        onConnect?()
    }

    /// Cancel: leaves without sending. NR-99's `onCancel` owns dismissal
    /// when supplied; the default dismisses the sheet itself.
    public func activateCancel() {
        if let onCancel {
            onCancel()
        } else {
            dismiss(animated: true)
        }
    }

    /// An option row was tapped: sends that option once, while answerable.
    public func activateOption(_ index: Int) {
        guard !didSend, panelAnswerable, question.options.indices.contains(index) else { return }
        didSend = true
        onSend(eventId, .option(index))
    }

    /// The Send bar button was tapped: sends the trimmed free text once,
    /// while answerable and non-empty.
    public func activateSend() {
        // Read the text view itself as well as the tracked text:
        // programmatic edits do not fire `textViewDidChange`.
        if let input = findAnswerInput(in: view) {
            answerText = input.text ?? answerText
        }
        let text = answerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !didSend, panelAnswerable, !text.isEmpty else { return }
        didSend = true
        onSend(eventId, .text(text))
    }

    public func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch sections[section] {
        case .question: return contextText == nil ? 1 : 2
        case .status: return actionText == nil ? 1 : 2
        case .options: return question.options.count
        case .body: return 1
        case .answer: return 1
        }
    }

    private func configureCell(
        _ cell: UITableViewCell, identifier: String, position: GroupedCellPosition = .single,
        selection: UITableViewCell.SelectionStyle = .none
    ) {
        NotifyStyle.configureCell(cell, theme: theme, id: identifier, position: position)
        cell.accessoryType = .none
        cell.accessoryView = nil
        cell.selectionStyle = selection
        // A reused cell goes back to a plain content view first (a list configuration owns its content view).
        cell.contentConfiguration = nil
        cell.contentView.subviews.forEach { $0.removeFromSuperview() }
    }

    private func textConfig(_ text: String, color: UIColor, role: ShinTextRole = .body) -> UIListContentConfiguration {
        var config = UIListContentConfiguration.cell()
        config.text = text
        config.textProperties.font = ShinTypography.font(for: role, category: traitCollection.preferredContentSizeCategory)
        config.textProperties.color = color
        config.textProperties.numberOfLines = 0
        return config
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "question.cell", for: indexPath)
        let section = sections[indexPath.section]
        let position = GroupedCellPosition.at(
            row: indexPath.row, count: self.tableView(tableView, numberOfRowsInSection: indexPath.section))
        switch section {
        case .question:
            if indexPath.row == 0 {
                var config = UIListContentConfiguration.cell()
                config.text = question.text
                config.textProperties.font = ShinTypography.font(for: .headline, category: traitCollection.preferredContentSizeCategory)
                config.textProperties.color = theme.text.uiColor
                config.textProperties.numberOfLines = 0
                configureCell(cell, identifier: "question.text-cell", position: position)
                cell.accessibilityLabel = question.text
                cell.contentConfiguration = config
            } else {
                var config = UIListContentConfiguration.cell()
                config.text = contextText
                config.textProperties.font = ShinTypography.font(for: .subheadline, category: traitCollection.preferredContentSizeCategory)
                config.textProperties.color = theme.textSecondary.uiColor
                config.textProperties.numberOfLines = 0
                configureCell(cell, identifier: "question.context-cell", position: position)
                cell.accessibilityLabel = contextText
                cell.contentConfiguration = config
            }
        case .status:
            if indexPath.row == 0 {
                configureCell(cell, identifier: "question.status-cell", position: position)
                let label = NotifyLabel(
                    statusText ?? "", role: .subheadline, color: theme.textSecondary, id: "question.status")
                label.translatesAutoresizingMaskIntoConstraints = false
                cell.contentView.addSubview(label)
                let inset = CGFloat(ShinSpacing.xl)
                NSLayoutConstraint.activate([
                    label.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: inset),
                    label.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -inset),
                    label.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: CGFloat(ShinSpacing.md)),
                    label.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.md)),
                ])
                cell.accessibilityLabel = statusText
            } else {
                configureCell(cell, identifier: "question.connect-cell", position: position, selection: .default)
                cell.accessibilityTraits = [.button]
                cell.accessibilityLabel = actionText
                cell.contentConfiguration = textConfig(actionText ?? "", color: theme.accent.uiColor)
            }
        case .options:
            let label = "\(indexPath.row + 1). \(question.options[indexPath.row])"
            configureCell(cell, identifier: "question.option.\(indexPath.row)", position: position)
            let color: UIColor
            var tappable = false
            if panelAnswerable {
                color = theme.accent.uiColor
                cell.selectionStyle = .default
                cell.accessibilityTraits = [.button]
                tappable = true
            } else if currentAvailability == .elsewhere {
                color = theme.text.uiColor
            } else {
                color = theme.textSecondary.uiColor
                cell.accessibilityTraits = [.button, .notEnabled]
            }
            cell.accessibilityLabel = label
            var config = textConfig(label, color: color)
            if tappable {
                // F3b (A11): in the monochrome palette the accent is the text colour, so a choice that sends at once
                // is told apart the way D3 tells a text action apart (600 weight) plus a trailing arrow.
                let category = traitCollection.preferredContentSizeCategory
                let body = ShinTypography.font(for: .body, category: category)
                config.textProperties.font = UIFont.systemFont(ofSize: body.pointSize, weight: .semibold)
                // The arrow stops growing at the largest standard size, so it leaves the row to the words.
                let arrowCategory = category.isAccessibilityCategory ? UIContentSizeCategory.extraExtraExtraLarge : category
                let arrow = UIImageView(image: UIImage(
                    systemName: "arrow.up.circle",
                    withConfiguration: UIImage.SymbolConfiguration(
                        font: ShinTypography.font(for: .body, category: arrowCategory))))
                arrow.tintColor = theme.textSecondary.uiColor
                arrow.accessibilityIdentifier = "question.option.arrow"
                arrow.sizeToFit()
                cell.accessoryView = arrow
            }
            cell.contentConfiguration = config
        case .body:
            configureCell(cell, identifier: "question.body-cell", position: position)
            cell.accessibilityLabel = question.body
            var config = UIListContentConfiguration.cell()
            config.text = question.body
            config.textProperties.font = ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory)
            config.textProperties.color = theme.text.uiColor
            config.textProperties.numberOfLines = 0
            cell.contentConfiguration = config
        case .answer:
            configureCell(cell, identifier: "question.input-cell", position: position)
            let input = answerInput
            input.removeFromSuperview()
            input.font = ShinTypography.font(for: .body, category: traitCollection.preferredContentSizeCategory)
            input.textColor = theme.text.uiColor
            input.isEditable = panelAnswerable
            if input.text != answerText, !input.isFirstResponder { input.text = answerText }
            input.accessibilityLabel = answerHeaderText
            cell.contentView.addSubview(input)

            let placeholder = NotifyLabel(
                L10n.Notify.typeAnAnswer, role: .body, color: theme.textTertiary, id: "question.text.placeholder")
            placeholder.isHidden = !answerText.isEmpty
            placeholder.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(placeholder)
            placeholderLabel = placeholder

            let inset = CGFloat(ShinSpacing.xl)
            NSLayoutConstraint.activate([
                input.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: inset - input.textContainerInset.left),
                input.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -inset + input.textContainerInset.right),
                input.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: CGFloat(ShinSpacing.md) - input.textContainerInset.top),
                input.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.md) + input.textContainerInset.bottom),
                input.heightAnchor.constraint(greaterThanOrEqualToConstant: max(CGFloat(ShinHitSize.touch),
                    ceil(input.font?.lineHeight ?? 0) + input.textContainerInset.top + input.textContainerInset.bottom)),
                placeholder.leadingAnchor.constraint(equalTo: input.leadingAnchor, constant: input.textContainerInset.left + 5),
                placeholder.topAnchor.constraint(equalTo: input.topAnchor, constant: input.textContainerInset.top),
                placeholder.trailingAnchor.constraint(lessThanOrEqualTo: input.trailingAnchor),
                placeholder.bottomAnchor.constraint(lessThanOrEqualTo: input.bottomAnchor, constant: -input.textContainerInset.bottom),
            ])
        }
        return cell
    }

    private func findAnswerInput(in root: UIView) -> UITextView? {
        answerInput.isDescendant(of: root) ? answerInput : nil
    }

    public func textViewDidChange(_ textView: UITextView) {
        answerText = textView.text ?? ""
        placeholderLabel?.isHidden = !answerText.isEmpty
        refreshBarButtons()
        // The row follows the text: no reload (the text view keeps the keyboard), only new heights.
        UIView.performWithoutAnimation {
            tableView.beginUpdates()
            tableView.endUpdates()
        }
        if let range = textView.selectedTextRange {
            let caret = textView.convert(textView.caretRect(for: range.end), to: tableView)
            if caret.minY.isFinite, caret.height.isFinite {
                tableView.scrollRectToVisible(caret.insetBy(dx: 0, dy: -CGFloat(ShinSpacing.md)), animated: false)
            }
        }
    }

    private func headerFooterLabel(in view: UITableViewHeaderFooterView, identifier: String) -> UILabel {
        view.contentView.subviews.forEach { $0.removeFromSuperview() }
        view.contentView.backgroundColor = .clear
        let label = NotifyLabel("", role: .footnote, color: theme.textSecondary, id: identifier)
        label.translatesAutoresizingMaskIntoConstraints = false
        view.contentView.addSubview(label)
        let inset = CGFloat(ShinSpacing.xl)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: view.contentView.leadingAnchor, constant: inset),
            label.trailingAnchor.constraint(equalTo: view.contentView.trailingAnchor, constant: -inset),
            label.topAnchor.constraint(equalTo: view.contentView.topAnchor, constant: CGFloat(ShinSpacing.sm)),
            label.bottomAnchor.constraint(equalTo: view.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
        ])
        return label
    }

    private func supplementaryHeight(_ text: String, in tableView: UITableView) -> CGFloat {
        let font = ShinTypography.font(for: .footnote, category: traitCollection.preferredContentSizeCategory)
        let width = max(1, tableView.bounds.width - 2 * (CGFloat(ShinSpacing.xl) + 16))
        let height = (text as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil).height
        return ceil(height) + 2 * CGFloat(ShinSpacing.sm)
    }

    public func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        sections[section] == .answer ? supplementaryHeight(answerHeaderText, in: tableView) : UITableView.automaticDimension
    }

    public func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        guard section == sections.count - 1, let footerText else { return UITableView.automaticDimension }
        return supplementaryHeight(footerText, in: tableView)
    }

    public func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard sections[section] == .answer else { return nil }
        guard let view = tableView.dequeueReusableHeaderFooterView(withIdentifier: "question.header") else { return nil }
        let label = headerFooterLabel(in: view, identifier: "question.answer-header")
        label.text = answerHeaderText
        return view
    }

    public func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard section == sections.count - 1, let footerText else { return nil }
        guard let view = tableView.dequeueReusableHeaderFooterView(withIdentifier: "question.footer") else { return nil }
        let label = headerFooterLabel(in: view, identifier: "question.footer")
        label.text = footerText
        return view
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch sections[indexPath.section] {
        case .options: activateOption(indexPath.row)
        case .status: if indexPath.row == 1 { activateConnect() }
        case .question, .body, .answer: break
        }
    }
}
#endif
