import CoreGraphics
import Foundation
import ShinL10n
import TerminalCore

/// One custom VoiceOver action on a row element: "Open link: <host>".
public struct TerminalRowLinkAction: Equatable {
    public var title: String
    public var url: URL?
    public var filePath: String?

    public init(title: String, url: URL? = nil, filePath: String? = nil) {
        self.title = title
        self.url = url
        self.filePath = filePath
    }
}

/// The platform-neutral description of one visible row's accessibility
/// element. `TerminalView` turns these into `UIAccessibilityElement`s;
/// `frame` is in the terminal view's coordinates.
public struct TerminalRowAccessibilitySpec: Equatable {
    /// Row in buffer coordinates (scrollback + viewport).
    public var bufferRow: Int
    /// Row in viewport coordinates (0 at the top).
    public var viewRow: Int
    /// Row text with trailing spaces trimmed; "blank" for an empty row.
    public var label: String
    public var frame: CGRect
    public var isSelected: Bool
    /// At most 3, one per detected link on the row.
    public var linkActions: [TerminalRowLinkAction]

    public init(bufferRow: Int, viewRow: Int, label: String, frame: CGRect,
                isSelected: Bool, linkActions: [TerminalRowLinkAction]) {
        self.bufferRow = bufferRow
        self.viewRow = viewRow
        self.label = label
        self.frame = frame
        self.isSelected = isSelected
        self.linkActions = linkActions
    }
}

/// Everything a refresh needs to decide whether the row elements must be
/// rebuilt. Geometry is in points, in the terminal view's coordinates
/// (origin = the grid's top-left corner, inRowOffset = sub-row scroll).
public struct TerminalRowAccessibilityInput: Equatable {
    public var viewportTopRow: Int
    public var visibleRows: Int
    public var cols: Int
    public var cellWidth: Double
    public var cellHeight: Double
    public var originX: Double
    public var originY: Double
    public var inRowOffset: Double
    public var selection: SelectionRange?
    /// Buffer rows the terminal reported dirty since the last capture.
    public var dirtyBufferRows: Set<Int>
    /// Total buffer rows (scrollback + viewport). A decrease means the
    /// scrollback trimmed or reset and buffer indices shifted.
    public var bufferRowCount: Int

    public init(viewportTopRow: Int, visibleRows: Int, cols: Int,
                cellWidth: Double, cellHeight: Double, originX: Double, originY: Double,
                inRowOffset: Double, selection: SelectionRange?,
                dirtyBufferRows: Set<Int>, bufferRowCount: Int) {
        self.viewportTopRow = viewportTopRow
        self.visibleRows = visibleRows
        self.cols = cols
        self.cellWidth = cellWidth
        self.cellHeight = cellHeight
        self.originX = originX
        self.originY = originY
        self.inRowOffset = inRowOffset
        self.selection = selection
        self.dirtyBufferRows = dirtyBufferRows
        self.bufferRowCount = bufferRowCount
    }
}

/// Caches the per-row labels and link actions, and rebuilds the element
/// list only when the viewport, the geometry, the selection, or a dirty
/// row inside the viewport changed. A frame with no dirty rows in view
/// never rebuilds (NR-20 perf criterion). Row labels come from
/// `Terminal.rowText(_:)` with trailing spaces trimmed; links from the
/// existing `TerminalLinkDetector`.
public final class TerminalRowAccessibilityCache {
    private let rowText: (Int) -> String
    private let links: (Int, String) -> [TerminalLink]

    public private(set) var specs: [TerminalRowAccessibilitySpec] = []
    /// Text of rows that already had a label and changed on this refresh,
    /// joined by newlines. Nil when nothing new arrived (or first build).
    public private(set) var lastNewOutputText: String?
    /// How many times the element list was rebuilt. Tests assert this
    /// stays put on a clean frame.
    public private(set) var rebuildCount = 0
    /// Total `rowText` fetches performed (diagnostics/tests).
    public private(set) var rowTextCallCount = 0
    /// Rows currently held in the text cache (bounded, see `prune`).
    public var cachedRowCount: Int { textByBufferRow.count }

    private var signature: TerminalRowAccessibilityInput?
    private var lastBufferRowCount: Int?
    /// Bottom buffer row of the previous rebuild's viewport; rows below
    /// it are new output even when they never had cached text.
    private var lastViewportBottom: Int?
    private var textByBufferRow: [Int: String] = [:]
    private var linksByBufferRow: [Int: [TerminalRowLinkAction]] = [:]

    /// A cache reading a live terminal: buffer rows are TerminalCore's
    /// (scrollback + viewport), and only rows with link-shaped text pay
    /// for the detector's regexes.
    /// When VoiceOver is off, `refresh` does no row work at all (no
    /// rowText fetches, no detector runs) — the per-frame call from the
    /// view is then one closure call. Injectable for tests; the view
    /// wires `UIAccessibility.isVoiceOverRunning`.
    public var isVoiceOverRunning: () -> Bool = { true }

    public convenience init(terminal: Terminal, isVoiceOverRunning: @escaping () -> Bool = { true }) {
        self.init(
            rowText: { row in (try? terminal.rowText(row)) ?? "" },
            links: { _, text in
                guard text.contains("://") || text.contains("www.") || text.contains("mailto:") || text.contains("/") else {
                    return []
                }
                return TerminalLinkDetector.links(in: text)
            })
        self.isVoiceOverRunning = isVoiceOverRunning
    }

    public init(rowText: @escaping (Int) -> String,
                links: @escaping (Int, String) -> [TerminalLink]) {
        self.rowText = rowText
        self.links = links
    }

    /// The VoiceOver value for a selection: "N characters selected", or
    /// nil when nothing is selected.
    public static func accessibilityValue(selectedCharacterCount: Int) -> String? {
        guard selectedCharacterCount > 0 else { return nil }
        return L10n.TerminalKit.charactersSelected(selectedCharacterCount)
    }

    /// Row label from raw row text: trailing spaces trimmed, empty rows
    /// are "blank".
    public static func label(forRowText text: String) -> String {
        var trimmed = text
        while trimmed.last == " " { trimmed.removeLast() }
        return trimmed.isEmpty ? "blank" : trimmed
    }

    /// Builds (or reuses) the element specs for the input's viewport.
    @discardableResult
    public func refresh(_ input: TerminalRowAccessibilityInput) -> [TerminalRowAccessibilitySpec] {
        guard isVoiceOverRunning() else {
            lastNewOutputText = nil
            return specs
        }
        if let lastBufferRowCount, input.bufferRowCount < lastBufferRowCount {
            // Scrollback trimmed or reset: buffer indices shifted, so
            // every cached row now names different content. Drop all.
            textByBufferRow.removeAll()
            linksByBufferRow.removeAll()
            lastViewportBottom = nil
            signature = nil
        }
        lastBufferRowCount = input.bufferRowCount
        let visible = Set(input.viewportTopRow ..< input.viewportTopRow + max(input.visibleRows, 0))
        let dirtyInView = !input.dirtyBufferRows.isDisjoint(with: visible)
        var comparable = input
        comparable.dirtyBufferRows = []
        comparable.bufferRowCount = 0
        guard !specs.isEmpty, signature == comparable, !dirtyInView else {
            rebuild(input)
            return specs
        }
        lastNewOutputText = nil
        return specs
    }

    private func rebuild(_ input: TerminalRowAccessibilityInput) {
        rebuildCount += 1
        let previousBottom = lastViewportBottom
        var newOutput: [String] = []
        var result: [TerminalRowAccessibilitySpec] = []
        result.reserveCapacity(max(input.visibleRows, 0))
        for viewRow in 0 ..< max(input.visibleRows, 0) {
            let bufferRow = input.viewportTopRow + viewRow
            let hadText = textByBufferRow[bufferRow] != nil
            if !hadText || input.dirtyBufferRows.contains(bufferRow) {
                let previous = textByBufferRow[bufferRow]
                rowTextCallCount += 1
                let text = Self.trimmed(rowText(bufferRow))
                textByBufferRow[bufferRow] = text
                linksByBufferRow[bufferRow] = Self.linkActions(for: text, links: links(bufferRow, text))
                let changed = hadText && previous != text
                let belowOldBottom = previousBottom != nil && bufferRow > previousBottom!
                if (changed || belowOldBottom), !text.isEmpty {
                    newOutput.append(text)
                }
            }
            let text = textByBufferRow[bufferRow] ?? ""
            result.append(TerminalRowAccessibilitySpec(
                bufferRow: bufferRow,
                viewRow: viewRow,
                label: text.isEmpty ? "blank" : text,
                frame: CGRect(x: input.originX,
                              y: input.originY + Double(viewRow) * input.cellHeight - input.inRowOffset,
                              width: Double(max(input.cols, 0)) * input.cellWidth,
                              height: input.cellHeight),
                isSelected: Self.isSelected(bufferRow: bufferRow, selection: input.selection),
                linkActions: linksByBufferRow[bufferRow] ?? []))
        }
        specs = result
        var stored = input
        stored.dirtyBufferRows = []
        stored.bufferRowCount = 0
        signature = stored
        lastNewOutputText = newOutput.isEmpty ? nil : newOutput.joined(separator: "\n")
        if input.visibleRows > 0 {
            lastViewportBottom = input.viewportTopRow + input.visibleRows - 1
        }
        prune(input)
    }

    /// Keeps only the visible rows plus one screen of margin (half a
    /// screen each side), so the caches stay ≤ 2 × visible rows no
    /// matter how much output the terminal scrolls through.
    private func prune(_ input: TerminalRowAccessibilityInput) {
        let rows = max(input.visibleRows, 0)
        let lower = max(0, input.viewportTopRow - rows / 2)
        let upper = input.viewportTopRow + rows + (rows - rows / 2)
        textByBufferRow = textByBufferRow.filter { $0.key >= lower && $0.key < upper }
        linksByBufferRow = linksByBufferRow.filter { $0.key >= lower && $0.key < upper }
    }

    private static func trimmed(_ text: String) -> String {
        var result = text
        while result.last == " " { result.removeLast() }
        return result
    }

    private static func isSelected(bufferRow: Int, selection: SelectionRange?) -> Bool {
        guard let selection else { return false }
        let first = min(selection.start.row, selection.end.row)
        let last = max(selection.start.row, selection.end.row)
        return bufferRow >= first && bufferRow <= last
    }

    private static func linkActions(for text: String, links: [TerminalLink]) -> [TerminalRowLinkAction] {
        links.prefix(3).map { link in
            if let path = link.filePath ?? link.showInFilesPath {
                return TerminalRowLinkAction(
                    title: L10n.TerminalKit.openFileNamed((path as NSString).lastPathComponent),
                    url: link.uri, filePath: link.filePath ?? path)
            }
            let host = link.uri?.host ?? link.uri?.absoluteString ?? link.text
            return TerminalRowLinkAction(title: L10n.TerminalKit.openLinkNamed(host), url: link.uri, filePath: link.filePath)
        }
    }
}
