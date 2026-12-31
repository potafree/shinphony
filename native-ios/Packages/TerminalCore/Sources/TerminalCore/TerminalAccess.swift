import Foundation
import GhosttyVT

// Modes and reads (Dart terminal_reads.dart), selection
// (terminal_selection.dart), text (terminal_text.dart), tracked positions
// and Kitty image pixels (terminal.dart).

private func packMode(_ number: Int, ansi: Bool) -> UInt16 {
    UInt16((number & 0x7FFF) | (ansi ? 0x8000 : 0))
}

extension Terminal {
    // MARK: Modes and reads

    public func mode(_ number: Int, ansi: Bool = false) -> Bool {
        var config = GhosttyTerminalModeConfig()
        config.mode = packMode(number, ansi: ansi)
        guard let handle,
              ghostty_terminal_get(handle, GHOSTTY_TERMINAL_DATA_MODE, &config) == GHOSTTY_SUCCESS
        else { return false }
        return config.value
    }

    public func setMode(_ number: Int, _ value: Bool, ansi: Bool = false) throws {
        guard let handle else { return }
        var config = GhosttyTerminalModeConfig()
        config.mode = packMode(number, ansi: ansi)
        config.value = value
        try TerminalCoreError.check(
            ghostty_terminal_set(handle, GHOSTTY_TERMINAL_OPT_MODE, &config),
            "ghostty_terminal_set(MODE \(number))")
    }

    public var isAltScreen: Bool {
        var value: Int32 = 0
        guard let handle,
              ghostty_terminal_get(handle, GHOSTTY_TERMINAL_DATA_ACTIVE_SCREEN, &value) == GHOSTTY_SUCCESS
        else { return false }
        return value == GHOSTTY_TERMINAL_SCREEN_ALTERNATE.rawValue
    }

    public var bracketedPaste: Bool { mode(DecMode.bracketedPaste) }

    public var mouseTracking: MouseTracking {
        if mode(DecMode.anyMouse) { return .any }
        if mode(DecMode.buttonMouse) { return .button }
        if mode(DecMode.normalMouse) { return .normal }
        if mode(DecMode.x10Mouse) { return .x10 }
        return .none
    }

    public var mouseFormat: MouseFormat {
        if mode(DecMode.sgrPixelsMouse) { return .sgrPixels }
        if mode(DecMode.sgrMouse) { return .sgr }
        if mode(DecMode.urxvtMouse) { return .urxvt }
        if mode(DecMode.utf8Mouse) { return .utf8 }
        return .x10
    }

    /// DECMODE 25: the cursor-visibility mode the program set.
    public var cursorVisibleMode: Bool { boolData(GHOSTTY_TERMINAL_DATA_CURSOR_VISIBLE) }
    /// The next printed character wraps first (pending wrap).
    public var cursorPendingWrap: Bool { boolData(GHOSTTY_TERMINAL_DATA_CURSOR_PENDING_WRAP) }
    /// Screen-coordinates cursor row (scrollbackRows + cursorY).
    public var cursorScreenRow: Int { scrollbackRows + cursorY }
    /// Whether the cursor is at a shell prompt or its input (OSC 133).
    public var cursorAtPrompt: Bool { boolData(GHOSTTY_TERMINAL_DATA_CURSOR_AT_PROMPT) }
    /// Rows above the active area.
    public var scrollbackRows: Int { sizeData(GHOSTTY_TERMINAL_DATA_SCROLLBACK_ROWS) }
    /// Whether the viewport follows new output (not scrolled into history).
    public var viewportAtBottom: Bool { boolData(GHOSTTY_TERMINAL_DATA_VIEWPORT_ACTIVE) }

    /// The scrollback limit in rows; nil when unlimited. libghostty prunes
    /// in whole pages, so up to a page more rows than this may stay.
    public var scrollbackLineLimit: Int? {
        get {
            var value: UInt64 = 0
            guard let handle,
                  ghostty_terminal_get(
                      handle, GHOSTTY_TERMINAL_DATA_SCROLLBACK_MAX_LINES, &value) == GHOSTTY_SUCCESS,
                  value <= UInt64(Int.max)
            else { return nil }
            if value == UInt64.max { return nil }
            return Int(value)
        }
        set {
            try? setUint64Option(GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_LINES, newValue ?? -1)
        }
    }

    /// The working directory the shell last reported (OSC 7 URI as sent, or
    /// the bare path of OSC 9;9 / OSC 1337), empty when none.
    public var pwd: String { stringData(GHOSTTY_TERMINAL_DATA_PWD) }
    public var title: String { stringData(GHOSTTY_TERMINAL_DATA_TITLE) }

    // MARK: Grid references (internal helpers)

    func screenPoint(col: Int, row: Int) -> GhosttyPoint {
        var point = GhosttyPoint()
        point.tag = GHOSTTY_POINT_TAG_SCREEN
        point.value.coordinate.x = UInt16(clamping: col)
        point.value.coordinate.y = UInt32(clamping: row)
        return point
    }

    func gridRef(col: Int, row: Int) -> GhosttyGridRef? {
        guard col >= 0, row >= 0, let handle else { return nil }
        var ref = GhosttyGridRef()
        guard ghostty_terminal_grid_ref(
            handle, screenPoint(col: col, row: row), &ref) == GHOSTTY_SUCCESS else { return nil }
        return ref
    }

    func posOf(_ ref: GhosttyGridRef) -> CellPos? {
        guard let handle else { return nil }
        var copy = ref
        var out = GhosttyPointCoordinate()
        guard ghostty_terminal_point_from_grid_ref(
            handle, &copy, GHOSTTY_POINT_TAG_SCREEN, &out) == GHOSTTY_SUCCESS else { return nil }
        return CellPos(col: Int(out.x), row: Int(out.y))
    }

    func rangeOf(_ selection: GhosttySelection) -> SelectionRange? {
        guard let start = posOf(selection.start), let end = posOf(selection.end) else { return nil }
        return SelectionRange(start: start, end: end, rectangle: selection.rectangle)
    }

    func nativeSelection(_ range: SelectionRange) throws -> GhosttySelection {
        guard let start = gridRef(col: range.start.col, row: range.start.row),
              let end = gridRef(col: range.end.col, row: range.end.row) else {
            throw TerminalCoreError.invalidRange("selection \(range) is outside the screen")
        }
        var native = GhosttySelection()
        native.start = start
        native.end = end
        native.rectangle = range.rectangle
        return native
    }

    func wideAt(_ ref: GhosttyGridRef) -> Int32 {
        var copy = ref
        var cell: UInt64 = 0
        guard ghostty_grid_ref_cell(&copy, &cell) == GHOSTTY_SUCCESS else { return 0 }
        var wide: Int32 = 0
        guard ghostty_cell_get(cell, GHOSTTY_CELL_DATA_WIDE, &wide) == GHOSTTY_SUCCESS else { return 0 }
        return wide
    }

    var wideNarrow: Int32 { Int32(truncatingIfNeeded: CellLayout.shared.narrow) }
    var wideCell: Int32 { Int32(truncatingIfNeeded: CellLayout.shared.wide) }
    var wideSpacerTail: Int32 { Int32(truncatingIfNeeded: CellLayout.shared.spacerTail) }
    var wideSpacerHead: Int32 { Int32(truncatingIfNeeded: CellLayout.shared.spacerHead) }

    func graphemes(of ref: GhosttyGridRef) -> [UInt32] {
        var copy = ref
        var buffer = [UInt32](repeating: 0, count: 16)
        var written = 0
        var result = buffer.withUnsafeMutableBufferPointer { buf in
            ghostty_grid_ref_graphemes(&copy, buf.baseAddress, buf.count, &written)
        }
        if result == GHOSTTY_OUT_OF_SPACE {
            var larger = [UInt32](repeating: 0, count: written)
            result = larger.withUnsafeMutableBufferPointer { buf in
                ghostty_grid_ref_graphemes(&copy, buf.baseAddress, buf.count, &written)
            }
            return result == GHOSTTY_SUCCESS ? Array(larger.prefix(written)) : []
        }
        return result == GHOSTTY_SUCCESS ? Array(buffer.prefix(written)) : []
    }

    // MARK: Selection

    /// The word under (col,row); it continues across soft wraps. With
    /// `wordBoundaries` set, those codepoints end words (xterm shell table).
    public func wordAt(col: Int, row: Int) -> SelectionRange? {
        guard let ref = gridRef(col: col, row: row) else { return nil }
        let wide = wideAt(ref)
        if wide == wideCell || wide == wideSpacerTail {
            let start = wide == wideSpacerTail ? col - 1 : col
            return SelectionRange(start: CellPos(col: start, row: row),
                                  end: CellPos(col: start + 1, row: row))
        }
        var options = GhosttyTerminalSelectWordOptions()
        ghostty_sized_init(&options, MemoryLayout<GhosttyTerminalSelectWordOptions>.size)
        options.ref = ref
        var out = GhosttySelection()
        var result: GhosttyResult
        if let boundaries = wordBoundaries, !boundaries.isEmpty {
            let under = graphemes(of: ref)
            if under.isEmpty || boundaries.contains(under.first!) {
                guard col > 0, let before = gridRef(col: col - 1, row: row) else { return nil }
                let left = graphemes(of: before)
                if left.isEmpty || boundaries.contains(left.first!) { return nil }
                return wordAt(col: col - 1, row: row)
            }
            result = boundaries.withUnsafeBufferPointer { buf in
                options.boundary_codepoints = buf.baseAddress
                options.boundary_codepoints_len = boundaries.count
                return ghostty_terminal_select_word(handle, &options, &out)
            }
        } else {
            result = ghostty_terminal_select_word(handle, &options, &out)
        }
        guard result == GHOSTTY_SUCCESS, let word = rangeOf(out) else { return nil }
        return stopAtWide(word, at: CellPos(col: col, row: row))
    }

    private func stopAtWide(_ word: SelectionRange, at: CellPos) -> SelectionRange {
        func narrow(_ pos: CellPos) -> Bool {
            guard let ref = gridRef(col: pos.col, row: pos.row) else { return false }
            return wideAt(ref) == wideNarrow
        }
        var start = at
        while start != word.start {
            let previous = start.col > 0
                ? CellPos(col: start.col - 1, row: start.row)
                : CellPos(col: cols - 1, row: start.row - 1)
            if !narrow(previous) { break }
            start = previous
        }
        var end = at
        while end != word.end {
            let next = end.col < cols - 1
                ? CellPos(col: end.col + 1, row: end.row)
                : CellPos(col: 0, row: end.row + 1)
            if !narrow(next) { break }
            end = next
        }
        return SelectionRange(start: start, end: end)
    }

    public func lineAt(col: Int, row: Int, semanticPromptBoundary: Bool = false) -> SelectionRange? {
        guard let ref = gridRef(col: col, row: row) else { return nil }
        var options = GhosttyTerminalSelectLineOptions()
        ghostty_sized_init(&options, MemoryLayout<GhosttyTerminalSelectLineOptions>.size)
        options.ref = ref
        options.semantic_prompt_boundary = semanticPromptBoundary
        var out = GhosttySelection()
        guard ghostty_terminal_select_line(handle, &options, &out) == GHOSTTY_SUCCESS else { return nil }
        return rangeOf(out)
    }

    public func outputAt(col: Int, row: Int) -> SelectionRange? {
        guard let ref = gridRef(col: col, row: row) else { return nil }
        var copy = ref
        var out = GhosttySelection()
        guard ghostty_terminal_select_output(handle, &copy, &out) == GHOSTTY_SUCCESS else { return nil }
        return rangeOf(out)
    }

    public func selectAllRange() -> SelectionRange? {
        guard let handle else { return nil }
        var out = GhosttySelection()
        guard ghostty_terminal_select_all(handle, &out) == GHOSTTY_SUCCESS else { return nil }
        return rangeOf(out)
    }

    /// The terminal's active selection, kept on the right cells through
    /// scrolling, resize and reflow by libghostty.
    public var selection: SelectionRange? {
        var out = GhosttySelection()
        guard let handle,
              ghostty_terminal_get(handle, GHOSTTY_TERMINAL_DATA_SELECTION, &out) == GHOSTTY_SUCCESS
        else { return nil }
        return rangeOf(out)
    }

    /// Installs a selection as the active one; nil clears it.
    public func setSelection(_ range: SelectionRange?) throws {
        guard let handle else { return }
        guard let range else {
            _ = ghostty_terminal_set(handle, GHOSTTY_TERMINAL_OPT_SELECTION, nil)
            return
        }
        var native = try nativeSelection(range)
        try TerminalCoreError.check(
            ghostty_terminal_set(handle, GHOSTTY_TERMINAL_OPT_SELECTION, &native),
            "ghostty_terminal_set(SELECTION)")
    }

    public func clearSelection() {
        try? setSelection(nil)
    }

    /// `range` with its ends in reading order (top-left first).
    public func ordered(_ range: SelectionRange) -> SelectionRange {
        // Dart throws here; Swift callers in the spike only order valid
        // ranges. Fall back to the range itself if libghostty refuses.
        guard let handle, let native = try? nativeSelection(range) else { return range }
        var copy = native
        var out = GhosttySelection()
        guard ghostty_terminal_selection_ordered(
            handle, &copy, GHOSTTY_SELECTION_ORDER_FORWARD, &out) == GHOSTTY_SUCCESS,
              let ordered = rangeOf(out) else { return range }
        return ordered
    }

    public func rangeContains(_ range: SelectionRange, col: Int, row: Int) -> Bool {
        guard let handle, let native = try? nativeSelection(range) else { return false }
        var copy = native
        let point = screenPoint(col: col, row: row)
        var value: Bool = false
        let result = ghostty_terminal_selection_contains(handle, &copy, point, &value)
        return result == GHOSTTY_SUCCESS && value
    }

    // MARK: Text

    private func textFormatter() throws -> GhosttyFormatter {
        guard let handle else { throw TerminalCoreError.invalidRange("terminal is closed") }
        if let formatter { return formatter }
        var out: GhosttyFormatter?
        try TerminalCoreError.check(
            ghostty_formatter_terminal_new(nil, &out, handle), "ghostty_formatter_terminal_new")
        formatter = out
        return out!
    }

    private func formatterSet(_ formatter: GhosttyFormatter, _ option: GhosttyFormatterOption,
                              _ value: UnsafeRawPointer?) throws {
        try TerminalCoreError.check(
            ghostty_formatter_set(formatter, option, value), "ghostty_formatter_set")
    }

    /// Plain text of `range`, or of the whole screen and scrollback when
    /// nil. `unwrap` joins soft-wrapped rows; `trim` drops trailing spaces
    /// at each line end. Trailing blank rows are always dropped.
    public func text(_ range: SelectionRange? = nil, unwrap: Bool = true, trim: Bool = true) throws -> String {
        guard handle != nil else { return "" }
        let formatter = try textFormatter()
        var flag = unwrap
        try formatterSet(formatter, GHOSTTY_FORMATTER_OPT_UNWRAP, &flag)
        flag = trim
        try formatterSet(formatter, GHOSTTY_FORMATTER_OPT_TRIM, &flag)
        if let range {
            var native = try nativeSelection(range)
            try formatterSet(formatter, GHOSTTY_FORMATTER_OPT_SELECTION, &native)
        } else {
            try formatterSet(formatter, GHOSTTY_FORMATTER_OPT_SELECTION, nil)
        }
        var needed = 0
        let probe = ghostty_formatter_format_buf(formatter, nil, 0, &needed)
        if probe == GHOSTTY_SUCCESS { return "" }
        guard probe == GHOSTTY_OUT_OF_SPACE else {
            throw TerminalCoreError.ghostty(operation: "ghostty_formatter_format_buf", code: probe.rawValue)
        }
        var buffer = [UInt8](repeating: 0, count: needed)
        let result = buffer.withUnsafeMutableBufferPointer { buf in
            ghostty_formatter_format_buf(formatter, buf.baseAddress, buf.count, &needed)
        }
        try TerminalCoreError.check(result, "ghostty_formatter_format_buf")
        return String(decoding: buffer.prefix(needed), as: UTF8.self)
    }

    /// The text of the active selection, the way Ghostty copies it.
    public func selectedText() throws -> String {
        guard let range = selection else { return "" }
        return try text(range)
    }

    /// One screen row as xterm's BufferLine.getText reads it.
    public func rowText(_ row: Int) throws -> String {
        var out = ""
        var blanks = 0
        for col in 0 ..< cols {
            guard let ref = gridRef(col: col, row: row) else { break }
            let codepoints = graphemes(of: ref)
            if codepoints.isEmpty {
                if wideAt(ref) != wideSpacerTail { blanks += 1 }
                continue
            }
            if blanks > 0 {
                out += String(repeating: " ", count: blanks)
                blanks = 0
            }
            out += String(String.UnicodeScalarView(codepoints.compactMap { UnicodeScalar($0) }))
        }
        return out
    }

    public func rowIsWrapContinuation(_ row: Int) -> Bool {
        rowFlag(row, GHOSTTY_ROW_DATA_WRAP_CONTINUATION)
    }

    public func rowWraps(_ row: Int) -> Bool {
        rowFlag(row, GHOSTTY_ROW_DATA_WRAP)
    }

    private func rowFlag(_ row: Int, _ data: GhosttyRowData) -> Bool {
        guard let ref = gridRef(col: 0, row: row) else { return false }
        var copy = ref
        var raw: UInt64 = 0
        guard ghostty_grid_ref_row(&copy, &raw) == GHOSTTY_SUCCESS else { return false }
        var value: Bool = false
        return ghostty_row_get(raw, data, &value) == GHOSTTY_SUCCESS && value
    }

    /// The cell at (col,row) in screen coordinates, or nil outside it.
    public func cellAt(col: Int, row: Int) -> CellInfo? {
        guard let ref = gridRef(col: col, row: row) else { return nil }
        var style = GhosttyStyle()
        ghostty_style_default(&style)
        var copy = ref
        _ = ghostty_grid_ref_style(&copy, &style)
        let flags = style.flags
        let bgStyle = colorCode(style.bg_color)
        let wide = wideAt(ref)
        return CellInfo(
            codepoints: graphemes(of: ref),
            width: wide == wideCell ? 2 : (wide == wideSpacerTail ? 0 : 1),
            bold: flags & 0x01 != 0,
            italic: flags & 0x02 != 0,
            faint: flags & 0x04 != 0,
            blink: flags & 0x08 != 0,
            inverse: flags & 0x10 != 0,
            invisible: flags & 0x20 != 0,
            strikethrough: flags & 0x40 != 0,
            underline: Int((flags >> 8) & 0x7),
            hyperlink: hyperlink(of: ref),
            foreground: colorCode(style.fg_color),
            background: bgStyle != 0 ? bgStyle : contentBackground(of: ref),
            isSpacerHead: wide == wideSpacerHead)
    }

    /// OSC 133 (P2-2): the screen position of the newest `.inputStart` (B)
    /// that has no later `.outputStart` (C) — the left edge of the prompt
    /// input the user is editing. Nil without shell integration.
    public func latestInputStartPosition() -> CellPos? {
        guard let index = promptMarks.lastIndex(where: { $0.step == .inputStart }) else { return nil }
        if promptMarks[(index + 1)...].contains(where: { $0.step == .outputStart }) { return nil }
        return promptMarks[index].tracked.position
    }

    private func colorCode(_ color: GhosttyStyleColor) -> UInt32 {
        switch color.tag {
        case 1:
            return 1 << 24 | UInt32(color.value.palette)
        case 2:
            let rgb = color.value.rgb
            return 2 << 24 | (UInt32(rgb.r) << 16) | (UInt32(rgb.g) << 8) | UInt32(rgb.b)
        default:
            return 0
        }
    }

    private func contentBackground(of ref: GhosttyGridRef) -> UInt32 {
        var copy = ref
        var cell: UInt64 = 0
        guard ghostty_grid_ref_cell(&copy, &cell) == GHOSTTY_SUCCESS else { return 0 }
        var tag: Int32 = 0
        guard ghostty_cell_get(cell, GHOSTTY_CELL_DATA_CONTENT_TAG, &tag) == GHOSTTY_SUCCESS else { return 0 }
        if tag == GHOSTTY_CELL_CONTENT_BG_COLOR_PALETTE.rawValue {
            var index: UInt8 = 0
            guard ghostty_cell_get(cell, GHOSTTY_CELL_DATA_COLOR_PALETTE, &index) == GHOSTTY_SUCCESS else { return 0 }
            return 1 << 24 | UInt32(index)
        }
        if tag == GHOSTTY_CELL_CONTENT_BG_COLOR_RGB.rawValue {
            var rgb = GhosttyColorRgb()
            guard ghostty_cell_get(cell, GHOSTTY_CELL_DATA_COLOR_RGB, &rgb) == GHOSTTY_SUCCESS else { return 0 }
            return 2 << 24 | (UInt32(rgb.r) << 16) | (UInt32(rgb.g) << 8) | UInt32(rgb.b)
        }
        return 0
    }

    public func hyperlinkAt(col: Int, row: Int) -> CellHyperlink? {
        guard let ref = gridRef(col: col, row: row), let uri = hyperlink(of: ref) else { return nil }
        return CellHyperlink(uri: uri)
    }

    private func hyperlink(of ref: GhosttyGridRef) -> String? {
        var copy = ref
        var length = 0
        let probe = ghostty_grid_ref_hyperlink_uri(&copy, nil, 0, &length)
        guard probe == GHOSTTY_OUT_OF_SPACE, length > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: length)
        let result = buffer.withUnsafeMutableBufferPointer { buf in
            ghostty_grid_ref_hyperlink_uri(&copy, buf.baseAddress, buf.count, &length)
        }
        guard result == GHOSTTY_SUCCESS else { return nil }
        return String(decoding: buffer.prefix(length), as: UTF8.self)
    }

    // MARK: Tracked positions

    /// Tracks a cell on the screen shown now; throws outside the screen.
    public func track(col: Int, row: Int) throws -> TrackedPosition {
        guard col >= 0, row >= 0, let handle else {
            throw TerminalCoreError.invalidRange("(\(col),\(row)) is outside the screen")
        }
        var out: GhosttyTrackedGridRef?
        let result = ghostty_terminal_grid_ref_track(handle, screenPoint(col: col, row: row), &out)
        guard result == GHOSTTY_SUCCESS, let out else {
            throw TerminalCoreError.invalidRange("(\(col),\(row)) is outside the screen")
        }
        let position = TrackedPosition(ref: out, alternate: isAltScreen)
        adopt(position)
        return position
    }

    // MARK: Kitty image pixels

    private var kittyGraphics: GhosttyKittyGraphics? {
        var value: GhosttyKittyGraphics?
        guard let handle,
              ghostty_terminal_get(handle, GHOSTTY_TERMINAL_DATA_KITTY_GRAPHICS, &value) == GHOSTTY_SUCCESS
        else { return nil }
        return value
    }

    /// Storage generation: changes when an image is sent, placed or deleted.
    public var kittyGeneration: UInt64 {
        guard let graphics = kittyGraphics else { return 0 }
        var value: UInt64 = 0
        guard ghostty_kitty_graphics_get(
            graphics, GHOSTTY_KITTY_GRAPHICS_DATA_GENERATION, &value) == GHOSTTY_SUCCESS else { return 0 }
        return value
    }

    /// Copies the RGBA pixels of one image out of the library.
    public func kittyImage(_ imageId: Int) -> KittyImagePixels? {
        guard let graphics = kittyGraphics else { return nil }
        let image = ghostty_kitty_graphics_image(graphics, UInt32(imageId))
        guard let image else { return nil }
        // One 16-byte slot per out-field (GhosttyString is the largest).
        let slots = UnsafeMutablePointer<UInt64>.allocate(capacity: 8)
        defer { slots.deallocate() }
        func slot<T>(_ index: Int, _ type: T.Type) -> UnsafeMutablePointer<T> {
            UnsafeMutableRawPointer(slots).advanced(by: index * 16).assumingMemoryBound(to: T.self)
        }
        let pWidth: UnsafeMutablePointer<UInt32> = slot(0, UInt32.self)
        let pHeight: UnsafeMutablePointer<UInt32> = slot(1, UInt32.self)
        let pGeneration: UnsafeMutablePointer<UInt64> = slot(2, UInt64.self)
        let pPixels: UnsafeMutablePointer<GhosttyString> = slot(3, GhosttyString.self)
        pPixels.initialize(to: GhosttyString())
        defer { pPixels.deinitialize(count: 1) }
        let keys: [GhosttyKittyGraphicsImageData] = [
            GHOSTTY_KITTY_GRAPHICS_IMAGE_DATA_WIDTH,
            GHOSTTY_KITTY_GRAPHICS_IMAGE_DATA_HEIGHT,
            GHOSTTY_KITTY_GRAPHICS_IMAGE_DATA_GENERATION,
            GHOSTTY_KITTY_GRAPHICS_IMAGE_DATA_PIXELS,
        ]
        var values: [UnsafeMutableRawPointer?] = [
            UnsafeMutableRawPointer(pWidth),
            UnsafeMutableRawPointer(pHeight),
            UnsafeMutableRawPointer(pGeneration),
            UnsafeMutableRawPointer(pPixels),
        ]
        let result = keys.withUnsafeBufferPointer { ks in
            values.withUnsafeMutableBufferPointer { vs in
                ghostty_kitty_graphics_image_get_multi(image, keys.count, ks.baseAddress, vs.baseAddress, nil)
            }
        }
        guard result == GHOSTTY_SUCCESS, let ptr = pPixels.pointee.ptr, pPixels.pointee.len > 0 else { return nil }
        return KittyImagePixels(width: pWidth.pointee, height: pHeight.pointee,
                                rgba: Array(UnsafeBufferPointer(start: ptr, count: pPixels.pointee.len)),
                                generation: pGeneration.pointee)
    }
}

/// A cell position that follows its text as libghostty scrolls, prunes and
/// reflows. `position` is nil once the text has left the terminal.
public final class TrackedPosition {
    private var ref: GhosttyTrackedGridRef?
    /// Made on the alternate screen; it resolves on that screen.
    public let alternate: Bool

    init(ref: GhosttyTrackedGridRef, alternate: Bool) {
        self.ref = ref
        self.alternate = alternate
    }

    public var position: CellPos? {
        guard let ref else { return nil }
        var out = GhosttyPointCoordinate()
        guard ghostty_tracked_grid_ref_point(
            ref, GHOSTTY_POINT_TAG_SCREEN, &out) == GHOSTTY_SUCCESS else { return nil }
        return CellPos(col: Int(out.x), row: Int(out.y))
    }

    public func close() {
        guard let ref else { return }
        self.ref = nil
        ghostty_tracked_grid_ref_free(ref)
    }

    deinit { close() }
}
