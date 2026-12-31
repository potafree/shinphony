import CoreGraphics
import Foundation
import os

/// #941 PR A (final-plan §2.1): an always-on, zero-PII trace of the
/// spacebar-trackpad geometry and the arrow bytes the terminal sends, for
/// Gate G1 on an untethered TestFlight device.
///
/// It records only cursor geometry, gesture points/steps, terminal mode
/// flags and the hex of whole arrow/navigation sequences. Typed text,
/// marked text, pastes, titles, paths and screen contents are never
/// recorded: `navigationHex` returns nil unless *every* byte belongs to a
/// whitelisted arrow/navigation sequence. No `UserDefaults` (NR13): the
/// lines go to a bounded in-memory ring and to `os.Logger`
/// (`net.potafree.shinphony` / `terminal.input`).
///
/// Main thread only.
public final class FloatingCursorTrace {
    /// Where outgoing arrow bytes came from.
    public enum Source: String {
        case trackpad, keybar, hwkey, other
    }

    public static let capacity = 32
    private static let logger = Logger(subsystem: "net.potafree.shinphony", category: "terminal.input")
    private static let maxHexBytes = 48

    /// The newest `capacity` lines, oldest first.
    public private(set) var lines: [String] = []

    /// The source tag for bytes sent while `withSource` runs.
    private(set) var activeSource: Source?

    private struct Gesture {
        var updates = 0
        var suppressedUpdates = 0
        var clamped = 0
        var minPoint: CGPoint
        var maxPoint: CGPoint
        var h = 0
        var v = 0
        var queries = 0
    }

    private var gesture: Gesture?
    private var preBeginQueries = 0
    private var lastCaretLine: String?

    public init() {}

    func record(_ line: String) {
        lines.append(line)
        if lines.count > Self.capacity { lines.removeFirst(lines.count - Self.capacity) }
        Self.logger.notice("\(line, privacy: .public)")
    }

    /// Tags bytes sent inside `body` with `source` (outermost tag wins).
    func withSource<T>(_ source: Source, _ body: () -> T) -> T {
        let previous = activeSource
        activeSource = previous ?? source
        defer { activeSource = previous }
        return body()
    }

    // MARK: Caret queries

    /// A `caretRect(for:)` answer. Repeated identical answers are counted
    /// but recorded once per phase.
    func noteCaretQuery(result: CGRect, caretIsEmpty: Bool, bounds: CGRect, windowShiftRows: Int,
                        shownRows: Int, scrollOffset: Int, isFollowing: Bool, isAltScreen: Bool,
                        cursorVisibleMode: Bool, cursorCol: Int, cursorScreenRow: Int) {
        let phase: String
        if gesture != nil {
            gesture?.queries += 1
            phase = "gesture"
        } else {
            preBeginQueries += 1
            phase = "pre"
        }
        let line = "caret phase=\(phase) rect=\(Self.rect(result)) empty=\(Self.flag(caretIsEmpty))"
            + " bounds=\(Self.size(bounds)) shift=\(windowShiftRows) shown=\(shownRows) offset=\(scrollOffset)"
            + " follow=\(Self.flag(isFollowing)) alt=\(Self.flag(isAltScreen))"
            + " curVis=\(Self.flag(cursorVisibleMode)) col=\(cursorCol) row=\(cursorScreenRow)"
        guard line != lastCaretLine else { return }
        lastCaretLine = line
        record(line)
    }

    // MARK: Floating-cursor lifecycle

    func noteBegin(at point: CGPoint, bounds: CGRect, suppressed: Bool, frozenCaret: CGRect) {
        record("begin pt=\(Self.point(point)) bounds=\(Self.size(bounds)) suppressed=\(Self.flag(suppressed))"
            + " frozen=\(Self.rect(frozenCaret)) frozenEmpty=\(Self.flag(frozenCaret.isEmpty))"
            + " preQueries=\(preBeginQueries)")
        gesture = Gesture(minPoint: point, maxPoint: point)
        preBeginQueries = 0
        lastCaretLine = nil
    }

    func noteSuppressedUpdate() {
        gesture?.suppressedUpdates += 1
    }

    func noteUpdate(at point: CGPoint, bounds: CGRect, steps: (h: Int, v: Int), sent: Bool) {
        let clamped = point.x <= bounds.minX || point.y <= bounds.minY
            || point.x >= bounds.maxX || point.y >= bounds.maxY
        if var g = gesture {
            g.updates += 1
            g.minPoint = CGPoint(x: min(g.minPoint.x, point.x), y: min(g.minPoint.y, point.y))
            g.maxPoint = CGPoint(x: max(g.maxPoint.x, point.x), y: max(g.maxPoint.y, point.y))
            g.h += steps.h
            g.v += steps.v
            if clamped { g.clamped += 1 }
            gesture = g
        }
        guard steps.h != 0 || steps.v != 0 || clamped else { return }
        record("update pt=\(Self.point(point)) steps=(\(steps.h),\(steps.v)) clamped=\(Self.flag(clamped))"
            + " sent=\(Self.flag(sent))")
    }

    /// A third-party keyboard moved the selection (#941 PR B): offsets only, never text.
    func noteSelectionStep(delta: Int, steps: Int, sent: Bool) {
        record("selstep delta=\(delta) steps=\(steps) sent=\(Self.flag(sent))")
    }

    func noteEnd() {
        guard let g = gesture else {
            record("end without-begin")
            return
        }
        record("end updates=\(g.updates) min=\(Self.point(g.minPoint)) max=\(Self.point(g.maxPoint))"
            + " steps=(\(g.h),\(g.v)) clamped=\(g.clamped) suppressedUpdates=\(g.suppressedUpdates)"
            + " gestureQueries=\(g.queries)")
        gesture = nil
        lastCaretLine = nil
    }

    // MARK: Outgoing bytes

    /// Records `bytes` when they are entirely arrow/navigation sequences.
    func noteSend(_ bytes: [UInt8], decckm: Bool, isAltScreen: Bool) {
        guard let hex = Self.navigationHex(bytes) else { return }
        let shown = hex.count > Self.maxHexBytes * 2 ? String(hex.prefix(Self.maxHexBytes * 2)) + "…" : hex
        record("arrow src=\((activeSource ?? .other).rawValue) decckm=\(Self.flag(decckm))"
            + " alt=\(Self.flag(isAltScreen)) bytes=\(bytes.count) hex=\(shown)")
    }

    /// Lowercase hex of `bytes` when every byte belongs to a whitelisted
    /// arrow/navigation sequence, else nil:
    /// - `ESC [ params A|B|C|D|H|F` (params: digits, `;`, `:`)
    /// - `ESC O A|B|C|D|H|F` (DECCKM / SS3)
    /// - `ESC [ 1..6 [;mods] ~` (Home/Insert/Delete/End/PageUp/PageDown)
    /// Kitty CSI-u (`…u`) is rejected: it can carry a typed codepoint.
    public static func navigationHex(_ bytes: [UInt8]) -> String? {
        guard !bytes.isEmpty else { return nil }
        let esc: UInt8 = 0x1B, csi = UInt8(ascii: "["), ss3 = UInt8(ascii: "O")
        let finals = Set("ABCDHF".utf8)
        var i = 0
        while i < bytes.count {
            guard bytes[i] == esc, i + 2 < bytes.count else { return nil }
            let intro = bytes[i + 1]
            if intro == ss3 {
                guard finals.contains(bytes[i + 2]) else { return nil }
                i += 3
                continue
            }
            guard intro == csi else { return nil }
            var j = i + 2
            while j < bytes.count, isParam(bytes[j]) { j += 1 }
            guard j < bytes.count else { return nil }
            let params = bytes[(i + 2) ..< j]
            let final = bytes[j]
            if final == UInt8(ascii: "~") {
                guard let first = params.split(separator: UInt8(ascii: ";")).first, first.count == 1,
                      (UInt8(ascii: "1") ... UInt8(ascii: "6")).contains(first[first.startIndex])
                else { return nil }
            } else if !finals.contains(final) {
                return nil
            }
            i = j + 1
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func isParam(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(byte) || byte == UInt8(ascii: ";")
            || byte == UInt8(ascii: ":")
    }

    // MARK: Formatting

    private static func flag(_ value: Bool) -> String { value ? "1" : "0" }
    private static func num(_ value: CGFloat) -> String { String(format: "%.1f", Double(value)) }
    private static func point(_ p: CGPoint) -> String { "(\(num(p.x)),\(num(p.y)))" }
    private static func size(_ r: CGRect) -> String { "(\(Int(r.width))x\(Int(r.height)))" }
    private static func rect(_ r: CGRect) -> String {
        "(\(num(r.minX)),\(num(r.minY)),\(num(r.width)),\(num(r.height)))"
    }
}
