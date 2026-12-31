#if os(iOS)
import TerminalCore
import UIKit

/// Per-view state of the NR-49a wiring (links, paste, marked text), kept
/// in one object so `TerminalView` holds a single stored property for it.
@MainActor
final class TerminalWiringState {
    /// A multi-line paste is waiting for the user's decision.
    var pasteAsking = false
    /// The session a link preview runs through (`TerminalLinkInvocation`).
    var linkSourceID = ""
    var isLinkSourceAvailable: () -> Bool = { true }
    var onLinkAction: ((TerminalLinkActionResult) -> Void)?
    /// File links with their structure (#958 PR C); when nil, absolute paths fall back to `onLinkAction`.
    var onStructuredLinkAction: ((TerminalFileLinkRequest) -> Void)?
    /// The marked text last handed to the renderer, to skip repeats;
    /// `.none` when unknown (a new renderer).
    var lastMarked: MarkedTextPlacement?? = .some(nil)
}

struct MarkedTextPlacement: Equatable {
    var text: String
    var col: Int
    var row: Int
}

/// Link underlines drawn over the grid. Link ranges are found by
/// `TerminalBufferLinks` in absolute rows (scrollback + screen), at most
/// once per `scanDelay` while output keeps arriving; repositioning them for
/// a scroll is cheap and happens on every overlay update.
final class LinkUnderlineView: UIView {
    static let scanDelay: TimeInterval = 0.12
    /// While output streams, the scan waits for this quiet edge (#979 PW-B, P2-3b).
    static let streamingScanDelay: TimeInterval = 0.4
    /// ...but never longer than this after it was first asked for (about 1 Hz while output never stops).
    static let streamingMaxWait: TimeInterval = 1.0

    /// Absolute-row ranges of the links in and around the viewport; the
    /// end column is exclusive.
    var ranges: [SelectionRange] = []
    /// The drawn underlines, in the terminal view's coordinates.
    private(set) var underlineRects: [CGRect] = []
    /// Cancels the scan waiting to run; nil when none is.
    var scanTimer: (() -> Void)?
    /// Link scans run so far (NR-HITCH tests).
    var scanCount = 0
    private let shape = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = .clear
        layer.addSublayer(shape)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit { scanTimer?() }

    func show(_ rects: [CGRect], color: UIColor) {
        underlineRects = rects
        shape.frame = bounds
        let path = CGMutablePath()
        for rect in rects { path.addRect(rect) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.path = path
        shape.fillColor = color.cgColor
        CATransaction.commit()
    }
}

/// Converts between a link's exclusive end (`TerminalLink.bufferEnd`) and
/// the inclusive end of a terminal selection.
enum LinkSelection {
    static func range(of link: TerminalLink, cols: Int) -> SelectionRange? {
        guard let start = link.bufferStart, let end = link.bufferEnd else { return nil }
        let last = end.col > 0 ? CellPos(col: end.col - 1, row: end.row)
            : CellPos(col: max(cols - 1, 0), row: end.row - 1)
        return SelectionRange(start: start, end: last)
    }

    /// The selection in reading order.
    static func ordered(_ range: SelectionRange) -> SelectionRange {
        (range.end.row, range.end.col) < (range.start.row, range.start.col)
            ? SelectionRange(start: range.end, end: range.start) : range
    }
}
#endif
