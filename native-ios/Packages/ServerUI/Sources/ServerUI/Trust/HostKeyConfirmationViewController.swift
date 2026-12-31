import ShinL10n
#if canImport(UIKit)
import ShinConnect
import ShinDesign
import ShinKit
import UIKit

@MainActor
public final class HostKeyConfirmationViewController: UIViewController, UITableViewDataSource, UITableViewDelegate,
    SheetOwnsHeader {
    public let theme: ShinTheme
    public let model: HostKeyConfirmationModel
    public let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let onTrust: () -> Void
    private let onReject: () -> Void

    private enum Section: CaseIterable {
        case header
        case host
        case presented
        case previous
        case note

        var title: String? {
            switch self {
            case .header: return nil
            case .host: return L10n.Server.hostLabel
            case .presented: return L10n.Server.presentedNow
            case .previous: return L10n.Server.previouslyTrusted
            case .note: return nil
            }
        }
    }

    private var actionsBar: ServerAdaptiveButtonBar?

    /// The page's first card is its title, and Trust/Reject are its only answers: no bar above it (#755).
    public var sheetOwnsHeader: Bool { true }

    /// Where a copied fingerprint goes (the pasteboard; tests replace it).
    public var copyText: (String) -> Void = { UIPasteboard.general.string = $0 }

    /// The rows that show a fingerprint: long press copies it, to compare with what the computer prints.
    public var fingerprintRows: [IndexPath] {
        sections.enumerated().compactMap { index, section in
            section == .presented || section == .previous ? IndexPath(row: 0, section: index) : nil
        }
    }

    private func fingerprint(at indexPath: IndexPath) -> String? {
        guard sections.indices.contains(indexPath.section), indexPath.row == 0 else { return nil }
        switch sections[indexPath.section] {
        case .presented: return model.fingerprint
        case .previous: return model.previousFingerprint
        case .header, .host, .note: return nil
        }
    }

    public func copyActionTitles(at indexPath: IndexPath) -> [String] {
        fingerprint(at: indexPath) == nil ? [] : ["Copy Fingerprint"]
    }

    public func copyFingerprint(at indexPath: IndexPath) {
        guard let fingerprint = fingerprint(at: indexPath) else { return }
        copyText(fingerprint)
        UIAccessibility.post(notification: .announcement, argument: L10n.Server.fingerprintCopied)
    }

    public func tableView(
        _ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard fingerprint(at: indexPath) != nil else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            UIMenu(children: [
                UIAction(title: L10n.Server.copyFingerprint, image: UIImage(systemName: "doc.on.doc")) { _ in
                    self?.copyFingerprint(at: indexPath)
                },
            ])
        }
    }

    private var sections: [Section] {
        var result: [Section] = [.header, .host, .presented]
        if model.previousFingerprint != nil { result.append(.previous) }
        if !model.noteText.isEmpty { result.append(.note) }
        return result
    }

    public init(theme: ShinTheme, model: HostKeyConfirmationModel, onTrust: @escaping () -> Void, onReject: @escaping () -> Void) {
        self.theme = theme
        self.model = model
        self.onTrust = onTrust
        self.onReject = onReject
        super.init(nibName: nil, bundle: nil)
        // R7b: only Trust or Reject answer. On iPad the page is a form sheet; a stray tap outside it (or a swipe)
        // dismissed it, and the app read that as Reject (B round-03 run2).
        isModalInPresentation = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.groupedListBackground.uiColor
        ServerDesign.configureGroupedTable(tableView, theme: theme, id: "trust-page.table")
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "trust-page.cell")
        tableView.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: "trust-page.header")
        view.addSubview(tableView)

        var buttons: [UIView] = []
        if model.showsTrustButton {
            let reject = ServerDesign.secondaryButton(theme: theme, title: L10n.Server.reject, id: "trust-page.reject") { [weak self] in
                self?.onReject()
            }
            let trust = ServerDesign.primaryButton(theme: theme, title: L10n.Server.trust, id: "trust-page.trust") { [weak self] in
                self?.onTrust()
            }
            buttons = [reject, trust]
        } else {
            let understood = ServerDesign.secondaryButton(theme: theme, title: L10n.Server.understood, id: "trust-page.reject") {
                [weak self] in self?.onReject()
            }
            buttons = [understood]
        }
        let actions = ServerAdaptiveButtonBar(buttons: buttons, spacing: CGFloat(ShinSpacing.md))
        actionsBar = actions
        view.addSubview(actions)
        let guide = view.safeAreaLayoutGuide
        ServerDesign.constrainReadableWidth(actions, to: guide)
        NSLayoutConstraint.activate([
            actions.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -CGFloat(ShinSpacing.md)),
        ])
        ServerDesign.pinGroupedTable(
            tableView, in: self, theme: theme, bottom: actions.topAnchor, maxWidth: CGFloat(ShinLayout.readableWidth))
    }

    public func numberOfSections(in tableView: UITableView) -> Int { sections.count }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch sections[section] {
        case .header, .presented, .previous, .note: return 1
        case .host: return 2
        }
    }


    public func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let kind = sections[section]
        guard let title = kind.title else { return nil }
        guard let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: "trust-page.header") else { return nil }
        let id: String
        switch kind {
        case .presented: id = "trust-page.presented-label"
        case .previous: id = "trust-page.previous-label"
        default: id = "trust-page.section-header"
        }
        let label = ServerDesign.groupedHeaderFooterLabel(in: header, theme: theme, id: id)
        label.text = title
        return header
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let section = sections[indexPath.section]
        let cell = tableView.dequeueReusableCell(withIdentifier: "trust-page.cell", for: indexPath)
        let count = self.tableView(tableView, numberOfRowsInSection: indexPath.section)
        let position = GroupedCellPosition.at(row: indexPath.row, count: count)
        ServerDesign.configureCell(
            cell, theme: theme, id: "trust-page.cell.\(indexPath.section).\(indexPath.row)", position: position)
        switch section {
        case .header:
            let stack = UIStackView()
            stack.axis = .vertical
            stack.alignment = .center
            stack.spacing = CGFloat(ShinSpacing.sm)
            stack.translatesAutoresizingMaskIntoConstraints = false
            let symbolName = model.kind == .changedRefused ? "key.slash" : "key.horizontal"
            let symbolColor = model.kind == .changedRefused ? theme.warning
                : (model.kind == .newType ? theme.warning : theme.textSecondary)
            let symbol = ServerDesign.symbolView(
                symbolName, color: symbolColor, id: "trust-page.symbol", pointSize: 40)
            let title = ServerDesign.label(
                model.title, role: .title2, color: theme.text, id: "trust-page.title", alignment: .center)
            let explanation = ServerDesign.label(
                model.explanation, role: .body, color: theme.textSecondary, id: "trust-page.explanation", alignment: .center)
            stack.addArrangedSubview(symbol)
            stack.addArrangedSubview(title)
            stack.addArrangedSubview(explanation)
            cell.contentView.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: CGFloat(ShinSpacing.lg)),
                stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.lg)),
                stack.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
                stack.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
            ])
        case .host:
            let rowStack = UIStackView()
            rowStack.axis = .vertical
            rowStack.spacing = CGFloat(ShinSpacing.xs)
            rowStack.translatesAutoresizingMaskIntoConstraints = false
            let label = ServerDesign.label(
                indexPath.row == 0 ? model.hopLabel : L10n.Server.keyType,
                role: .footnote, color: theme.textSecondary)
            let value = ServerDesign.label(
                indexPath.row == 0 ? model.address : model.algorithm,
                role: indexPath.row == 0 ? .monoMeta : .body,
                color: theme.text, id: indexPath.row == 0 ? "trust-page.host" : "trust-page.type")
            rowStack.addArrangedSubview(label)
            rowStack.addArrangedSubview(value)
            cell.contentView.addSubview(rowStack)
            NSLayoutConstraint.activate([
                rowStack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: CGFloat(ShinSpacing.sm)),
                rowStack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
                rowStack.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
                rowStack.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
            ])
        case .presented:
            let fingerprint = ServerDesign.label(
                HostKeyFingerprintText.wrapped(model.fingerprint),
                role: .monoMeta, color: theme.text, id: "trust-page.fingerprint")
            fingerprint.isAccessibilityElement = true
            fingerprint.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(fingerprint)
            NSLayoutConstraint.activate([
                fingerprint.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: CGFloat(ShinSpacing.sm)),
                fingerprint.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
                fingerprint.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
                fingerprint.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
            ])
        case .previous:
            let stack = UIStackView()
            stack.axis = .vertical
            stack.spacing = CGFloat(ShinSpacing.xs)
            stack.translatesAutoresizingMaskIntoConstraints = false
            // A new key type shows the type that was trusted before; a same-type change has only a fingerprint.
            if let previousAlgorithm = model.previousAlgorithm {
                stack.addArrangedSubview(ServerDesign.label(L10n.Server.keyType, role: .footnote, color: theme.textSecondary))
                stack.addArrangedSubview(ServerDesign.label(
                    previousAlgorithm, role: .body, color: theme.text, id: "trust-page.previous-type"))
                stack.addArrangedSubview(ServerDesign.label(L10n.Server.keyFingerprint, role: .footnote, color: theme.textSecondary))
            }
            stack.addArrangedSubview(ServerDesign.label(
                HostKeyFingerprintText.wrapped(model.previousFingerprint ?? ""),
                role: .monoMeta, color: model.kind == .changedRefused ? theme.error : theme.warning,
                id: "trust-page.previous"))
            cell.contentView.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: CGFloat(ShinSpacing.sm)),
                stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
                stack.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
                stack.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
            ])
        case .note:
            let note = ServerDesign.label(
                model.noteText, role: .subheadline, color: theme.warning, id: "trust-page.note")
            note.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(note)
            NSLayoutConstraint.activate([
                note.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: CGFloat(ShinSpacing.sm)),
                note.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.sm)),
                note.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: CGFloat(ShinSpacing.lg)),
                note.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -CGFloat(ShinSpacing.lg)),
            ])
        }
        return cell
    }
}

@MainActor
public final class HostKeyTrustPrompter: HostKeyTrustPrompt {
    public typealias Presenter = @MainActor (HostKeyConfirmationModel) async -> HostKeyDecision

    private let presenter: Presenter

    public init(present: @escaping Presenter) {
        presenter = present
    }

    public func decide(_ question: HostKeyQuestion, note: KnownHostsNote) async -> HostKeyDecision {
        await presenter(HostKeyConfirmationModel(question: question, note: note))
    }
}
#endif
