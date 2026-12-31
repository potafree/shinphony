import Foundation
import GhosttyVT

/// Modifier bits for `KeyEncoder.encode` and `MouseEncoder.encode`.
/// Mirrors Dart `GhosttyMods`.
public struct KeyMods: OptionSet {
    public var rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let shift = KeyMods(rawValue: 1 << 0)
    public static let control = KeyMods(rawValue: 1 << 1)
    public static let alt = KeyMods(rawValue: 1 << 2)
    public static let meta = KeyMods(rawValue: 1 << 3)
}

/// Keys libghostty's encoder understands, with the raw values from
/// `ghostty/vt/key/event.h`. Covers the set input_test.dart maps plus the
/// printable letters/digits a hardware keyboard sends.
public enum KeyCode: UInt32 {
    case unidentified = 0
    case backquote = 1
    case backslash = 2
    case bracketLeft = 3
    case bracketRight = 4
    case comma = 5
    case digit0 = 6, digit1 = 7, digit2 = 8, digit3 = 9, digit4 = 10
    case digit5 = 11, digit6 = 12, digit7 = 13, digit8 = 14, digit9 = 15
    case equal = 16
    case a = 20, b = 21, c = 22, d = 23, e = 24, f = 25, g = 26, h = 27, i = 28, j = 29
    case k = 30, l = 31, m = 32, n = 33, o = 34, p = 35, q = 36, r = 37, s = 38, t = 39
    case u = 40, v = 41, w = 42, x = 43, y = 44, z = 45
    case minus = 46, period = 47, quote = 48, semicolon = 49, slash = 50
    case altLeft = 51, altRight = 52
    case backspace = 53
    case capsLock = 54
    case contextMenu = 55
    case controlLeft = 56, controlRight = 57
    case enter = 58
    case metaLeft = 59, metaRight = 60
    case shiftLeft = 61, shiftRight = 62
    case space = 63
    case tab = 64
    case delete = 68
    case end = 69
    case help = 70
    case home = 71
    case insert = 72
    case pageDown = 73
    case pageUp = 74
    case arrowDown = 75, arrowLeft = 76, arrowRight = 77, arrowUp = 78
    case numLock = 79
    case numpad0 = 80, numpad1 = 81, numpad2 = 82, numpad3 = 83, numpad4 = 84
    case numpad5 = 85, numpad6 = 86, numpad7 = 87, numpad8 = 88, numpad9 = 89
    case numpadAdd = 90, numpadComma = 94, numpadDecimal = 95, numpadDivide = 96
    case numpadEnter = 97, numpadEqual = 98, numpadMultiply = 104, numpadSubtract = 107
    case escape = 120
    case f1 = 121, f2 = 122, f3 = 123, f4 = 124, f5 = 125, f6 = 126
    case f7 = 127, f8 = 128, f9 = 129, f10 = 130, f11 = 131, f12 = 132
    case f13 = 133, f14 = 134, f15 = 135, f16 = 136, f17 = 137, f18 = 138
    case f19 = 139, f20 = 140

    var ghostty: GhosttyKey { GhosttyKey(rawValue: rawValue) }
}

public enum KeyAction: Equatable {
    case release, press

    var ghostty: GhosttyKeyAction {
        switch self {
        case .release: return GHOSTTY_KEY_ACTION_RELEASE
        case .press: return GHOSTTY_KEY_ACTION_PRESS
        }
    }
}

/// libghostty's key encoder (XM-04, 05): legacy, modifyOtherKeys and
/// Kitty sequences, following the modes the program set on a Terminal.
public final class KeyEncoder {
    private var encoder: GhosttyKeyEncoder?
    private var event: GhosttyKeyEvent?
    private var disposed = false
    private static let textCapacity = 64
    private static let outCapacity = 128

    public init() throws {
        var encoderOut: GhosttyKeyEncoder?
        try TerminalCoreError.check(
            ghostty_key_encoder_new(nil, &encoderOut), "ghostty_key_encoder_new")
        var eventOut: GhosttyKeyEvent?
        let eventResult = ghostty_key_event_new(nil, &eventOut)
        if eventResult != GHOSTTY_SUCCESS {
            if let encoderOut { ghostty_key_encoder_free(encoderOut) }
            throw TerminalCoreError.ghostty(operation: "ghostty_key_event_new", code: eventResult.rawValue)
        }
        encoder = encoderOut
        event = eventOut
    }

    /// Takes cursor-key, keypad, alt-prefix, modifyOtherKeys and Kitty
    /// flags from `terminal`'s current modes.
    public func sync(from terminal: Terminal) throws {
        guard let encoder else { throw TerminalCoreError.invalidRange("encoder is closed") }
        guard let handle = terminal.handle else { throw TerminalCoreError.invalidRange("terminal is closed") }
        try TerminalCoreError.check(
            ghostty_key_encoder_set_from_terminal(encoder, handle),
            "ghostty_key_encoder_set_from_terminal")
    }

    /// Sets the encoder's modes directly. Nil leaves a mode as it is.
    public func configure(cursorKeyApplication: Bool? = nil, keypadApplication: Bool? = nil,
                          altEscPrefix: Bool? = nil, modifyOtherKeys: Bool? = nil) throws {
        guard let encoder else { throw TerminalCoreError.invalidRange("encoder is closed") }
        func set(_ option: GhosttyKeyEncoderOption, _ value: Bool?) throws {
            guard let value else { return }
            var flag = value
            try TerminalCoreError.check(
                ghostty_key_encoder_set(encoder, option, &flag), "ghostty_key_encoder_set")
        }
        try set(GHOSTTY_KEY_ENCODER_OPT_CURSOR_KEY_APPLICATION, cursorKeyApplication)
        try set(GHOSTTY_KEY_ENCODER_OPT_KEYPAD_KEY_APPLICATION, keypadApplication)
        try set(GHOSTTY_KEY_ENCODER_OPT_ALT_ESC_PREFIX, altEscPrefix)
        try set(GHOSTTY_KEY_ENCODER_OPT_MODIFY_OTHER_KEYS_STATE_2, modifyOtherKeys)
    }

    /// Whether macOS Option counts as Alt; `sync(from:)` resets it to false.
    public var macosOptionAsAlt: Bool {
        get { false }
        set {
            guard let encoder else { return }
            var value: UInt32 = newValue ? GHOSTTY_OPTION_AS_ALT_TRUE.rawValue : GHOSTTY_OPTION_AS_ALT_FALSE.rawValue
            _ = ghostty_key_encoder_set(
                encoder, GHOSTTY_KEY_ENCODER_OPT_MACOS_OPTION_AS_ALT, &value)
        }
    }

    /// The bytes for `key` with `mods`. `text` is what the key types on the
    /// current layout without Ctrl/Alt (empty for function keys);
    /// `unshifted` is the codepoint without Shift.
    public func encode(_ key: KeyCode, mods: KeyMods = [], text: String = "", unshifted: UInt32 = 0,
                       action: KeyAction = .press) throws -> [UInt8] {
        guard !disposed, let encoder, let event else {
            throw TerminalCoreError.invalidRange("encoder is closed")
        }
        let bytes = Array(text.utf8)
        guard bytes.count <= Self.textCapacity else {
            throw TerminalCoreError.invalidRange("text too long for one key")
        }
        var textBuffer = [UInt8](repeating: 0, count: Self.textCapacity)
        textBuffer.replaceSubrange(0 ..< bytes.count, with: bytes)
        var out = [UInt8](repeating: 0, count: Self.outCapacity)
        var written = 0
        let result = textBuffer.withUnsafeMutableBufferPointer { textPtr in
            out.withUnsafeMutableBufferPointer { outPtr in
                var utf8String = GhosttyString()
                utf8String.ptr = UnsafePointer(textPtr.baseAddress)
                utf8String.len = bytes.count
                _ = ghostty_key_event_set_key(event, key.ghostty)
                _ = ghostty_key_event_set_action(event, action.ghostty)
                _ = ghostty_key_event_set_mods(event, UInt16(mods.rawValue))
                _ = ghostty_key_event_set_consumed_mods(event, 0)
                _ = ghostty_key_event_set_utf8(event, utf8String)
                _ = ghostty_key_event_set_unshifted_codepoint(event, unshifted)
                return ghostty_key_encoder_encode(encoder, event, outPtr.baseAddress, outPtr.count, &written)
            }
        }
        try TerminalCoreError.check(result, "ghostty_key_encoder_encode")
        return Array(out.prefix(written))
    }

    public func close() {
        guard !disposed else { return }
        disposed = true
        if let event { ghostty_key_event_free(event) }
        if let encoder { ghostty_key_encoder_free(encoder) }
        event = nil
        encoder = nil
    }

    deinit { close() }
}

/// Mouse buttons for `MouseEncoder.encode`, raw values from
/// `ghostty/vt/mouse/event.h` (wheels are buttons 4/5/6/7).
public enum MouseButton: UInt32 {
    case unknown = 0
    case left = 1, right = 2, middle = 3
    case wheelUp = 4, wheelDown = 5, wheelLeft = 6, wheelRight = 7

    var ghostty: GhosttyMouseButton { GhosttyMouseButton(rawValue: rawValue) }
}

public enum MouseAction: Equatable {
    case press, release, motion

    var ghostty: GhosttyMouseAction {
        switch self {
        case .press: return GHOSTTY_MOUSE_ACTION_PRESS
        case .release: return GHOSTTY_MOUSE_ACTION_RELEASE
        case .motion: return GHOSTTY_MOUSE_ACTION_MOTION
        }
    }
}

/// libghostty's mouse encoder (XM-17): X10, UTF-8, SGR, urxvt and
/// SGR-pixels reports for the tracking mode the program set.
public final class MouseEncoder {
    private var encoder: GhosttyMouseEncoder?
    private var event: GhosttyMouseEvent?
    private var disposed = false
    private static let outCapacity = 64

    public init() throws {
        var encoderOut: GhosttyMouseEncoder?
        try TerminalCoreError.check(
            ghostty_mouse_encoder_new(nil, &encoderOut), "ghostty_mouse_encoder_new")
        var eventOut: GhosttyMouseEvent?
        let eventResult = ghostty_mouse_event_new(nil, &eventOut)
        if eventResult != GHOSTTY_SUCCESS {
            if let encoderOut { ghostty_mouse_encoder_free(encoderOut) }
            throw TerminalCoreError.ghostty(operation: "ghostty_mouse_event_new", code: eventResult.rawValue)
        }
        encoder = encoderOut
        event = eventOut
    }

    public func sync(from terminal: Terminal) throws {
        guard let encoder else { throw TerminalCoreError.invalidRange("encoder is closed") }
        guard let handle = terminal.handle else { throw TerminalCoreError.invalidRange("terminal is closed") }
        try TerminalCoreError.check(
            ghostty_mouse_encoder_set_from_terminal(encoder, handle),
            "ghostty_mouse_encoder_set_from_terminal")
    }

    /// Sets tracking mode and report format directly.
    public func configure(tracking: MouseTracking, format: MouseFormat) throws {
        guard let encoder else { throw TerminalCoreError.invalidRange("encoder is closed") }
        var trackingValue: UInt32 = switch tracking {
        case .none: GHOSTTY_MOUSE_TRACKING_NONE.rawValue
        case .x10: GHOSTTY_MOUSE_TRACKING_X10.rawValue
        case .normal: GHOSTTY_MOUSE_TRACKING_NORMAL.rawValue
        case .button: GHOSTTY_MOUSE_TRACKING_BUTTON.rawValue
        case .any: GHOSTTY_MOUSE_TRACKING_ANY.rawValue
        }
        try TerminalCoreError.check(
            ghostty_mouse_encoder_set(encoder, GHOSTTY_MOUSE_ENCODER_OPT_EVENT, &trackingValue),
            "ghostty_mouse_encoder_set(EVENT)")
        var formatValue: UInt32 = switch format {
        case .x10: GHOSTTY_MOUSE_FORMAT_X10.rawValue
        case .utf8: GHOSTTY_MOUSE_FORMAT_UTF8.rawValue
        case .sgr: GHOSTTY_MOUSE_FORMAT_SGR.rawValue
        case .urxvt: GHOSTTY_MOUSE_FORMAT_URXVT.rawValue
        case .sgrPixels: GHOSTTY_MOUSE_FORMAT_SGR_PIXELS.rawValue
        }
        try TerminalCoreError.check(
            ghostty_mouse_encoder_set(encoder, GHOSTTY_MOUSE_ENCODER_OPT_FORMAT, &formatValue),
            "ghostty_mouse_encoder_set(FORMAT)")
    }

    /// The surface the positions passed to `encode` are measured on.
    public func setSize(screenWidth: Int, screenHeight: Int, cellWidth: Int, cellHeight: Int,
                        paddingTop: Int = 0, paddingLeft: Int = 0,
                        paddingBottom: Int = 0, paddingRight: Int = 0) throws {
        guard let encoder else { throw TerminalCoreError.invalidRange("encoder is closed") }
        var size = GhosttyMouseEncoderSize()
        ghostty_sized_init(&size, MemoryLayout<GhosttyMouseEncoderSize>.size)
        size.screen_width = UInt32(clamping: screenWidth)
        size.screen_height = UInt32(clamping: screenHeight)
        size.cell_width = UInt32(clamping: cellWidth)
        size.cell_height = UInt32(clamping: cellHeight)
        size.padding_top = UInt32(clamping: paddingTop)
        size.padding_left = UInt32(clamping: paddingLeft)
        size.padding_bottom = UInt32(clamping: paddingBottom)
        size.padding_right = UInt32(clamping: paddingRight)
        try TerminalCoreError.check(
            ghostty_mouse_encoder_set(encoder, GHOSTTY_MOUSE_ENCODER_OPT_SIZE, &size),
            "ghostty_mouse_encoder_set(SIZE)")
    }

    /// Whether a button is held, which button-event tracking needs for motion.
    public var anyButtonPressed: Bool {
        get { false }
        set {
            guard let encoder else { return }
            var flag = newValue
            _ = ghostty_mouse_encoder_set(encoder, GHOSTTY_MOUSE_ENCODER_OPT_ANY_BUTTON_PRESSED, &flag)
        }
    }

    /// The report for one event at (x, y) surface pixels, empty when the
    /// current mode does not report it.
    public func encode(action: MouseAction, button: MouseButton?, x: Double, y: Double,
                       mods: KeyMods = []) throws -> [UInt8] {
        guard !disposed, let encoder, let event else {
            throw TerminalCoreError.invalidRange("encoder is closed")
        }
        var position = GhosttyMousePosition()
        position.x = Float(x)
        position.y = Float(y)
        _ = ghostty_mouse_event_set_action(event, action.ghostty)
        _ = ghostty_mouse_event_set_mods(event, UInt16(mods.rawValue))
        _ = ghostty_mouse_event_set_position(event, position)
        if let button {
            _ = ghostty_mouse_event_set_button(event, button.ghostty)
        } else {
            _ = ghostty_mouse_event_clear_button(event)
        }
        var out = [UInt8](repeating: 0, count: Self.outCapacity)
        var written = 0
        let result = out.withUnsafeMutableBufferPointer { outPtr in
            ghostty_mouse_encoder_encode(encoder, event, outPtr.baseAddress, outPtr.count, &written)
        }
        try TerminalCoreError.check(result, "ghostty_mouse_encoder_encode")
        return Array(out.prefix(written))
    }

    public func close() {
        guard !disposed else { return }
        disposed = true
        if let event { ghostty_mouse_event_free(event) }
        if let encoder { ghostty_mouse_encoder_free(encoder) }
        event = nil
        encoder = nil
    }

    deinit { close() }
}

/// The bytes a paste of `text` sends (XM-07): unsafe controls become
/// spaces, and the text is wrapped in `CSI 200~ … CSI 201~` when
/// `bracketed`, or its newlines become carriage returns when not.
public func encodePaste(_ text: String, bracketed: Bool) throws -> [UInt8] {
    let bytes = Array(text.utf8)
    let storage: [UInt8] = bytes.isEmpty ? [0] : bytes
    var written = 0
    let probe = storage.withUnsafeBufferPointer { buf in
        ghostty_paste_encode(UnsafeMutableRawPointer(mutating: buf.baseAddress!).assumingMemoryBound(to: CChar.self), bytes.count, bracketed, nil, 0, &written)
    }
    if probe == GHOSTTY_SUCCESS { return [] }
    guard probe == GHOSTTY_OUT_OF_SPACE else {
        throw TerminalCoreError.ghostty(operation: "ghostty_paste_encode", code: probe.rawValue)
    }
    var out = [UInt8](repeating: 0, count: written)
    let result = storage.withUnsafeBufferPointer { buf in
        out.withUnsafeMutableBufferPointer { outPtr in
            ghostty_paste_encode(UnsafeMutableRawPointer(mutating: buf.baseAddress!).assumingMemoryBound(to: CChar.self), bytes.count, bracketed, UnsafeMutableRawPointer(outPtr.baseAddress!).assumingMemoryBound(to: CChar.self), outPtr.count, &written)
        }
    }
    try TerminalCoreError.check(result, "ghostty_paste_encode")
    return Array(out.prefix(written))
}

/// False when `text` holds a newline, a carriage return or a
/// bracketed-paste end marker.
public func isPasteSafe(_ text: String) -> Bool {
    let bytes = Array(text.utf8)
    let storage: [UInt8] = bytes.isEmpty ? [0] : bytes
    return storage.withUnsafeBufferPointer { buf in
        ghostty_paste_is_safe(UnsafeMutableRawPointer(mutating: buf.baseAddress!).assumingMemoryBound(to: CChar.self), bytes.count)
    }
}
