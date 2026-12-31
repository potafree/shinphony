import Compression
import Foundation

/// S6: a local snapshot of a tmux pane's history.
/// Port of lib/src/terminal_tmux_history.dart.
///
/// One `capture-pane` round trip per sync or page over the existing sideband,
/// rendered by the caller in a local read-only terminal model, so a scroll
/// gesture never waits for the remote. Nothing here talks to tmux or to the
/// server: the command text, its parser and the merge are pure so they can be
/// tested on their own.
public enum TmuxHistory {
    /// History rows per older page.
    public static let pageLines = 1000

    /// History rows a cold sync brings: enough that reading back 1000 lines
    /// from the bottom never reaches the top (and so never fetches), ~12 KB
    /// gzipped.
    public static let coldLines = 2000

    /// Snapshot memory cap per session. Older pages are dropped once a
    /// snapshot would hold more than this many lines of history.
    public static let maxLines = 20000

    public static let infoMarker = "__SHINPHONY_HISTORY_INFO__"
    public static let skipMarker = "__SHINPHONY_HISTORY_SKIP__"
    /// Marks a sync command (cold page 0 or incremental refresh).
    public static let syncMarker = "__SHINPHONY_HISTORY_SYNC__"
    /// Marks a command for an older page above a snapshot.
    public static let pageMarker = "__SHINPHONY_HISTORY_PAGE__"
    /// `ROWS <count> full|incr|page`: history rows that follow.
    public static let rowsMarker = "__SHINPHONY_HISTORY_ROWS__"
    /// The visible screen follows this line.
    public static let screenMarker = "__SHINPHONY_HISTORY_SCREEN__"
    /// The rest of the answer is base64 of a gzip stream.
    public static let gzipMarker = "__SHINPHONY_HISTORY_GZ__"

    /// History rows an incremental refresh re-reads above the new ones, so the
    /// client can find where the cached history ends.
    public static let syncOverlap = 8

    /// A first (cold) fetch may take this long on a weak link before the
    /// gesture gives up and falls back. The caller applies the timeout; the
    /// gesture shows "Loading history…" meanwhile and never steps the remote.
    public static let syncTimeout: TimeInterval = 12

    /// When a first fetch says this pane must keep today's path (several panes,
    /// an owned copy-mode, no history), do not probe again for this long.
    public static let ineligibleCooldown: TimeInterval = 4

    /// Scrolling this close to the bottom is "back to live".
    public static let bottomSlack = 1.0

    /// Warm-up waits for this much quiet output before refreshing the cache.
    public static let warmQuiet: TimeInterval = 1.5

    /// Constant output (an agent's spinner) still refreshes this often at most.
    public static let warmMaxWait: TimeInterval = 10

    /// At most one warm-up refresh per session in this window.
    public static let warmMinInterval: TimeInterval = 10

    /// A pane that cannot use the snapshot is not warmed again for this long.
    public static let warmIneligibleBackoff: TimeInterval = 60

    /// The quiet-output delay before a warm-up refresh, capped by `warmMaxWait`
    /// from the first change (so a spinner still gets one).
    public static func warmupDelay(firstChange: Date, now: Date) -> TimeInterval {
        let deadline = firstChange.addingTimeInterval(warmMaxWait)
        let target = min(now.addingTimeInterval(warmQuiet), deadline)
        return max(0, target.timeIntervalSince(now))
    }

    // MARK: - local model guard

    /// Defends the local model: `-e` emits SGR only, but anything else in the
    /// capture is dropped rather than executed. Tabs survive as layout; other
    /// C0 controls do not, so a stray `\r`/bell cannot rewrite a row.
    public static func stripNonSGR(_ line: String) -> String {
        let bytes = Array(line.utf8)
        // Fast path: pure printable ASCII/UTF-8 without escapes or controls.
        if !bytes.contains(where: { $0 == 0x1b || $0 == 0x09 || $0 < 0x20 || $0 == 0x7f }) {
            return line
        }
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 0x1b {
                let next = index + 1
                guard next < bytes.count else { index = bytes.count; continue }
                if bytes[next] == 0x5b {  // ESC [ : CSI
                    var cursor = next + 1
                    // Parameters 0x30-0x3f, intermediates 0x20-0x2f, final 0x40-0x7e.
                    while cursor < bytes.count, (0x30...0x3f).contains(bytes[cursor]) {
                        cursor += 1
                    }
                    while cursor < bytes.count, (0x20...0x2f).contains(bytes[cursor]) {
                        cursor += 1
                    }
                    guard cursor < bytes.count, (0x40...0x7e).contains(bytes[cursor]) else {
                        index = bytes.count
                        continue
                    }
                    if bytes[cursor] == 0x6d {  // 'm': keep SGR, including params
                        out.append(contentsOf: bytes[index..<(cursor + 1)])
                    }
                    index = cursor + 1
                    continue
                }
                if bytes[next] == 0x5d {  // ESC ] : OSC, ends at BEL or ESC \
                    var cursor = next + 1
                    while cursor < bytes.count {
                        if bytes[cursor] == 0x07 {
                            cursor += 1
                            break
                        }
                        if bytes[cursor] == 0x1b, cursor + 1 < bytes.count,
                           bytes[cursor + 1] == 0x5c {
                            cursor += 2
                            break
                        }
                        cursor += 1
                    }
                    index = cursor
                    continue
                }
                // Other escape sequences: ESC plus one byte in 0x40-0x5f.
                index = next + 1
                continue
            }
            if byte == 0x09 {
                out.append(contentsOf: [UInt8](repeating: 0x20, count: 8))
                index += 1
                continue
            }
            if byte < 0x20 || byte == 0x7f {
                index += 1
                continue
            }
            out.append(byte)
            index += 1
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static let sgr = try! NSRegularExpression(pattern: "\u{1b}\\[[0-9;:]*m")

    static func withoutSGR(_ line: String) -> String {
        guard line.contains("\u{1b}") else { return line }
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        return sgr.stringByReplacingMatches(
            in: line, options: [], range: range, withTemplate: "")
    }

    // MARK: - gesture gate

    /// Whether a scroll-up may try the local history snapshot instead of
    /// today's sideband or native-wheel path. Remote facts (pane count, zoom,
    /// copy-mode, history size) arrive with the first fetch; this checks only
    /// local state.
    public static func gestureEligible(_ environment: TmuxHistoryEnvironment) -> Bool {
        if !environment.connected || !environment.tmuxDetected { return false }
        if !environment.sidebandAvailable || environment.sidebandCoolingDown { return false }
        if environment.selectionActive || environment.ineligibleCoolingDown { return false }
        // A mouse-aware full-screen app inside tmux keeps the native wheel: it
        // wants the wheel itself, and its alt screen has no scrollback.
        if environment.alternateScreen && environment.mouseReportScroll { return false }
        return environment.usesSideband || environment.usesNativeWheel
    }

    // MARK: - commands

    private static func infoAndGuard() -> String {
        "info=$(tmux display-message -p -t \"$pane_id\" "
            + "\"#{window_panes} #{window_zoomed_flag} #{pane_in_mode} "
            + "#{history_size} #{pane_height}\" 2>/dev/null); "
            + "printf '\(infoMarker)%s\\n' \"$info\"; "
            + "panes=${info%% *}; rest=${info#* }; "
            + "zoomed=${rest%% *}; rest=${rest#* }; "
            + "mode=${rest%% *}; rest=${rest#* }; "
            + "hsize=${rest%% *}; "
            + "if [ -z \"$info\" ]; then exit 1; fi; "
    }

    /// Wraps `body` so its output travels gzip-compressed and base64-encoded
    /// when the host has both tools, and plain otherwise. The body runs in a
    /// subshell, so its `exit` ends only the capture.
    private static func wire(_ body: String, compress: Bool) -> String {
        if !compress { return TmuxSideband.pathPreamble + "( " + body + ")" }
        return TmuxSideband.pathPreamble
            + "if command -v gzip >/dev/null 2>&1 && "
            + "command -v base64 >/dev/null 2>&1; then "
            + "printf '\(gzipMarker)\\n'; "
            + "( \(body)) 2>/dev/null | gzip -c | base64; "
            + "else ( \(body)); fi"
    }

    /// One round trip that brings a snapshot up to date.
    ///
    /// `sinceHistorySize` is the pane's `history_size` at the last sync, or nil
    /// for a cold fetch. The host computes how many rows were added since then
    /// and sends only those plus `syncOverlap` rows above them (`incr`); with
    /// no usable base (cold, history cleared, or more than a page added) it
    /// sends the newest `coldLines` rows (`full`). The visible screen follows
    /// either way.
    public static func syncCommand(
        currentTty: String?,
        statusContext: TmuxStatusContext?,
        sinceHistorySize: Int?,
        compress: Bool = true
    ) -> String? {
        guard let paneLookup = TmuxSideband.activePaneLookupCommand(
            currentTty: currentTty, statusContext: statusContext),
              !paneLookup.isEmpty
        else { return nil }
        let since = sinceHistorySize ?? -1
        let body = paneLookup
            + "if [ -z \"$pane_id\" ]; then exit 1; fi; "
            + ": \(syncMarker); "
            + "since=\(since); overlap=\(syncOverlap); "
            + "page=\(coldLines); "
            + infoAndGuard()
            + "if [ \"$panes\" != \"1\" ] && [ \"$zoomed\" != \"1\" ]; then "
            + "printf '\(skipMarker) panes\\n'; exit 0; fi; "
            + "if [ \"$mode\" != \"0\" ]; then "
            + "printf '\(skipMarker) copy-mode\\n'; exit 0; fi; "
            + "if [ \"$hsize\" = \"0\" ]; then "
            + "printf '\(skipMarker) no-history\\n'; exit 0; fi; "
            + "if [ \"$since\" -lt 0 ] || [ \"$since\" -gt \"$hsize\" ] || "
            + "[ $((hsize - since)) -gt \"$page\" ]; then "
            + "start=$page; kind=full; "
            + "else start=$((hsize - since + overlap)); kind=incr; fi; "
            + "if [ \"$start\" -gt \"$hsize\" ]; then start=$hsize; fi; "
            + "printf '\(rowsMarker) %s %s\\n' \"$start\" \"$kind\"; "
            + "if [ \"$start\" -gt 0 ]; then "
            + "tmux capture-pane -p -e -J -t \"$pane_id\" -S -$start -E -1; fi; "
            + "printf '\(screenMarker)\\n'; "
            + "tmux capture-pane -p -e -J -t \"$pane_id\" -S 0; "
        return wire(body, compress: compress)
    }

    /// The page above a snapshot. `sinceHistorySize` and `coveredRows` say where
    /// the snapshot's oldest row was at its last sync; the host shifts by what
    /// was added since, so a page never repeats or skips rows while output
    /// continues.
    public static func pageCommand(
        currentTty: String?,
        statusContext: TmuxStatusContext?,
        sinceHistorySize: Int,
        coveredRows: Int,
        compress: Bool = true
    ) -> String? {
        guard let paneLookup = TmuxSideband.activePaneLookupCommand(
            currentTty: currentTty, statusContext: statusContext),
              !paneLookup.isEmpty
        else { return nil }
        let body = paneLookup
            + "if [ -z \"$pane_id\" ]; then exit 1; fi; "
            + ": \(pageMarker); "
            + "since=\(sinceHistorySize); covered=\(coveredRows); "
            + "page=\(pageLines); "
            + infoAndGuard()
            + "if [ \"$hsize\" -lt \"$since\" ]; then "
            + "printf '\(rowsMarker) 0 page\\n'; exit 0; fi; "
            + "moved=$((hsize - since)); "
            + "start=$((moved + covered + page)); end=$((moved + covered + 1)); "
            + "if [ \"$start\" -gt \"$hsize\" ]; then start=$hsize; fi; "
            + "if [ \"$end\" -gt \"$hsize\" ]; then "
            + "printf '\(rowsMarker) 0 page\\n'; exit 0; fi; "
            + "printf '\(rowsMarker) %s page\\n' $((start - end + 1)); "
            + "tmux capture-pane -p -e -J -t \"$pane_id\" -S -$start -E -$end; "
        return wire(body, compress: compress)
    }

    // MARK: - parser

    /// Decodes `output`; plain or `GZ` + base64(gzip). Nil when the answer is
    /// not a sync answer at all (failed command, broken stream).
    public static func parseSync(_ output: String) -> TmuxHistorySync? {
        var text = output
        var compressed = false
        if let marker = text.range(of: gzipMarker),
           text[text.startIndex..<marker.lowerBound]
               .allSatisfy({ $0.isWhitespace }) {
            compressed = true
            let payload = String(text[marker.upperBound...])
                .filter { !$0.isWhitespace }
            guard !payload.isEmpty,
                  let data = Data(base64Encoded: payload, options: .ignoreUnknownCharacters),
                  let inflated = TmuxHistoryGzip.inflate([UInt8](data))
            else { return nil }
            text = String(decoding: inflated, as: UTF8.self)
        }
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var windowPanes = 1
        var zoomed = false
        var inCopyMode = false
        var historySize = 0
        var paneRows = 24
        var sawInfo = false
        var skipReason: String?
        var kind: String?
        var rows = 0
        var history: [String] = []
        var screen: [String]?

        for rawLine in text.components(separatedBy: "\n") {
            if rawLine.hasPrefix(infoMarker) {
                let fields = rawLine.dropFirst(infoMarker.count)
                    .split(separator: " ", omittingEmptySubsequences: true)
                    .map(String.init)
                if fields.count < 5 { continue }
                sawInfo = true
                windowPanes = Int(fields[0]) ?? 1
                zoomed = fields[1] == "1"
                inCopyMode = fields[2] != "0"
                historySize = Int(fields[3]) ?? 0
                paneRows = Int(fields[4]) ?? 24
                continue
            }
            if rawLine.hasPrefix(skipMarker) {
                skipReason = rawLine.dropFirst(skipMarker.count)
                    .trimmingCharacters(in: .whitespaces)
                continue
            }
            if kind == nil, rawLine.hasPrefix(rowsMarker) {
                let fields = rawLine.dropFirst(rowsMarker.count)
                    .trimmingCharacters(in: .whitespaces)
                    .split(separator: " ")
                    .map(String.init)
                rows = fields.first.flatMap(Int.init) ?? 0
                kind = fields.count > 1 ? fields[1] : "full"
                continue
            }
            if kind != nil, screen == nil, rawLine == screenMarker {
                screen = []
                continue
            }
            if kind == nil { continue }
            if screen != nil {
                screen!.append(stripNonSGR(rawLine))
            } else {
                history.append(stripNonSGR(rawLine))
            }
        }
        guard sawInfo else { return nil }
        if skipReason == nil && historySize == 0 { skipReason = "no-history" }
        if skipReason == nil && kind == nil { return nil }
        // The capture ends with a newline; the trailing empty field is not a row.
        if screen != nil {
            if screen!.last?.isEmpty == true { screen!.removeLast() }
        } else if history.last?.isEmpty == true {
            history.removeLast()
        }
        if kind != "page", skipReason == nil, screen == nil { return nil }
        return TmuxHistorySync(
            windowPanes: windowPanes, zoomed: zoomed, inCopyMode: inCopyMode,
            historySize: historySize, paneRows: paneRows, kind: kind ?? "full",
            rows: rows, history: history, screen: screen,
            wireBytes: output.utf8.count, compressed: compressed,
            skipReason: skipReason)
    }

    // MARK: - merge

    /// Applies a sync answer. Nil when an incremental answer cannot be aligned
    /// with the cached rows; the caller then asks for a full page.
    public static func merge(
        previous: TmuxHistorySnapshot?, sync: TmuxHistorySync
    ) -> TmuxHistoryMerge? {
        let screen = sync.screen ?? []
        if sync.kind != "incr" {
            return TmuxHistoryMerge(
                snapshot: TmuxHistorySnapshot(
                    history: sync.history, screen: screen,
                    historySize: sync.historySize, coveredRows: sync.rows),
                kind: .replaced)
        }
        guard let previous, !previous.history.isEmpty else { return nil }
        let cached = previous.history
        let captured = sync.history
        let k = min(cached.count, syncOverlap)
        // Lines are compared without SGR: a capture re-states the colour at its
        // first row, which the cached copy of that row did not need.
        let tail = cached.suffix(k).map(withoutSGR)
        let plain = captured.map(withoutSGR)
        let delta = sync.historySize - previous.historySize
        // Where the cached tail starts in the capture. It may start above the
        // capture (a negative offset) when the pane's history is at its limit
        // and rows scrolled off the top while new ones arrived.
        let expected = captured.count - delta - k
        let minMatch = k < 3 ? k : 3
        var best: Int?
        var offset = minMatch - k
        while offset + k <= captured.count {
            var compared = 0
            var matched = true
            for j in 0..<k {
                let at = offset + j
                if at < 0 { continue }
                compared += 1
                if plain[at] != tail[j] {
                    matched = false
                    break
                }
            }
            if matched, compared >= minMatch {
                if best == nil || abs(offset - expected) < abs(best! - expected) {
                    best = offset
                }
            }
            offset += 1
        }
        guard let best else { return nil }
        let appended = Array(captured.dropFirst(best + k))
        var history = cached + appended
        var capped = previous.capped
        var covered = previous.coveredRows + max(delta, appended.count)
        if history.count > maxLines {
            let drop = history.count - maxLines
            history = Array(history.dropFirst(drop))
            covered -= drop
            capped = true
        }
        return TmuxHistoryMerge(
            snapshot: TmuxHistorySnapshot(
                history: history, screen: screen, historySize: sync.historySize,
                coveredRows: covered, capped: capped),
            kind: appended.isEmpty ? .unchanged : .appended)
    }

    /// Puts an older page above `snapshot`. An empty page means there is
    /// nothing more to load.
    public static func prepend(
        _ snapshot: TmuxHistorySnapshot, page: TmuxHistorySync
    ) -> TmuxHistorySnapshot {
        if page.rows <= 0 || page.history.isEmpty {
            return TmuxHistorySnapshot(
                history: snapshot.history, screen: snapshot.screen,
                historySize: snapshot.historySize,
                coveredRows: snapshot.coveredRows, capped: true)
        }
        var history = page.history + snapshot.history
        var capped = snapshot.capped
        if history.count > maxLines {
            history = Array(history.suffix(maxLines))
            capped = true
        }
        return TmuxHistorySnapshot(
            history: history, screen: snapshot.screen,
            historySize: snapshot.historySize,
            coveredRows: snapshot.coveredRows + page.rows, capped: capped)
    }
}

// MARK: - types

/// Everything the snapshot path needs that can be known locally, without a
/// gesture and without a round trip.
public struct TmuxHistoryEnvironment: Equatable, Sendable {
    public var connected: Bool
    public var tmuxDetected: Bool
    public var sidebandAvailable: Bool
    public var sidebandCoolingDown: Bool
    public var alternateScreen: Bool
    public var mouseReportScroll: Bool
    public var selectionActive: Bool
    public var ineligibleCoolingDown: Bool
    public var usesSideband: Bool
    public var usesNativeWheel: Bool

    public init(
        connected: Bool = true, tmuxDetected: Bool = true,
        sidebandAvailable: Bool = true, sidebandCoolingDown: Bool = false,
        alternateScreen: Bool = false, mouseReportScroll: Bool = false,
        selectionActive: Bool = false, ineligibleCoolingDown: Bool = false,
        usesSideband: Bool = true, usesNativeWheel: Bool = false
    ) {
        self.connected = connected
        self.tmuxDetected = tmuxDetected
        self.sidebandAvailable = sidebandAvailable
        self.sidebandCoolingDown = sidebandCoolingDown
        self.alternateScreen = alternateScreen
        self.mouseReportScroll = mouseReportScroll
        self.selectionActive = selectionActive
        self.ineligibleCoolingDown = ineligibleCoolingDown
        self.usesSideband = usesSideband
        self.usesNativeWheel = usesNativeWheel
    }
}

/// One sync or page answer.
public struct TmuxHistorySync: Equatable, Sendable {
    public var windowPanes: Int
    public var zoomed: Bool
    public var inCopyMode: Bool
    public var historySize: Int
    public var paneRows: Int
    /// `full`, `incr` or `page`.
    public var kind: String
    /// History rows the host was asked for (`-S -rows`).
    public var rows: Int
    /// Captured history lines, oldest first, SGR kept.
    public var history: [String]
    /// The visible screen; nil for a page answer.
    public var screen: [String]?
    /// Bytes on the wire (the answer as received, before decompression).
    public var wireBytes: Int
    public var compressed: Bool
    public var skipReason: String?

    public init(
        windowPanes: Int, zoomed: Bool, inCopyMode: Bool, historySize: Int,
        paneRows: Int, kind: String, rows: Int, history: [String],
        screen: [String]?, wireBytes: Int, compressed: Bool,
        skipReason: String? = nil
    ) {
        self.windowPanes = windowPanes
        self.zoomed = zoomed
        self.inCopyMode = inCopyMode
        self.historySize = historySize
        self.paneRows = paneRows
        self.kind = kind
        self.rows = rows
        self.history = history
        self.screen = screen
        self.wireBytes = wireBytes
        self.compressed = compressed
        self.skipReason = skipReason
    }

    public var eligible: Bool {
        skipReason == nil && !inCopyMode && historySize > 0
            && (windowPanes == 1 || zoomed)
    }
}

/// A session's local copy of its pane: history rows (oldest first) and the
/// screen under them, as of the last sync.
public struct TmuxHistorySnapshot: Equatable, Sendable {
    public var history: [String]
    public var screen: [String]
    /// The pane's `history_size` at the last sync.
    public var historySize: Int
    /// Remote history rows (from the bottom, at the last sync) the `history`
    /// lines cover. Paging asks for the rows above.
    public var coveredRows: Int
    public var capped: Bool

    public init(
        history: [String], screen: [String], historySize: Int,
        coveredRows: Int, capped: Bool = false
    ) {
        self.history = history
        self.screen = screen
        self.historySize = historySize
        self.coveredRows = coveredRows
        self.capped = capped
    }

    public var lineCount: Int { history.count + screen.count }

    public var hasMore: Bool {
        !capped && coveredRows < historySize && history.count < TmuxHistory.maxLines
    }

    public func document() -> String {
        (history + screen).joined(separator: "\r\n")
    }
}

public enum TmuxHistoryMergeKind: String, Equatable, Sendable {
    /// A new base: the old history is gone (cold, cleared or too far behind).
    case replaced
    /// Rows were added below the old ones; everything above is unchanged.
    case appended
    /// Nothing new in history (the screen may still have changed).
    case unchanged
}

public struct TmuxHistoryMerge: Equatable, Sendable {
    public var snapshot: TmuxHistorySnapshot
    public var kind: TmuxHistoryMergeKind

    public init(snapshot: TmuxHistorySnapshot, kind: TmuxHistoryMergeKind) {
        self.snapshot = snapshot
        self.kind = kind
    }
}

/// Decodes the `GZ` answer: base64 of a gzip stream (or a bare zlib stream).
/// Bounded, so a decompression bomb is a failure and never an allocation.
public enum TmuxHistoryGzip {
    /// Apple's `COMPRESSION_ZLIB` is raw DEFLATE (no wrapper), so the gzip
    /// header/trailer (or the zlib header/adler) is stripped first. The output
    /// limit is hard: anything bigger is a failure, checked chunk by chunk.
    ///
    /// A streaming decode (not the one-shot `compression_decode_buffer`) is what
    /// makes corrupt bytes cheap: `ERROR` stops at once instead of the caller
    /// guessing a bigger destination, and output over `limit` never allocates.
    public static func inflate(_ data: [UInt8], limit: Int = 48 << 20) -> [UInt8]? {
        var body: [UInt8]
        if data.count > 18, data[0] == 0x1f, data[1] == 0x8b {
            guard data[2] == 0x08 else { return nil }
            let flags = data[3]
            var index = 10
            if flags & 0x04 != 0 {
                guard index + 2 <= data.count else { return nil }
                let extra = Int(data[index]) | (Int(data[index + 1]) << 8)
                index += 2 + extra
            }
            if flags & 0x08 != 0 {
                while index < data.count, data[index] != 0 { index += 1 }
                index += 1
            }
            if flags & 0x10 != 0 {
                while index < data.count, data[index] != 0 { index += 1 }
                index += 1
            }
            if flags & 0x02 != 0 { index += 2 }
            guard index < data.count - 8 else { return nil }
            body = Array(data[index..<(data.count - 8)])
        } else if data.count > 6, data[0] & 0x0f == 8,
                  (Int(data[0]) << 8 | Int(data[1])) % 31 == 0 {
            body = Array(data[2..<(data.count - 4)])
        } else {
            body = data
        }
        guard !body.isEmpty, limit > 0 else { return nil }

        // The imported struct wants non-optional pointers; both are replaced
        // with the real buffers before the first process call.
        let placeholder = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer { placeholder.deallocate() }
        var stream = compression_stream(
            dst_ptr: placeholder, dst_size: 0,
            src_ptr: UnsafePointer(placeholder), src_size: 0, state: nil)
        guard compression_stream_init(
            &stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB)
            == COMPRESSION_STATUS_OK
        else { return nil }
        defer { compression_stream_destroy(&stream) }

        var output: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        return chunk.withUnsafeMutableBufferPointer { dst -> [UInt8]? in
            body.withUnsafeBufferPointer { src -> [UInt8]? in
                stream.src_ptr = src.baseAddress!
                stream.src_size = src.count
                while true {
                    stream.dst_ptr = dst.baseAddress!
                    stream.dst_size = dst.count
                    let status = compression_stream_process(&stream, 0)
                    let produced = dst.count - stream.dst_size
                    if produced > 0 {
                        guard output.count + produced <= limit else { return nil }
                        output.append(contentsOf: dst.prefix(produced))
                    }
                    switch status {
                    case COMPRESSION_STATUS_END:
                        return output
                    case COMPRESSION_STATUS_ERROR:
                        return nil
                    case COMPRESSION_STATUS_OK:
                        // No input left and no output produced: not a stream end
                        // (a truncated body), so this cannot make progress.
                        if stream.src_size == 0, produced == 0 { return nil }
                    default:
                        return nil
                    }
                }
            }
        }
    }
}
