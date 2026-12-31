#if canImport(UIKit)
import Foundation
import ShinDesign
import ShinL10n
import ShinTrace
import UIKit

/// Support diagnostics (F2 #752): a standard grouped Settings page. The summary and the tap trace are two
/// groups with sentence-case headers; every action is a row, and its confirmation shows in that row.
@MainActor
public final class SupportDiagnosticsViewController: SettingsListViewController {
    public let diagnostics: SupportDiagnostics
    public let trace: TapTrace
    public let now: () -> Date
    public var onClose: (() -> Void)?
    public private(set) var selectedWindow: TapTraceWindow = .recent
    /// The items the last share sheet was built with; `UIActivityViewController` does not expose them.
    public private(set) var lastShareItems: [Any] = []

    public enum Row: String, Equatable {
        case summary, copySummary, clear, window, traceCount, copyTrace, exportTrace
    }

    /// What the last action reported, and the row that shows it.
    public private(set) var status: (row: Row, text: String, isError: Bool)?

    public static var summaryNote: String { L10n.Settings.Diagnostics.summaryNote }
    public static var traceNote: String { L10n.Settings.Diagnostics.traceNote }
    private static let sections: [[Row]] = [
        [.summary, .copySummary, .clear],
        [.window, .traceCount, .copyTrace, .exportTrace],
    ]

    private let copyText: (String) -> Void
    private let exportTrace: (String, String) throws -> URL
    private let presentShareSheetOverride: ((UIActivityViewController) -> Void)?
    private var exportBusy = false
    private let summaryView = UITextView()
    private let windowControl = UISegmentedControl()

    public init(
        theme: ShinTheme,
        diagnostics: SupportDiagnostics = SupportDiagnostics(),
        trace: TapTrace = TapTrace(),
        now: @escaping () -> Date = { Date() },
        copyText: @escaping (String) -> Void = { UIPasteboard.general.string = $0 },
        exportTrace: @escaping (String, String) throws -> URL = SupportDiagnosticsViewController.writeTrace,
        presentShareSheet: ((UIActivityViewController) -> Void)? = nil,
        onClose: (() -> Void)? = nil
    ) {
        self.diagnostics = diagnostics
        self.trace = trace
        self.now = now
        self.copyText = copyText
        self.exportTrace = exportTrace
        self.presentShareSheetOverride = presentShareSheet
        self.onClose = onClose
        super.init(theme: theme)
    }

    nonisolated public static func writeTrace(text: String, name: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("shinphony-support", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        try Data(text.utf8).write(to: url, options: .atomic)
        return url
    }

    public override func languageDidChange() {
        title = L10n.Settings.Diagnostics.title
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.Settings.Diagnostics.title
        navigationItem.largeTitleDisplayMode = .never
        view.accessibilityIdentifier = "support.page"
        tableView.accessibilityIdentifier = "support.scroll"
        SecurityPageStyle.installHeaderFooter(tableView, slug: "support")

        summaryView.accessibilityLabel = L10n.Settings.Diagnostics.summaryLabel
        summaryView.accessibilityIdentifier = "support.summary"
        summaryView.isEditable = false
        summaryView.isSelectable = true
        summaryView.isScrollEnabled = true
        summaryView.backgroundColor = .clear
        summaryView.textContainerInset = .zero
        summaryView.textContainer.lineFragmentPadding = 0
        summaryView.translatesAutoresizingMaskIntoConstraints = false

        for (index, window) in TapTraceWindow.allCases.enumerated() {
            windowControl.insertSegment(withTitle: window.label, at: index, animated: false)
        }
        windowControl.accessibilityIdentifier = "support.window"
        windowControl.accessibilityLabel = L10n.Settings.Diagnostics.timeWindow
        windowControl.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            let index = self.windowControl.selectedSegmentIndex
            guard TapTraceWindow.allCases.indices.contains(index) else { return }
            self.selectWindow(TapTraceWindow.allCases[index])
        }, for: .valueChanged)
        // The system segmented control keeps its text size and offers the Large Content Viewer at accessibility
        // sizes; scaling the titles cut "Last 24 h" off at 320pt.
        windowControl.showsLargeContentViewer = true
        windowControl.translatesAutoresizingMaskIntoConstraints = false

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in
            self.refreshContent()
        }
        refreshContent()
        installDoneIfModalRoot(identifier: "support.done") { [weak self] in self?.close() }
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        installDoneIfModalRoot(identifier: "support.done") { [weak self] in self?.close() }
    }

    private var category: UIContentSizeCategory { traitCollection.preferredContentSizeCategory }

    private var traceRecords: [TapTraceRecord] { selectedWindow.records(in: trace) }

    public var traceCountText: String {
        let records = traceRecords
        guard !records.isEmpty else { return L10n.Settings.Diagnostics.nothingRecorded }
        let taps = records.filter { $0.step == .tap }.count
        let tapText = taps == 1 ? L10n.Settings.Diagnostics.tapOne : L10n.Settings.Diagnostics.taps(taps)
        let stepText = records.count == 1 ? L10n.Settings.Diagnostics.stepOne : L10n.Settings.Diagnostics.steps(records.count)
        return "\(tapText) · \(stepText)"
    }

    private func refreshContent() {
        summaryView.text = diagnostics.summary(trace: trace, window: selectedWindow)
        summaryView.font = ShinTypography.font(for: .monoMeta, category: category)
        summaryView.textColor = theme.text.uiColor
        windowControl.selectedSegmentIndex = TapTraceWindow.allCases.firstIndex(of: selectedWindow) ?? 0
        tableView.reloadData()
    }

    private func setStatus(_ row: Row, _ text: String, isError: Bool = false) {
        status = (row, text, isError)
        refreshContent()
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    // MARK: table

    public override func numberOfSections(in tableView: UITableView) -> Int { Self.sections.count }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        Self.sections[section].count
    }

    public override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        groupedHeader(in: tableView, slug: "support", text: section == 0 ? L10n.Settings.Diagnostics.summaryHeader : L10n.Settings.Diagnostics.traceHeader)
    }

    public func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        groupedFooter(
            in: tableView, slug: "support", section: section, text: section == 0 ? Self.summaryNote : Self.traceNote)
    }

    private func accessory(for row: Row, symbol: String) -> RowAccessory {
        if let status, status.row == row, !status.isError { return .status(status.text) }
        return .symbol(symbol, identifier: "support.symbol.\(row.rawValue)")
    }

    private func errorNote(for row: Row) -> String? {
        guard let status, status.row == row, status.isError else { return nil }
        return status.text
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = Self.sections[indexPath.section][indexPath.row]
        let empty = traceRecords.isEmpty
        switch row {
        case .summary:
            let cell = rowCell(in: tableView, identifier: "support.summaryCell")
            embed(summaryView, in: cell)
            let font = ShinTypography.font(for: .monoMeta, category: category)
            let lines: CGFloat = category.isAccessibilityCategory ? 5 : 8
            let height = summaryView.heightAnchor.constraint(equalToConstant: ceil(font.lineHeight * lines))
            height.priority = UILayoutPriority(999)
            height.isActive = true
            return cell
        case .copySummary:
            return actionRow(
                in: tableView, identifier: "support.copySummary", title: L10n.Settings.Diagnostics.copySummary,
                accessory: accessory(for: row, symbol: "doc.on.doc"))
        case .clear:
            return actionRow(
                in: tableView, identifier: "support.clear", title: L10n.Settings.Diagnostics.clearSummary,
                accessory: accessory(for: row, symbol: "trash"), destructive: true)
        case .window:
            let cell = rowCell(in: tableView, identifier: "support.windowCell")
            embed(windowControl, in: cell)
            windowControl.heightAnchor.constraint(greaterThanOrEqualToConstant: 32).isActive = true
            return cell
        case .traceCount:
            let cell = textRow(
                in: tableView, identifier: "support.traceCount", text: traceCountText, color: theme.textSecondary)
            if !empty, var config = cell.contentConfiguration as? UIListContentConfiguration {
                config.textProperties.font = ShinTypography.font(for: .monoMeta, category: category)
                cell.contentConfiguration = config
            }
            return cell
        case .copyTrace:
            return actionRow(
                in: tableView, identifier: "support.copyTrace", title: L10n.Settings.Diagnostics.copyTrace,
                accessory: accessory(for: row, symbol: "doc.on.doc"), enabled: !empty)
        case .exportTrace:
            return actionRow(
                in: tableView, identifier: "support.exportTrace", title: L10n.Settings.Diagnostics.exportTrace,
                note: errorNote(for: row), noteIsError: true,
                accessory: accessory(for: row, symbol: "square.and.arrow.up"), enabled: !empty && !exportBusy)
        }
    }

    /// Pins a control inside the card at the row margins; the cell's own content view was cleared for it.
    private func embed(_ control: UIView, in cell: UITableViewCell) {
        control.removeFromSuperview()
        control.constraints.filter { $0.firstAttribute == .height && $0.secondItem == nil }.forEach { $0.isActive = false }
        cell.contentView.addSubview(control)
        cell.selectionStyle = .none
        let margins = cell.contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            control.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            control.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            control.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: CGFloat(ShinSpacing.md)),
            control.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -CGFloat(ShinSpacing.md)),
        ])
    }

    public func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        switch Self.sections[indexPath.section][indexPath.row] {
        case .summary, .window, .traceCount: return false
        case .copySummary, .clear: return true
        case .copyTrace: return !traceRecords.isEmpty
        case .exportTrace: return !traceRecords.isEmpty && !exportBusy
        }
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch Self.sections[indexPath.section][indexPath.row] {
        case .summary, .window, .traceCount: break
        case .copySummary: copySummary()
        case .clear: clearDiagnostics()
        case .copyTrace: copyTrace()
        case .exportTrace: startExport()
        }
    }

    // MARK: actions

    public func selectWindow(_ window: TapTraceWindow) {
        selectedWindow = window
        status = nil
        refreshContent()
    }

    private func copySummary() {
        copyText(diagnostics.summary(trace: trace, window: selectedWindow))
        setStatus(.copySummary, L10n.Common.copied)
    }

    private func copyTrace() {
        guard !traceRecords.isEmpty else { return }
        guard let text = try? TraceExporter.text(trace: trace, window: selectedWindow) else { return }
        copyText(text)
        setStatus(.copyTrace, L10n.Common.copied)
    }

    private func startExport() {
        guard !exportBusy, !traceRecords.isEmpty else { return }
        exportBusy = true
        status = nil
        refreshContent()
        let window = selectedWindow
        Task { @MainActor [weak self] in
            await self?.performExport(window: window)
        }
    }

    private func performExport(window: TapTraceWindow) async {
        defer {
            exportBusy = false
            refreshContent()
        }
        let name = tapTraceFileName(at: now()) + ".json"
        do {
            let text = try TraceExporter.text(trace: trace, window: window)
            let url = try exportTrace(text, name)
            status = nil
            share(traceFile: url)
        } catch {
            status = (.exportTrace, L10n.Settings.Diagnostics.saveFailed, true)
        }
    }

    /// The row a popover (iPad share sheet) points at.
    public var exportSourceView: UIView {
        tableView.visibleCells.first { $0.accessibilityIdentifier == "support.exportTrace" } ?? tableView
    }

    private func share(traceFile url: URL) {
        lastShareItems = [url]
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if traitCollection.horizontalSizeClass == .regular {
            sheet.modalPresentationStyle = .popover
        }
        if let popover = sheet.popoverPresentationController {
            let source = exportSourceView
            popover.sourceView = source
            popover.sourceRect = source.bounds
        }
        sheet.completionWithItemsHandler = { [weak self] _, completed, _, _ in
            try? FileManager.default.removeItem(at: url)
            Task { @MainActor [weak self] in
                guard let self else { return }
                if completed {
                    self.setStatus(.exportTrace, L10n.Settings.Diagnostics.shared)
                } else {
                    self.status = nil
                    self.refreshContent()
                }
            }
        }
        if let presentShareSheetOverride {
            presentShareSheetOverride(sheet)
        } else {
            present(sheet, animated: true)
        }
    }

    private func clearDiagnostics() {
        diagnostics.clear()
        setStatus(.clear, L10n.Settings.Diagnostics.cleared)
    }

    public func close() {
        let handled = onClose != nil
        onClose?()
        if let navigationController, navigationController.viewControllers.first !== self {
            navigationController.popViewController(animated: false)
        } else if !handled, presentingViewController != nil {
            dismiss(animated: true)
        }
    }
}
#endif
