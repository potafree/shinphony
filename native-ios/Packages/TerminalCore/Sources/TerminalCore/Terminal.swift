import Foundation
import GhosttyVT

/// Callback trampolines: C function pointers cannot capture, so each one
/// recovers the `Terminal` from userdata (set at installation time).
/// Nil once the terminal is closed, so later upcalls of the same write
/// do nothing (clipboard requests are still answered, as denied).
private func terminalFromUserdata(_ userdata: UnsafeMutableRawPointer?) -> Terminal? {
    guard let userdata else { return nil }
    let terminal = Unmanaged<Terminal>.fromOpaque(userdata).takeUnretainedValue()
    return terminal.closed ? nil : terminal
}

private let writePtyTrampoline: GhosttyTerminalWritePtyFn = { _, userdata, data, len in
    guard let terminal = terminalFromUserdata(userdata), let handler = terminal.writePtyHandler,
          let data, len > 0 else { return }
    handler(Array(UnsafeBufferPointer(start: data, count: len)))
}

private let bellTrampoline: GhosttyTerminalBellFn = { _, userdata in
    guard let terminal = terminalFromUserdata(userdata) else { return }
    terminal.onBell?()
    terminal.emit(.bell)
}

private let titleChangedTrampoline: GhosttyTerminalTitleChangedFn = { _, userdata in
    guard let terminal = terminalFromUserdata(userdata) else { return }
    terminal.onTitleChanged?(terminal.title)
    terminal.emit(.title(terminal.title))
}

private let pwdChangedTrampoline: GhosttyTerminalPwdChangedFn = { _, userdata in
    guard let terminal = terminalFromUserdata(userdata) else { return }
    terminal.onPwdChanged?(terminal.pwd)
    terminal.emit(.cwd(terminal.pwd))
}

private let clipboardWriteTrampoline: GhosttyTerminalClipboardWriteFn = { _, userdata, write in
    guard let write else { return }
    var accepted = false
    if let terminal = terminalFromUserdata(userdata), write.pointee.contents_len > 0, let contents = write.pointee.contents {
        var chosen = contents.pointee
        for i in 0 ..< write.pointee.contents_len {
            let content = contents.advanced(by: i).pointee
            if cString(content.mime).hasPrefix("text/") {
                chosen = content
                break
            }
        }
        let bytes: [UInt8] = chosen.data.ptr.map { Array(UnsafeBufferPointer(start: $0, count: chosen.data.len)) } ?? []
        let mime = cString(chosen.mime)
        if let handler = terminal.onClipboardWriteBytes {
            accepted = handler(bytes, mime)
        } else if let handler = terminal.onClipboardWrite {
            accepted = handler(String(decoding: bytes, as: UTF8.self))
        }
        if accepted {
            terminal.emit(.clipboardWrite(bytes: bytes, mime: mime))
        }
    }
    var reply = GhosttyClipboardWriteReply()
    ghostty_sized_init(&reply, MemoryLayout<GhosttyClipboardWriteReply>.size)
    reply.result = accepted ? GHOSTTY_CLIPBOARD_WRITE_RESULT_SUCCESS : GHOSTTY_CLIPBOARD_WRITE_RESULT_DENIED
    reply.remember = false
    write.pointee.reply?(write, &reply)
}

private let clipboardReadTrampoline: GhosttyTerminalClipboardReadFn = { _, userdata, read in
    guard let read else { return }
    var mimes: [String] = []
    if read.pointee.mimes_len > 0, let mimesPtr = read.pointee.mimes {
        for i in 0 ..< read.pointee.mimes_len {
            mimes.append(cString(mimesPtr.advanced(by: i).pointee))
        }
    }
    terminalFromUserdata(userdata)?.emit(.clipboardReadRefused(mimes: mimes.isEmpty ? ["text/plain"] : mimes))
    var reply = GhosttyClipboardReadReply()
    ghostty_sized_init(&reply, MemoryLayout<GhosttyClipboardReadReply>.size)
    reply.result = GHOSTTY_CLIPBOARD_READ_RESULT_DENIED
    reply.contents = nil
    reply.contents_len = 0
    reply.available = nil
    reply.available_len = 0
    reply.remember = false
    read.pointee.reply?(read, &reply)
}

private let renderHoldTrampoline: GhosttyTerminalRenderHoldFn = { _, userdata, held in
    guard let terminal = terminalFromUserdata(userdata) else { return }
    terminal.emit(.synchronizedOutput(held))
}

private let desktopNotificationTrampoline: GhosttyTerminalDesktopNotificationFn = { _, userdata, notification in
    guard let terminal = terminalFromUserdata(userdata), let handler = terminal.onDesktopNotification,
          let notification else { return }
    handler(cString(notification.pointee.title), cString(notification.pointee.body))
}

private let semanticPromptTrampoline: GhosttyTerminalSemanticPromptFn = { _, userdata, event in
    guard let terminal = terminalFromUserdata(userdata), let event else { return }
    let step: PromptStep
    switch event.pointee.kind {
    case GHOSTTY_SEMANTIC_PROMPT_PROMPT_START: step = .promptStart
    case GHOSTTY_SEMANTIC_PROMPT_INPUT_START: step = .inputStart
    case GHOSTTY_SEMANTIC_PROMPT_OUTPUT_START: step = .outputStart
    case GHOSTTY_SEMANTIC_PROMPT_COMMAND_END: step = .commandEnd
    default: return
    }
    let promptEvent = SemanticPromptEvent(
        step,
        exitCode: event.pointee.has_exit_code ? Int(event.pointee.exit_code) : nil,
        command: cString(event.pointee.command))
    terminal.recordPromptMark(promptEvent)
    terminal.onSemanticPrompt?(promptEvent)
    terminal.emit(.prompt(promptEvent))
}

private let sizeTrampoline: GhosttyTerminalSizeFn = { _, userdata, out in
    guard let terminal = terminalFromUserdata(userdata), terminal.sizeReportEnabled, let out else { return false }
    out.pointee.rows = UInt16(clamping: terminal.rows)
    out.pointee.columns = UInt16(clamping: terminal.cols)
    out.pointee.cell_width = UInt32(clamping: terminal.cellWidth)
    out.pointee.cell_height = UInt32(clamping: terminal.cellHeight)
    return true
}

private let deviceAttributesTrampoline: GhosttyTerminalDeviceAttributesFn = { _, userdata, out in
    guard let terminal = terminalFromUserdata(userdata), let config = terminal.deviceAttributesConfig,
          let out else { return false }
    out.pointee.primary.conformance_level = UInt16(clamping: config.conformanceLevel)
    let count = min(config.features.count, 64)
    withUnsafeMutablePointer(to: &out.pointee.primary.features) { features in
        let buffer = UnsafeMutableBufferPointer(start: UnsafeMutableRawPointer(features).assumingMemoryBound(to: UInt16.self), count: 64)
        for i in 0 ..< count {
            buffer[i] = UInt16(clamping: config.features[i])
        }
    }
    out.pointee.primary.num_features = count
    out.pointee.secondary.device_type = UInt16(clamping: config.deviceType)
    out.pointee.secondary.firmware_version = UInt16(clamping: config.firmwareVersion)
    out.pointee.secondary.rom_cartridge = UInt16(clamping: config.romCartridge)
    return true
}

struct WeakTrackedPosition {
    weak var value: TrackedPosition?
    init(_ value: TrackedPosition) { self.value = value }
}

struct DeviceAttributesConfig {
    var conformanceLevel: Int
    var features: [Int]
    var deviceType: Int
    var firmwareVersion: Int
    var romCartridge: Int
}

/// A libghostty-vt terminal: parser, grid, scrollback and Kitty image
/// storage. Mirrors Dart `GhosttyTerminal` (terminal.dart + parts).
///
/// Lifetime: `close()` is idempotent and `deinit` closes. After close the
/// handle is nil: every entry point is a no-op or returns a neutral value
/// (0, "", nil, false, the last geometry) and never reaches native state.
/// A close from inside a parser callback defers the free until the
/// outer `write` returns (FU-UAF).
/// Threading: like the Dart wrapper, one terminal is used from one serial
/// context at a time (the spike's Sessions layer owns that queue).
public final class Terminal {
    /// Live wrapper count, for constructor fault-injection leak tests.
    static var liveInstanceCount = 0

    /// The largest compressed PNG the parser upcall will decode (Dart
    /// `maxDecodedPngBytes`): the decode runs inside the VT parser, so an
    /// unbounded PNG would hitch the caller.
    public static let maxDecodedPngBytes = 2 << 20

    public private(set) var cols: Int = 80
    public private(set) var rows: Int = 24
    public private(set) var cellWidth: Int = 8
    public private(set) var cellHeight: Int = 16

    /// Nil once closed; every native call goes through it.
    private(set) var handle: GhosttyTerminal?
    /// The native terminal still to free (kept while a write is on the stack).
    private var nativeTerminal: GhosttyTerminal?
    var formatter: GhosttyFormatter?
    var closed = false
    var writing = false
    var pendingWrites: [[UInt8]] = []
    var sizeReportEnabled = false
    var deviceAttributesConfig: DeviceAttributesConfig?

    private var counted = false
    /// Stays set after close (closed itself), so the getter never traps.
    private let _renderState: RenderState
    public var renderState: RenderState { _renderState }
    /// Positions handed out by `track`; closed with the terminal.
    private var issuedPositions: [WeakTrackedPosition] = []

    // Handlers, called synchronously from inside `write` (the VT parser).
    public var onTitleChanged: ((String) -> Void)?
    public var onPwdChanged: ((String) -> Void)?
    public var onBell: (() -> Void)?
    public var onClipboardWrite: ((String) -> Bool)?
    public var onDesktopNotification: ((String, String) -> Void)?
    public var onSemanticPrompt: ((SemanticPromptEvent) -> Void)?
    public var onClipboardWriteBytes: (([UInt8], String) -> Bool)?
    public var onEffect: ((TerminalEffect) -> Void)?
    var promptMarks: [(step: PromptStep, tracked: TrackedPosition)] = []
    var writePtyHandler: (([UInt8]) -> Void)?

    /// Codepoints that end a word for `wordAt`. Null uses Ghostty's own set.
    public var wordBoundaries: [UInt32]?

    public static func libraryVersion() -> String {
        guard let pointer = ghostty_version() else { return "" }
        return String(cString: pointer)
    }

    /// - Parameter afterAllocation: fault-injection hook called with the
    ///   Dart stage names ("render.state", "render.rows", "render.cells",
    ///   "render.images", "resize", "kitty", "options") after each stage;
    ///   throwing unwinds construction with no leak (ghostty_safety_test).
    public init(cols: Int = 80, rows: Int = 24, cellWidth: Int = 8, cellHeight: Int = 16,
                kittyImageStorageBytes: Int = 0, scrollbackBytes: Int = 8 << 20,
                scrollbackLines: Int? = nil,
                afterAllocation: ((String) throws -> Void)? = nil) throws {
        var handle: GhosttyTerminal?
        var state: RenderState?
        do {
            var out: GhosttyTerminal?
            try TerminalCoreError.check(
                ghostty_terminal_new(nil, &out, UInt16(clamping: cols), UInt16(clamping: rows)),
                "ghostty_terminal_new")
            handle = out
            state = try RenderState(afterNativeAllocation: { stage in
                try afterAllocation?("render.\(stage)")
            })
            try TerminalCoreError.check(
                ghostty_terminal_resize(handle, UInt16(clamping: cols), UInt16(clamping: rows),
                                        UInt32(clamping: cellWidth), UInt32(clamping: cellHeight)),
                "ghostty_terminal_resize")
            try afterAllocation?("resize")
            try Self.setUint64(handle, GHOSTTY_TERMINAL_OPT_KITTY_IMAGE_STORAGE_LIMIT, kittyImageStorageBytes)
            try afterAllocation?("kitty")
            try Self.setUint64(handle, GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_BYTES, scrollbackBytes)
            if let scrollbackLines {
                try Self.setUint64(handle, GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_LINES, scrollbackLines)
            }
            try afterAllocation?("options")
        } catch {
            state?.close()
            if let handle { ghostty_terminal_free(handle) }
            throw error
        }
        self.handle = handle
        self.nativeTerminal = handle
        self._renderState = state!
        self.cols = cols
        self.rows = rows
        self.cellWidth = cellWidth
        self.cellHeight = cellHeight
        Terminal.liveInstanceCount += 1
        counted = true
        installCallbacks()
    }

    private func installCallbacks() {
        guard let handle else { return }
        let userdata = Unmanaged.passUnretained(self).toOpaque()
        _ = ghostty_terminal_set(handle, GHOSTTY_TERMINAL_OPT_USERDATA, userdata)
        func setFn(_ option: GhosttyTerminalOption, _ fn: UnsafeMutableRawPointer?) {
            _ = ghostty_terminal_set(handle, option, fn)
        }
        setFn(GHOSTTY_TERMINAL_OPT_WRITE_PTY, unsafeBitCast(writePtyTrampoline, to: UnsafeMutableRawPointer.self))
        setFn(GHOSTTY_TERMINAL_OPT_BELL, unsafeBitCast(bellTrampoline, to: UnsafeMutableRawPointer.self))
        setFn(GHOSTTY_TERMINAL_OPT_TITLE_CHANGED, unsafeBitCast(titleChangedTrampoline, to: UnsafeMutableRawPointer.self))
        setFn(GHOSTTY_TERMINAL_OPT_PWD_CHANGED, unsafeBitCast(pwdChangedTrampoline, to: UnsafeMutableRawPointer.self))
        setFn(GHOSTTY_TERMINAL_OPT_CLIPBOARD_WRITE, unsafeBitCast(clipboardWriteTrampoline, to: UnsafeMutableRawPointer.self))
        setFn(GHOSTTY_TERMINAL_OPT_CLIPBOARD_READ, unsafeBitCast(clipboardReadTrampoline, to: UnsafeMutableRawPointer.self))
        setFn(GHOSTTY_TERMINAL_OPT_RENDER_HOLD, unsafeBitCast(renderHoldTrampoline, to: UnsafeMutableRawPointer.self))
        setFn(GHOSTTY_TERMINAL_OPT_DESKTOP_NOTIFICATION, unsafeBitCast(desktopNotificationTrampoline, to: UnsafeMutableRawPointer.self))
        setFn(GHOSTTY_TERMINAL_OPT_SEMANTIC_PROMPT, unsafeBitCast(semanticPromptTrampoline, to: UnsafeMutableRawPointer.self))
        setFn(GHOSTTY_TERMINAL_OPT_SIZE, unsafeBitCast(sizeTrampoline, to: UnsafeMutableRawPointer.self))
        setFn(GHOSTTY_TERMINAL_OPT_DEVICE_ATTRIBUTES, unsafeBitCast(deviceAttributesTrampoline, to: UnsafeMutableRawPointer.self))
    }

    private static func setUint64(_ handle: GhosttyTerminal?, _ option: GhosttyTerminalOption, _ value: Int) throws {
        // Options take size_t*; -1 (unlimited lines) wraps like Dart's cast.
        var raw = UInt64(bitPattern: Int64(clamping: value))
        try TerminalCoreError.check(
            ghostty_terminal_set(handle, option, &raw), "ghostty_terminal_set")
    }

    func setUint64Option(_ option: GhosttyTerminalOption, _ value: Int) throws {
        guard let handle else { return }
        try Self.setUint64(handle, option, value)
    }

    /// Feeds bytes to the VT parser. Never fails. A write attempted from
    /// inside a callback (queries answer synchronously during vt_write)
    /// is queued and applied after the outer write returns — libghostty
    /// forbids re-entering vt_write on the same terminal from a callback.
    public func write(_ bytes: [UInt8]) {
        guard !bytes.isEmpty, let handle, !closed else { return }
        if writing {
            pendingWrites.append(bytes)
            return
        }
        writing = true
        bytes.withUnsafeBufferPointer { buffer in
            ghostty_terminal_vt_write(handle, buffer.baseAddress, buffer.count)
        }
        writing = false
        if closed {
            pendingWrites = []
            releaseNative()
            return
        }
        while !pendingWrites.isEmpty {
            let next = pendingWrites.removeFirst()
            write(next)
        }
    }

    public func writeString(_ text: String) {
        write(Array(text.utf8))
    }

    public func resize(cols newCols: Int, rows newRows: Int, cellWidth newCellWidth: Int? = nil,
                       cellHeight newCellHeight: Int? = nil) throws {
        guard let handle else { return }
        cols = newCols
        rows = newRows
        if let newCellWidth { cellWidth = newCellWidth }
        if let newCellHeight { cellHeight = newCellHeight }
        try TerminalCoreError.check(
            ghostty_terminal_resize(handle, UInt16(clamping: cols), UInt16(clamping: rows),
                                    UInt32(clamping: cellWidth), UInt32(clamping: cellHeight)),
            "ghostty_terminal_resize")
    }

    /// Sets the cell size in device pixels, keeping the grid as it is.
    public func setCellSize(width: Int, height: Int) throws {
        if width == cellWidth && height == cellHeight { return }
        try resize(cols: cols, rows: rows, cellWidth: width, cellHeight: height)
    }

    /// Sets the default colours and the 256-colour palette Ghostty resolves
    /// against. Colours are 0xAARRGGBB (alpha ignored), as in Dart.
    public func setDefaultColors(foreground: UInt32? = nil, background: UInt32? = nil,
                                 cursor: UInt32? = nil, palette: [UInt32]? = nil) throws {
        guard handle != nil else { return }
        if let foreground { try setRGB(GHOSTTY_TERMINAL_OPT_COLOR_FOREGROUND, foreground) }
        if let background { try setRGB(GHOSTTY_TERMINAL_OPT_COLOR_BACKGROUND, background) }
        if let cursor { try setRGB(GHOSTTY_TERMINAL_OPT_COLOR_CURSOR, cursor) }
        if let palette {
            guard palette.count == 256 else {
                throw TerminalCoreError.invalidRange("palette must hold 256 colours, got \(palette.count)")
            }
            var buffer = [GhosttyColorRgb](repeating: GhosttyColorRgb(), count: 256)
            for i in 0 ..< 256 {
                buffer[i].r = UInt8((palette[i] >> 16) & 0xFF)
                buffer[i].g = UInt8((palette[i] >> 8) & 0xFF)
                buffer[i].b = UInt8(palette[i] & 0xFF)
            }
            try buffer.withUnsafeMutableBufferPointer { ptr in
                try TerminalCoreError.check(
                    ghostty_terminal_set(handle, GHOSTTY_TERMINAL_OPT_COLOR_PALETTE, ptr.baseAddress),
                    "ghostty_terminal_set(COLOR_PALETTE)")
            }
        }
    }

    private func setRGB(_ option: GhosttyTerminalOption, _ argb: UInt32) throws {
        guard let handle else { return }
        var rgb = GhosttyColorRgb()
        rgb.r = UInt8((argb >> 16) & 0xFF)
        rgb.g = UInt8((argb >> 8) & 0xFF)
        rgb.b = UInt8(argb & 0xFF)
        try TerminalCoreError.check(
            ghostty_terminal_set(handle, option, &rgb), "ghostty_terminal_set(\(option))")
    }

    /// Enables (or disables, with 0) Kitty image storage.
    public func setKittyStorageLimit(_ bytes: Int) throws {
        guard let handle else { return }
        try Self.setUint64(handle, GHOSTTY_TERMINAL_OPT_KITTY_IMAGE_STORAGE_LIMIT, bytes)
    }

    /// Installs the write-to-pty handler: query answers (DA, CPR, OSC
    /// colour replies, size reports …) arrive here as bytes to send back.
    public func setWritePty(_ handler: (([UInt8]) -> Void)?) {
        writePtyHandler = handler
    }

    /// Answers XTWINOPS size queries (CSI 14/16/18/19 t, mode 2048) from
    /// this terminal's own grid and cell pixels. Without it libghostty
    /// silently ignores those queries.
    public func setSizeReport(_ enabled: Bool = true) {
        sizeReportEnabled = enabled
    }

    /// What CSI c / CSI > c report. With no conformance level the library
    /// defaults answer again.
    public func setDeviceAttributes(conformanceLevel: Int? = nil, features: [Int] = [],
                                    deviceType: Int = 0, firmwareVersion: Int = 0,
                                    romCartridge: Int = 0) throws {
        guard let conformanceLevel else {
            deviceAttributesConfig = nil
            return
        }
        deviceAttributesConfig = DeviceAttributesConfig(
            conformanceLevel: conformanceLevel, features: features,
            deviceType: deviceType, firmwareVersion: firmwareVersion, romCartridge: romCartridge)
    }

    // MARK: Scrolling

    private func scroll(_ tag: GhosttyTerminalScrollViewportTag, _ value: Int = 0) {
        guard let handle, !closed else { return }
        var behavior = GhosttyTerminalScrollViewport()
        behavior.tag = tag
        switch tag {
        case GHOSTTY_TERMINAL_SCROLL_VIEWPORT_ROW:
            behavior.value.row = max(0, value)
        case GHOSTTY_TERMINAL_SCROLL_VIEWPORT_DELTA:
            behavior.value.delta = value
        default:
            break
        }
        _ = ghostty_terminal_scroll_viewport(handle, behavior)
    }

    /// Scrolls the viewport by whole rows. Up is negative.
    public func scrollDelta(_ delta: Int) { scroll(GHOSTTY_TERMINAL_SCROLL_VIEWPORT_DELTA, delta) }
    /// Scrolls so that `row` (in scrollback row space) is the first visible row.
    public func scrollToRow(_ row: Int) { scroll(GHOSTTY_TERMINAL_SCROLL_VIEWPORT_ROW, row) }
    public func scrollViewportToRow(_ absoluteRow: Int) { scrollToRow(absoluteRow) }
    public func scrollToTop() { scroll(GHOSTTY_TERMINAL_SCROLL_VIEWPORT_TOP) }
    public func scrollToBottom() { scroll(GHOSTTY_TERMINAL_SCROLL_VIEWPORT_BOTTOM) }

    /// The scrollable area: total rows, the viewport offset, and the row count.
    public func scrollbar() -> (total: Int, offset: Int, length: Int) {
        var bar = GhosttyTerminalScrollbar()
        guard let handle,
              ghostty_terminal_get(handle, GHOSTTY_TERMINAL_DATA_SCROLLBAR, &bar) == GHOSTTY_SUCCESS
        else { return (total: rows, offset: 0, length: rows) }
        return (total: Int(bar.total), offset: Int(bar.offset), length: Int(bar.len))
    }

    /// Rows held by the terminal, including scrollback.
    public var totalRows: Int { scrollbar().total }

    /// Cursor column, 0-based, within the active area.
    public var cursorX: Int { uint16Data(GHOSTTY_TERMINAL_DATA_CURSOR_X) }
    /// Cursor row, 0-based, within the active area (not the viewport).
    public var cursorY: Int { uint16Data(GHOSTTY_TERMINAL_DATA_CURSOR_Y) }

    func uint16Data(_ data: GhosttyTerminalData) -> Int {
        var value: UInt16 = 0
        guard let handle, ghostty_terminal_get(handle, data, &value) == GHOSTTY_SUCCESS else { return 0 }
        return Int(value)
    }

    func boolData(_ data: GhosttyTerminalData) -> Bool {
        var value: Bool = false
        guard let handle, ghostty_terminal_get(handle, data, &value) == GHOSTTY_SUCCESS else { return false }
        return value
    }

    func sizeData(_ data: GhosttyTerminalData) -> Int {
        var value: Int = 0
        guard let handle, ghostty_terminal_get(handle, data, &value) == GHOSTTY_SUCCESS else { return 0 }
        return value
    }

    func stringData(_ data: GhosttyTerminalData) -> String {
        var value = GhosttyString()
        guard let handle, ghostty_terminal_get(handle, data, &value) == GHOSTTY_SUCCESS else { return "" }
        return cString(value)
    }

    /// Registers a position from `track` so `close` can free it first.
    func adopt(_ position: TrackedPosition) {
        issuedPositions.removeAll { $0.value == nil }
        issuedPositions.append(WeakTrackedPosition(position))
    }

    public func close() {
        guard !closed else { return }
        closed = true
        handle = nil
        if counted {
            Terminal.liveInstanceCount -= 1
            counted = false
        }
        if let formatter {
            ghostty_formatter_free(formatter)
            self.formatter = nil
        }
        for mark in promptMarks { mark.tracked.close() }
        promptMarks = []
        for position in issuedPositions { position.value?.close() }
        issuedPositions = []
        _renderState.close()
        if !writing { releaseNative() }
    }

    /// Frees the native terminal once. A close from a parser callback
    /// leaves it to `write`, which calls this after vt_write returns.
    private func releaseNative() {
        guard let native = nativeTerminal else { return }
        nativeTerminal = nil
        ghostty_terminal_free(native)
    }

    deinit {
        close()
    }
}
